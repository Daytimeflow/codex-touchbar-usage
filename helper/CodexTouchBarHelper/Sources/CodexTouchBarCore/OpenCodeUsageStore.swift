import Foundation
import SQLite3

public struct OpenCodeUsageSnapshot: Codable, Equatable {
    public var activeSignal: ActiveModelSignal?
    public var goSampledAt: Int?
    public var goRolling: ZCodeQuota?
    public var goWeekly: ZCodeQuota?
    public var goMonthly: ZCodeQuota?
    public var todayTokens: Int?
    public var cumulativeTokens: Int?
    public var todayCost: Double?
    public var cumulativeCost: Double?
    public var sessionCount: Int?
    public var latestModel: String?
    public var latestProvider: String?
    public var fetchedAt: Int?
    public var localError: String?
    public var remoteError: String?

    public func toPanelModel() -> TouchBarPanelModel {
        let today = "今日 " + UsageFormatting.tokenCount(todayTokens)
        let cumulative = "累计 " + UsageFormatting.tokenCount(cumulativeTokens)
        let weekly = goWeekly?.usedPercent.map { "周余 " + UsageFormatting.balanceLabel(usedPercent: $0) }
        let error = remoteError ?? localError
        return TouchBarPanelModel(
            harness: .opencode, title: "OpenC", accent: .opencodeAmber,
            row1: .quota("5小时", goRolling), row2: .quota("1月", goMonthly),
            summaryRow1: today, summaryRow2: weekly ?? cumulative,
            details: [
                .quota("Go 5h", goRolling), .quota("Go 周", goWeekly), .quota("Go 月", goMonthly),
                PanelDetailEntry(title: "最近模型", value: UsageFormatting.shortModelName(latestModel)),
                PanelDetailEntry(title: "会话数", value: sessionCount.map(String.init) ?? "--")
            ],
            detailSummary1: today, detailSummary2: cumulative,
            health: error != nil ? (fetchedAt == nil ? .error : .stale) : (fetchedAt == nil ? .loading : .live),
            statusMessage: error, updatedAt: fetchedAt)
    }
}

