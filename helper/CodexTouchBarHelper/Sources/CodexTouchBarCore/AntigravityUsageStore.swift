import CryptoKit
import Darwin
import Foundation
import SQLite3

public struct AntigravityUsageSnapshot: Codable, Equatable {
    public var activeSignal: ActiveModelSignal?
    public var gemini5h: ZCodeQuota?
    public var geminiWeekly: ZCodeQuota?
    public var thirdParty5h: ZCodeQuota?
    public var thirdPartyWeekly: ZCodeQuota?
    public var quotaUpdatedAt: Int?
    public var quotaSource: String?
    public var todayTokens: Int?
    public var yesterdayTokens: Int?
    public var cumulativeTokens: Int?
    public var latestModel: String?
    public var statsReady = false
    public var fetchedAt: Int?
    public var error: String?

    public init() {}

    public func toPanelModel(now: Int = Int(Date().timeIntervalSince1970)) -> TouchBarPanelModel {
        let today = "今日 " + (statsReady ? UsageFormatting.tokenCount(todayTokens) : "…")
        let cumulative = "累计 " + (statsReady ? UsageFormatting.tokenCount(cumulativeTokens) : "…")
        let quotaIsStale = quotaUpdatedAt.map { Double(now) - Double($0) > 1200 } ?? false
        let route = SubscriptionRouter.resolve(activeSignal ?? ActiveModelSignal(harness: .antigravity, source: "agy-transcript"))
        let thirdParty = route.pool == .antigravityThirdParty
        let rolling = thirdParty ? thirdParty5h : gemini5h
        let weekly = thirdParty ? thirdPartyWeekly : geminiWeekly
        let health: PanelHealth
        if !statsReady && rolling == nil && weekly == nil && error == nil {
            health = .loading
        } else if error != nil && rolling == nil && todayTokens == nil {
            health = .error
        } else {
            health = error != nil || quotaIsStale || !statsReady ? .stale : .live
        }

        return TouchBarPanelModel(
            harness: .antigravity, title: "AGY", subtitleTag: route.subscriptionTag, accent: route.accent,
            row1: .quota(thirdParty ? "3P 5h" : "5小时", rolling), row2: .quota(thirdParty ? "3P 周" : "1周", weekly),
            summaryRow1: today, summaryRow2: cumulative,
            details: [
                .quota("Gem 5h", gemini5h), .quota("Gem 周", geminiWeekly),
                .quota("3P 5h", thirdParty5h), .quota("3P 周", thirdPartyWeekly),
                PanelDetailEntry(title: "最近模型", value: UsageFormatting.shortModelName(latestModel))
            ],
            detailSummary1: today, detailSummary2: cumulative, health: health,
            statusMessage: quotaIsStale ? "配额缓存较旧（请确认 Cockpit Tools 运行中）" : error,
            updatedAt: fetchedAt
        )
    }
}