public actor OpenCodeUsageStore {
    private struct Message: Codable, Equatable {
        let created: Int64
        let updated: Int64
        let session: String
        let tokens: Int
        let cost: Double
        let model: String?
        let provider: String?

        func sanitized() -> Self {
            Self(created: created, updated: updated, session: session, tokens: tokens, cost: cost,
                 model: OpenCodeUsageStore.publicIdentifier(model),
                 provider: OpenCodeUsageStore.publicIdentifier(provider))
        }
    }

    private struct Cache: Codable {
        var databaseID: String?
        var messages: [String: Message] = [:]
    }

    private let databaseURL: URL
    private let stateURL: URL
    private var databaseSignal: ActiveModelSignal?
    private let cacheFile: URL
    private let credentialReader: ZCodeCredentialReader
    private var cache: Cache
    private var snapshot = OpenCodeUsageSnapshot()
    private var database: OpaquePointer?
    private var databaseID: String?
    private var lastDataVersion: Int64?
    private var renderedDay: String?
    private var dirty = false
    private var persistedAt = Date.distantPast
    private var remoteInFlight = false
    private var remoteBackoff = QuotaBackoff()

    public init(
        databaseURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/opencode/opencode.db"),
        authURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/opencode/auth.json"),
        cacheDirectory: URL = UsageStoreConfiguration.defaultCodexHome().appendingPathComponent("touchbar-usage"),
        zcodeHome: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".zcode"),
        stateURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/state/opencode/model.json")
    ) {
        self.databaseURL = databaseURL
        self.stateURL = stateURL
        self.cacheFile = cacheDirectory.appendingPathComponent("opencode-stats-cache.json")
        self.credentialReader = ZCodeCredentialReader(zcodeHome: zcodeHome, fallbackAuthURL: authURL)
        let stored = (try? Data(contentsOf: cacheFile)).flatMap { try? JSONDecoder().decode(Cache.self, from: $0) } ?? Cache()
        let sanitized = stored.messages.mapValues { $0.sanitized() }
        self.cache = Cache(databaseID: stored.databaseID, messages: sanitized)
        self.dirty = sanitized != stored.messages
    }

    public func cachedSnapshot() -> OpenCodeUsageSnapshot { snapshot }

    public func refreshLocal() -> OpenCodeUsageSnapshot {
        let now = Date()
        defer {
            if now.timeIntervalSince(persistedAt) >= 30 { flushLocalStats() }
        }
        let day = Calendar.current.startOfDay(for: now)
        let dayKey = dayKey(for: now)
        let state = stateSignal()
        snapshot.activeSignal = state
        guard let metadata = fileMetadata(for: databaseURL) else {
            closeDatabase()
            snapshot.localError = "OpenCode database unavailable"
            return snapshot
        }
        let sourceID = "\(databaseURL.path):\(metadata.st_dev):\(metadata.st_ino)"
        guard let db = openDatabase(sourceID: sourceID), let dataVersion = readDataVersion(db) else {
            snapshot.localError = "OpenCode messages unavailable"
            return snapshot
        }
        if dataVersion != lastDataVersion {
            guard let messages = readMessages(db) else {
                snapshot.localError = "OpenCode messages unavailable"
                return snapshot
            }
            if sourceID != cache.databaseID || messages != cache.messages {
                cache = Cache(databaseID: sourceID, messages: messages)
                dirty = true
                renderedDay = nil
            }
            lastDataVersion = dataVersion
            snapshot.fetchedAt = Int(now.timeIntervalSince1970)
        }
        snapshot.localError = nil
        if renderedDay != dayKey {
            updateStats(since: Int64(day.timeIntervalSince1970 * 1_000))
            renderedDay = dayKey
        }
        snapshot.activeSignal = state ?? databaseSignal
        return snapshot
    }

    public func refreshRemote(force: Bool = false) async -> OpenCodeUsageSnapshot {
        let now = Date()
        guard !Task.isCancelled, !remoteInFlight, remoteBackoff.canAttempt(at: now, force: force) else {
            return snapshot
        }
        remoteInFlight = true
        defer { remoteInFlight = false }
        do {
            guard let key = credentialReader.readFallbackGoKey() ?? credentialReader.discover().goKey else {
                throw ZCodeClientError.missingAPIKey
            }
            let endpoint = URL(string: "https://opencode.ai/zen/go/v1/usage")!
            let data = try await ZCodeHTTP.get(url: endpoint, apiKey: key)
            let usage = try ZCodeGoUsageParser.parse(data)
            guard !Task.isCancelled else { return snapshot }
            remoteBackoff.recordSuccess()
            snapshot.goRolling = usage.rolling
            snapshot.goWeekly = usage.weekly
            snapshot.goMonthly = usage.monthly
            snapshot.remoteError = nil
            snapshot.fetchedAt = Int(Date().timeIntervalSince1970)
            snapshot.goSampledAt = snapshot.fetchedAt
        } catch {
            guard !Task.isCancelled else { return snapshot }
            remoteBackoff.recordFailure(at: Date())
            snapshot.remoteError = (error as? ZCodeClientError)?.safeDescription ?? "OpenCode quota unavailable"
        }
        return snapshot
    }

    public func flushLocalStats() {
        guard dirty, let data = try? JSONEncoder().encode(cache) else { return }
        do {
            try ZCodeAtomicFile.write(data, to: cacheFile)
            dirty = false
            persistedAt = Date()
        } catch {}
    }

    deinit { sqlite3_close(database) }

    private func closeDatabase() {
        sqlite3_close(database)
        database = nil
        databaseID = nil
        lastDataVersion = nil
        renderedDay = nil
        databaseSignal = nil
    }

    private func openDatabase(sourceID: String) -> OpaquePointer? {
        if databaseID == sourceID, let database { return database }
        closeDatabase()
        var db: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db, sqlite3_busy_timeout(db, 200) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        database = db
        databaseID = sourceID
        return db
    }

    private func readDataVersion(_ db: OpaquePointer) -> Int64? {
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        guard sqlite3_prepare_v2(db, "PRAGMA data_version", -1, &query, nil) == SQLITE_OK,
              sqlite3_step(query) == SQLITE_ROW else { return nil }
        return sqlite3_column_int64(query, 0)
    }

    private func readMessages(_ db: OpaquePointer) -> [String: Message]? {
        // Reconcile a SQLite snapshot after each change. Timestamps can move backward.
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        let sql = "SELECT id, session_id, time_created, time_updated, data FROM message"
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { return nil }
        var messages: [String: Message] = [:]
        var result = sqlite3_step(query)
        while result == SQLITE_ROW {
            guard !Task.isCancelled else { return nil }
            if let id = sqlite3_column_text(query, 0), let bytes = sqlite3_column_blob(query, 4) {
                let created = sqlite3_column_int64(query, 2)
                let updated = sqlite3_column_int64(query, 3)
                let session = sqlite3_column_text(query, 1).map { String(cString: $0) } ?? ""
                let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(query, 4)))
                messages[String(cString: id)] = Self.parseMessage(data, created: created, updated: updated, session: session)
            }
            result = sqlite3_step(query)
        }
        return result == SQLITE_DONE ? messages : nil
    }

    private static func parseMessage(_ data: Data, created: Int64, updated: Int64, session: String) -> Message? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? JSONObject,
              json["role"] as? String == "assistant", (1_000_000_000_000...9_999_999_999_999).contains(created) else { return nil }
        let tokens = json["tokens"] as? JSONObject ?? [:]
        let cache = tokens["cache"] as? JSONObject ?? [:]
        let counts = [tokens["input"], tokens["output"], tokens["reasoning"], cache["read"], cache["write"]]
        let total = counts.reduce(0) { addingCounts($0, Int(zcodeNonNegativeInteger($1) ?? 0)) }
        let cost = doubleValue(json["cost"]) ?? 0
        return Message(created: created, updated: updated, session: session, tokens: total,
                       cost: cost.isFinite && cost >= 0 ? cost : 0,
                       model: publicIdentifier(stringValue(json["modelID"])),
                       provider: publicIdentifier(stringValue(json["providerID"])))
    }

    private static func publicIdentifier(_ value: String?) -> String? {
        guard let value, value.utf8.count <= 120 else { return nil }
        return ActiveModelSignal.identifier(value)
    }

    private func stateSignal() -> ActiveModelSignal? {
        guard let metadata = fileMetadata(for: stateURL),
              let state = try? readJSONObject(from: stateURL) else { return nil }
        let at = Int(modificationDate(from: metadata).timeIntervalSince1970)
        let recent = (state["recent"] as? [JSONObject])?.first
        for selection in [state, recent ?? [:]] {
            guard let provider = Self.publicIdentifier(stringValue(selection["providerID"])),
                  let model = Self.publicIdentifier(stringValue(selection["modelID"])) else { continue }
            return ActiveModelSignal(harness: .opencode, providerID: provider, modelID: model,
                                     source: "opencode-state", observedAt: at)
        }
        return nil
    }

    private func updateStats(since startOfDay: Int64) {
        var today = 0
        var total = 0
        var todayCost = 0.0
        var totalCost = 0.0
        var sessions: Set<String> = []
        var latest: (String, Message)?
        var latestSignal: (String, Message)?
        for (id, message) in cache.messages {
            total = addingCounts(total, message.tokens)
            totalCost += message.cost
            if message.created >= startOfDay {
                today = addingCounts(today, message.tokens)
                todayCost += message.cost
                if !message.session.isEmpty { sessions.insert(message.session) }
            }
            if message.model != nil || message.provider != nil,
               latestSignal.map({ (message.updated, message.created, id) > ($0.1.updated, $0.1.created, $0.0) }) ?? true {
                latestSignal = (id, message)
            }
            if message.model != nil,
               latest.map({ (message.created, message.updated, id) > ($0.1.created, $0.1.updated, $0.0) }) ?? true {
                latest = (id, message)
            }
        }
        snapshot.todayTokens = today
        snapshot.cumulativeTokens = total
        snapshot.todayCost = todayCost
        snapshot.cumulativeCost = totalCost
        snapshot.sessionCount = sessions.count
        snapshot.latestModel = latest?.1.model
        snapshot.latestProvider = latest?.1.provider
        databaseSignal = latestSignal.map {
            ActiveModelSignal(harness: .opencode, providerID: $0.1.provider,
                              modelID: $0.1.model, source: "opencode-db",
                              observedAt: Int($0.1.updated / 1_000))
        }
    }
}