public actor AntigravityUsageStore {
    private enum BucketID: String {
        case gemini5h = "gemini-5h"
        case geminiWeekly = "gemini-weekly"
        case thirdParty5h = "3p-5h"
        case thirdPartyWeekly = "3p-weekly"
    }

    private struct CurrentAccount: Decodable {
        let email: String
    }

    private struct CockpitCache: Decodable {
        struct Payload: Decodable {
            struct Summary: Decodable {
                struct Group: Decodable {
                    struct Bucket: Decodable {
                        let bucketId: String?
                        let remainingFraction: Double?
                        let resetTime: String?
                    }
                    let buckets: [Bucket]
                }
                let groups: [Group]
            }
            let quota_summary: Summary
        }
        let updatedAt: Int
        let payload: Payload
    }

    private struct Quotas {
        var buckets: [BucketID: ZCodeQuota] = [:]
        var updatedAt: Int
        let source: String
    }

    private struct FileVersion: Equatable {
        let path: String
        let size: Int64
        let modified: Date
    }

    private struct PlannerResponse: Decodable {
        let type: String?
        let created_at: String?
        let parent_conversation_id: String?
        let is_subagent: Bool?
        let is_main: Bool?

        var isSubagent: Bool {
            is_subagent == true || is_main == false ||
                parent_conversation_id.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } == true
        }
        let input_tokens: Int?
        let output_tokens: Int?
        let cache_read_tokens: Int?
        let model: String?
    }

    private struct ModelObservation: Codable, Equatable {
        let time: Date
        let name: String
    }

    private struct Cursor: Codable {
        let identity: String
        var size: UInt64 = 0
        var modified = Date.distantPast
        var offset: UInt64 = 0
        var daily: [String: Int] = [:]
        var total = 0
        var latestModel: ModelObservation?
        // Missing in legacy caches, whose transcripts need to be checked for origin.
        var isSubagent: Bool? = false
    }

    private struct StatsCache: Codable {
        let rootID: String
        var files: [String: Cursor] = [:]
        var lastConfirmedMain: ModelObservation?
    }

    private struct ConversationIndex {
        var main: Set<String> = []
        var subagents: Set<String> = []
    }

    private static let readBudget = 2 * 1024 * 1024
    private static let transcriptPath = ".system_generated/logs/transcript.jsonl"

    private let cockpitHome: URL
    private let brainRoot: URL
    private let summariesURL: URL
    private let cacheFile: URL
    private let decoder = JSONDecoder()
    private var stats: StatsCache
    private var snapshot = AntigravityUsageSnapshot()
    private var primaryQuotaCache: (FileVersion, Quotas?)?
    private var queued: Set<String> = []
    // Partial lines stay in memory. Only the committed offset and aggregate stats go to disk.
    private var tails: [String: Data] = [:]
    private var discoveredAt = Date.distantPast
    private var persistedAt = Date.distantPast
    private var knownSubagents: Set<String> = []
    private var logsUnavailable = false
    private var dirty = false
    public var hasPendingWork: Bool { !queued.isEmpty }

    public init(
        cockpitHome: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cockpit_tools"),
        brainRoot: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity/brain"),
        cacheDirectory: URL = UsageStoreConfiguration.defaultCodexHome().appendingPathComponent("touchbar-usage"),
        summariesURL: URL? = nil
    ) {
        self.cockpitHome = cockpitHome
        self.brainRoot = brainRoot.standardizedFileURL
        self.summariesURL = summariesURL ?? brainRoot.deletingLastPathComponent()
            .appendingPathComponent("conversation_summaries.db")
        let cacheFile = cacheDirectory.appendingPathComponent("antigravity-stats-cache.json")
        self.cacheFile = cacheFile
        let rootID = Self.digest(brainRoot.standardizedFileURL.path)
        let stored = (try? Data(contentsOf: cacheFile)).flatMap { try? JSONDecoder().decode(StatsCache.self, from: $0) }
        stats = stored.flatMap { $0.rootID == rootID ? $0 : nil } ?? StatsCache(rootID: rootID)
    }

    public func cachedSnapshot() -> AntigravityUsageSnapshot {
        if snapshot.fetchedAt == nil { updateSnapshot(at: Date()) }
        return snapshot
    }

    public func logsChanged(_ paths: [String]) {
        let prefix = brainRoot.path + "/"
        for path in paths {
            let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
            guard normalized.hasPrefix(prefix) else { continue }
            let relative = normalized.dropFirst(prefix.count)
            guard let separator = relative.firstIndex(of: "/"),
                  relative[relative.index(after: separator)...] == Self.transcriptPath else { continue }
            queued.insert(String(relative[..<separator]))
        }
    }

    public func invalidateDiscovery() { discoveredAt = .distantPast }

    public func refreshLocal() -> AntigravityUsageSnapshot {
        let now = Date()
        if now.timeIntervalSince(discoveredAt) >= 60 {
            discoveredAt = now
            let children = Self.isDirectory(brainRoot)
                ? try? FileManager.default.contentsOfDirectory(atPath: brainRoot.path) : nil
            logsUnavailable = children == nil
            queued.formUnion(children ?? [])
        }

        var budget = Self.readBudget
        for conversation in queued.sorted() {
            guard !Task.isCancelled, budget > 0 else { break }
            do {
                if try scan(conversation, budget: &budget) { queued.remove(conversation) }
            } catch {
                queued.remove(conversation)
                logsUnavailable = true
                invalidateDiscovery()
            }
        }

        updateSnapshot(at: now)
        if now.timeIntervalSince(persistedAt) >= 30 { flushLocalStats() }
        return snapshot
    }

    public func flushLocalStats() {
        guard dirty, let data = try? JSONEncoder().encode(stats) else { return }
        do {
            try ZCodeAtomicFile.write(data, to: cacheFile)
            dirty = false
            persistedAt = Date()
        } catch {
            // Keep the dirty state for the next periodic flush.
        }
    }

    private static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func accountDigest() -> String? {
        let file = cockpitHome.appendingPathComponent("current_account.json")
        guard let info = fileMetadata(for: file), info.st_mode & S_IFMT == S_IFREG,
              let data = try? Data(contentsOf: file),
              let account = try? decoder.decode(CurrentAccount.self, from: data) else { return nil }
        let normalized = account.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.isEmpty ? nil : Self.digest(normalized)
    }

    private func readPrimaryQuotas() -> Quotas? {
        guard let digest = accountDigest() else {
            primaryQuotaCache = nil
            return nil
        }
        let file = cockpitHome.appendingPathComponent("cache/quota_api_v1_desktop/authorized/\(digest).json")
        guard let metadata = fileMetadata(for: file), metadata.st_mode & S_IFMT == S_IFREG else {
            primaryQuotaCache = nil
            return nil
        }
        let version = FileVersion(path: file.path, size: metadata.st_size, modified: modificationDate(from: metadata))
        if let (cachedVersion, quotas) = primaryQuotaCache, cachedVersion == version { return quotas }
        guard let data = try? Data(contentsOf: file) else { return nil }
        let quotas = (try? decoder.decode(CockpitCache.self, from: data)).flatMap { value -> Quotas? in
            var result = Quotas(updatedAt: value.updatedAt / 1000, source: "cockpit-cache")
            for group in value.payload.quota_summary.groups {
                for bucket in group.buckets {
                    guard let id = bucket.bucketId.flatMap(BucketID.init(rawValue:)),
                          let fraction = bucket.remainingFraction, fraction.isFinite else { continue }
                    result.buckets[id] = ZCodeQuota(usedPercent: min(100, max(0, (1 - fraction) * 100)),
                                                   resetsAt: zcodeISOSeconds(bucket.resetTime))
                }
            }
            return result.buckets.isEmpty ? nil : result
        }
        primaryQuotaCache = (version, quotas)
        return quotas
    }

    private func readSQLiteQuotas() -> Quotas? {
        let file = cockpitHome.appendingPathComponent("platform-quota-history-v1.sqlite")
        guard let metadata = fileMetadata(for: file), metadata.st_mode & S_IFMT == S_IFREG else { return nil }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              sqlite3_busy_timeout(db, 200) == SQLITE_OK else { return nil }

        // Pick the latest observation for each bucket from a single account.
        let sql = """
            WITH candidates AS (
                SELECT account_id, observed_at, remaining, reset_at,
                       CASE
                           WHEN lower(trim(metric)) IN ('gemini-5h', 'gemini-weekly', '3p-5h', '3p-weekly')
                               THEN lower(trim(metric))
                           WHEN lower(trim(label)) IN ('gemini-5h', 'gemini-weekly', '3p-5h', '3p-weekly')
                               THEN lower(trim(label))
                           WHEN lower(trim(metric)) = '5h' OR lower(trim(label)) = '5h' THEN 'gemini-5h'
                           WHEN lower(trim(metric)) = 'weekly' OR lower(trim(label)) = 'weekly' THEN 'gemini-weekly'
                       END AS bucket
                FROM quota_observations
                WHERE platform = 'antigravity' AND typeof(observed_at) = 'integer'
                  AND typeof(remaining) IN ('real', 'integer') AND remaining BETWEEN 0 AND 100
            ), ranked AS (
                SELECT bucket, observed_at, remaining, reset_at,
                       row_number() OVER (PARTITION BY bucket ORDER BY observed_at DESC) AS rank
                FROM candidates
                WHERE bucket IS NOT NULL AND account_id IS (
                    SELECT account_id FROM candidates WHERE bucket IS NOT NULL
                    ORDER BY observed_at DESC, account_id LIMIT 1
                )
            )
            SELECT bucket, observed_at, remaining, reset_at FROM ranked WHERE rank = 1
            """
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { return nil }
        var quotas = Quotas(updatedAt: 0, source: "cockpit-sqlite")
        var step = sqlite3_step(query)
        while step == SQLITE_ROW {
            if let name = sqlite3_column_text(query, 0), let id = BucketID(rawValue: String(cString: name)) {
                let reset = sqlite3_column_type(query, 3) == SQLITE_INTEGER
                    ? Int(sqlite3_column_int64(query, 3) / 1000) : nil
                quotas.buckets[id] = ZCodeQuota(usedPercent: 100 - sqlite3_column_double(query, 2), resetsAt: reset)
                quotas.updatedAt = max(quotas.updatedAt, Int(sqlite3_column_int64(query, 1) / 1000))
            }
            step = sqlite3_step(query)
        }
        return step == SQLITE_DONE && !quotas.buckets.isEmpty ? quotas : nil
    }

    private static func isDirectory(_ url: URL) -> Bool {
        fileMetadata(for: url).map { $0.st_mode & S_IFMT == S_IFDIR } == true
    }

    private func scan(_ conversation: String, budget: inout Int) throws -> Bool {
        let directory = brainRoot.appendingPathComponent(conversation)
        let generated = directory.appendingPathComponent(".system_generated")
        let logs = generated.appendingPathComponent("logs")
        let file = directory.appendingPathComponent(Self.transcriptPath)
        guard [brainRoot, directory, generated, logs].allSatisfy(Self.isDirectory),
              let info = fileMetadata(for: file), info.st_mode & S_IFMT == S_IFREG, info.st_size >= 0 else {
            tails.removeValue(forKey: conversation)
            return true
        }
        let key = Self.digest(conversation)
        let identity = "\(info.st_dev):\(info.st_ino)"
        let size = UInt64(info.st_size)
        let modified = modificationDate(from: info)
        var cursor = stats.files[key] ?? Cursor(identity: identity)
        if cursor.isSubagent == nil || cursor.identity != identity || size < cursor.size ||
            (size == cursor.size && modified != cursor.modified) {
            cursor = Cursor(identity: identity)
            tails.removeValue(forKey: conversation)
        }

        var tail = tails[conversation] ?? Data()
        let offset = cursor.offset + UInt64(tail.count)
        if offset < size {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            try handle.seek(toOffset: offset)
            let chunk = try handle.read(upToCount: Int(min(UInt64(budget), size - offset))) ?? Data()
            guard !chunk.isEmpty else { return true }
            budget -= chunk.count
            tail.append(chunk)
            if let newline = tail.lastIndex(of: 10) {
                let complete = tail.prefix(through: newline)
                for line in complete.split(separator: 10) {
                    ingest(line, into: &cursor)
                }
                cursor.offset += UInt64(complete.count)
                tail = Data(tail.dropFirst(complete.count))
            }
            if !tail.isEmpty, cursor.offset + UInt64(tail.count) == size, ingest(tail, into: &cursor) {
                cursor.offset += UInt64(tail.count)
                tail.removeAll()
            }
        }

        tails[conversation] = tail.isEmpty ? nil : tail
        if stats.files[key] == nil || cursor.offset != stats.files[key]?.offset ||
            cursor.identity != stats.files[key]?.identity || cursor.modified != modified || cursor.size != size ||
            cursor.isSubagent != stats.files[key]?.isSubagent {
            cursor.size = size
            cursor.modified = modified
            stats.files[key] = cursor
            dirty = true
        }
        return cursor.offset + UInt64(tail.count) >= size
    }

    @discardableResult
    private func ingest(_ line: Data, into cursor: inout Cursor) -> Bool {
        guard let record = try? decoder.decode(PlannerResponse.self, from: line) else { return false }
        if record.isSubagent { cursor.isSubagent = true }
        guard record.type == "PLANNER_RESPONSE", let created = zcodeDate(record.created_at) else {
            return record.isSubagent
        }
        let model = record.model.flatMap { value -> String? in
            guard !value.isEmpty, value.utf8.count <= 160,
                  value.utf8.allSatisfy({ Self.modelIDBytes.contains($0) }) else { return nil }
            return value
        }
        if let model, cursor.latestModel.map({ (created, model) > ($0.time, $0.name) }) ?? true {
            cursor.latestModel = ModelObservation(time: created, name: model)
        }
        guard let input = record.input_tokens, let output = record.output_tokens, let cached = record.cache_read_tokens,
              input >= 0, output >= 0, cached >= 0 else { return model != nil }
        let tokens = addingCounts(addingCounts(input, output), cached)
        let day = dayKey(for: created)
        cursor.daily[day] = addingCounts(cursor.daily[day, default: 0], tokens)
        cursor.total = addingCounts(cursor.total, tokens)
        return true
    }

    private static let modelIDBytes = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-:/".utf8)

    // The same quota read serves Antigravity and other harnesses without scanning transcripts offscreen.
    public func refreshQuotas() -> AntigravityUsageSnapshot {
        let quotas = readPrimaryQuotas() ?? readSQLiteQuotas()
        var current = snapshot
        current.gemini5h = quotas?.buckets[.gemini5h]
        current.geminiWeekly = quotas?.buckets[.geminiWeekly]
        current.thirdParty5h = quotas?.buckets[.thirdParty5h]
        current.thirdPartyWeekly = quotas?.buckets[.thirdPartyWeekly]
        current.quotaUpdatedAt = quotas?.updatedAt
        current.quotaSource = quotas?.source
        return current
    }

    private func conversationIndex() -> ConversationIndex? {
        guard fileMetadata(for: summariesURL) != nil else { return nil }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(summariesURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK
        else { return nil }
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        let sql = """
            SELECT conversation_id, CASE
                WHEN parent_conversation_id IS NOT NULL AND TRIM(parent_conversation_id) != '' THEN 1
                ELSE 0
            END FROM conversation_summaries
            """
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { return nil }
        var index = ConversationIndex()
        var result = sqlite3_step(query)
        while result == SQLITE_ROW {
            if let id = sqlite3_column_text(query, 0) {
                let digest = Self.digest(String(cString: id))
                if sqlite3_column_int(query, 1) == 1 { index.subagents.insert(digest) }
                else { index.main.insert(digest) }
            }
            result = sqlite3_step(query)
        }
        return result == SQLITE_DONE ? index : nil
    }

    private func updateSnapshot(at now: Date) {
        let calendar = Calendar.current
        let today = dayKey(for: now, calendar: calendar)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now).map { dayKey(for: $0, calendar: calendar) }
        var current = refreshQuotas()
        current.error = nil
        current.activeSignal = nil
        current.latestModel = nil
        current.statsReady = !hasPendingWork
        current.fetchedAt = Int(now.timeIntervalSince1970)
        if current.quotaSource == nil { current.error = "Cockpit Tools 配额缓存不可用" }
        if logsUnavailable { current.error = "Antigravity 本地用量日志不可用" }
        if !stats.files.isEmpty || (!logsUnavailable && discoveredAt != .distantPast) {
            var todayTokens = 0
            var yesterdayTokens = 0
            var total = 0
            var latest: ModelObservation?
            var confirmed: ModelObservation?
            let index = conversationIndex()
            if let index { knownSubagents = index.subagents }
            func newest(_ previous: ModelObservation?, _ candidate: ModelObservation) -> ModelObservation {
                guard let previous else { return candidate }
                return (candidate.time, candidate.name) > (previous.time, previous.name) ? candidate : previous
            }
            for (conversation, cursor) in stats.files {
                todayTokens = addingCounts(todayTokens, cursor.daily[today, default: 0])
                if let yesterday { yesterdayTokens = addingCounts(yesterdayTokens, cursor.daily[yesterday, default: 0]) }
                total = addingCounts(total, cursor.total)
                guard !knownSubagents.contains(conversation), cursor.isSubagent != true,
                      let model = cursor.latestModel else { continue }
                if index?.main.contains(conversation) == true {
                    confirmed = newest(confirmed, model)
                } else if cursor.isSubagent == false {
                    latest = newest(latest, model)
                }
            }
            if index != nil {
                if stats.lastConfirmedMain != confirmed {
                    stats.lastConfirmedMain = confirmed
                    dirty = true
                }
                if let confirmed { latest = newest(latest, confirmed) }
            } else {
                latest = stats.lastConfirmedMain ?? latest
            }
            current.todayTokens = todayTokens
            current.yesterdayTokens = yesterdayTokens
            current.cumulativeTokens = total
            current.latestModel = latest?.name
            current.activeSignal = latest.map {
                ActiveModelSignal(harness: .antigravity, modelID: $0.name, source: "agy-transcript",
                                  observedAt: Int($0.time.timeIntervalSince1970))
            }
        }
        snapshot = current
    }
}
