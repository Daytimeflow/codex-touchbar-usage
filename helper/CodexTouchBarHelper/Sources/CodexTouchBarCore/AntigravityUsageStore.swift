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
        let staleMessage = quotaSource?.hasPrefix("cockpit-") == true
            ? "配额缓存较旧（请确认 Cockpit Tools 运行中）" : "配额缓存较旧"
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
            statusMessage: quotaIsStale ? staleMessage : error,
            updatedAt: quotaUpdatedAt ?? fetchedAt,
            effortBadge: activeSignal?.effort, evidenceLabel: activeSignal?.evidence.label
        )
    }
}

public actor AntigravityUsageStore {
    enum BucketID: String {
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

    struct Quotas {
        var buckets: [BucketID: ZCodeQuota] = [:]
        var updatedAt: Int
        let source: String
        var windowDates: [BucketID: Int] = [:]

        var oldestWindowDate: Int {
            buckets.keys.map { windowDates[$0] ?? updatedAt }.min() ?? updatedAt
        }

        func unexpired(at now: Int) -> Quotas? {
            var result = self
            result.buckets = buckets.filter { $0.value.resetsAt.map { $0 > now } ?? true }
            return result.buckets.isEmpty ? nil : result
        }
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
        var skippingOversizedLine: Bool?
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
    private static let maxTranscriptLine = 4 * 1024 * 1024
    private static let maxTranscriptTails = 8 * 1024 * 1024
    private static let maxRPCBody = 1_048_576
    private static let transcriptPath = ".system_generated/logs/transcript.jsonl"

    private let cockpitHome: URL
    private let daemonDirectories: [URL]
    private var nativeQuotas: Quotas?
    private var cliQuotas: Quotas?
    private var lastCLIAttempt: TimeInterval?
    private var refreshingNative = false
    private var previousNativeQuotas: Quotas?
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
        summariesURL: URL? = nil,
        daemonDirectories: [URL] = [".gemini/antigravity/daemon", ".gemini/antigravity-ide/daemon"].map {
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent($0)
        }
    ) {
        self.cockpitHome = cockpitHome
        self.daemonDirectories = daemonDirectories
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
        if snapshot.fetchedAt == nil {
            updateSnapshot(at: Date())
            return snapshot
        }
        return refreshQuotas()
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
                                                   resetsAt: zcodeISOSeconds(bucket.resetTime).flatMap { $0 > 0 ? $0 : nil })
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
            var start = chunk.startIndex
            while let newline = chunk[start...].firstIndex(of: 10) {
                let segment = chunk[start..<newline]
                if cursor.skippingOversizedLine != true, tail.count + segment.count <= Self.maxTranscriptLine {
                    tail.append(segment)
                    if !tail.isEmpty { ingest(tail, into: &cursor) }
                }
                tail.removeAll()
                cursor.skippingOversizedLine = nil
                start = chunk.index(after: newline)
            }

            let remainder = chunk[start...]
            let end = offset + UInt64(chunk.count)
            if cursor.skippingOversizedLine != true {
                let lineSize = tail.count + remainder.count
                let otherTails = tails.reduce(0) { $0 + ($1.key == conversation ? 0 : $1.value.count) }
                if lineSize > Self.maxTranscriptLine || lineSize + otherTails > Self.maxTranscriptTails {
                    tail.removeAll()
                    cursor.skippingOversizedLine = true
                } else {
                    tail.append(remainder)
                }
            }
            if !tail.isEmpty, end == size, ingest(tail, into: &cursor) {
                tail.removeAll()
            }
            // A skipped prefix is committed with its skip state so reopening cannot parse its suffix.
            cursor.offset = end - UInt64(tail.count)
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
        refreshQuotas(now: Int(Date().timeIntervalSince1970))
    }

    private func refreshQuotas(now: Int) -> AntigravityUsageSnapshot {
        let quotas = nativeQuotas?.unexpired(at: now)
            ?? readPrimaryQuotas()?.unexpired(at: now)
            ?? readSQLiteQuotas()?.unexpired(at: now)
        var current = snapshot
        current.gemini5h = quotas?.buckets[.gemini5h]
        current.geminiWeekly = quotas?.buckets[.geminiWeekly]
        current.thirdParty5h = quotas?.buckets[.thirdParty5h]
        current.thirdPartyWeekly = quotas?.buckets[.thirdPartyWeekly]
        current.quotaUpdatedAt = quotas?.oldestWindowDate
        current.quotaSource = quotas?.source
        return current
    }

    public func refreshNativeQuotas() async -> AntigravityUsageSnapshot {
        await refreshNativeQuotas(
            clock: { (Int(Date().timeIntervalSince1970), ProcessInfo.processInfo.systemUptime) },
            readCLI: Self.readCLI
        )
    }

    func refreshNativeQuotas(clock: () -> (seconds: Int, uptime: TimeInterval),
                             readCLI: () async -> Quotas?) async -> AntigravityUsageSnapshot {
        guard !refreshingNative else { return refreshQuotas(now: clock().seconds) }
        refreshingNative = true
        defer { refreshingNative = false }
        var fresh = await Self.readRPC(daemonDirectories)
        guard !Task.isCancelled else { return refreshQuotas(now: clock().seconds) }
        if fresh == nil {
            let uptime = clock().uptime
            if lastCLIAttempt.map({ uptime - $0 >= 60 }) ?? true {
                lastCLIAttempt = uptime
                let response = await readCLI()
                guard !Task.isCancelled else { return refreshQuotas(now: clock().seconds) }
                cliQuotas = response
                fresh = response
            }
        }
        let now = clock().seconds
        // A throttled CLI response keeps its original observation date.
        nativeQuotas = (fresh ?? cliQuotas).map {
            Self.retainWindows($0, previous: previousNativeQuotas, now: now)
        }
        if let nativeQuotas { previousNativeQuotas = nativeQuotas }
        var current = refreshQuotas(now: now)
        if current.quotaSource != nil, current.error == "Antigravity 配额不可用" { current.error = nil }
        snapshot = current
        return current
    }

    private static func retainWindows(_ response: Quotas, previous: Quotas?, now: Int) -> Quotas {
        var result = response.unexpired(at: now) ?? Quotas(updatedAt: response.updatedAt, source: response.source)
        guard let previous else { return result }
        for (id, window) in previous.buckets {
            let observed = previous.windowDates[id] ?? previous.updatedAt
            guard response.buckets[id] == nil, let reset = window.resetsAt,
                  reset > now, now - observed < 86400 else { continue }
            result.buckets[id] = window
            result.windowDates[id] = observed
        }
        return result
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
        var current = refreshQuotas(now: Int(now.timeIntervalSince1970))
        current.error = nil
        current.activeSignal = nil
        current.latestModel = nil
        current.statsReady = !hasPendingWork
        current.fetchedAt = Int(now.timeIntervalSince1970)
        if current.quotaSource == nil { current.error = "Antigravity 配额不可用" }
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
                                  observedAt: Int($0.time.timeIntervalSince1970), evidence: .sessionHistory,
                                  effort: Self.modelEffort($0.name))
            }
        }
        snapshot = current
    }
}

private final class AntigravityLoopbackDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

extension AntigravityUsageStore {
    struct Daemon: Decodable {
        let pid: Int32
        let httpPort: Int?
        let httpsPort: Int?
        fileprivate let csrfToken: String
    }

    static func newestDaemon(in directories: [URL]) -> Daemon? {
        let candidates = directories.flatMap {
            (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? []
        }.compactMap { url -> (URL, Date)? in
            let name = url.lastPathComponent
            guard (name.hasPrefix("hub_") || name.hasPrefix("ls_")), url.pathExtension == "json",
                  let info = fileMetadata(for: url), info.st_mode & S_IFMT == S_IFREG,
                  info.st_size <= 16384 else { return nil }
            return (url, modificationDate(from: info))
        }.sorted { ($0.1, $0.0.path) > ($1.1, $1.0.path) }
        for (url, _) in candidates {
            guard let data = try? Data(contentsOf: url), data.count <= 16384,
                  let daemon = try? JSONDecoder().decode(Daemon.self, from: data),
                  daemon.pid > 0, kill(daemon.pid, 0) == 0,
                  [daemon.httpPort, daemon.httpsPort].compactMap({ $0 }).contains(where: (1...65535).contains),
                  !daemon.csrfToken.isEmpty, daemon.csrfToken.utf8.count <= 4096,
                  daemon.csrfToken.utf8.allSatisfy({ (33...126).contains($0) }) else { continue }
            return daemon
        }
        return nil
    }

    static func modelEffort(_ name: String) -> String? {
        let model = name.lowercased()
        return [("-extra-low", "low"), ("-xhigh", "xhigh"), ("-extra", "xhigh"), ("-max", "max"),
                ("-high", "high"), ("-medium", "medium"), ("-low", "low")]
            .first { model.hasSuffix($0.0) }?.1
    }

    static func parseNativeQuota(_ data: Data, source: String, now: Int) -> Quotas? {
        guard data.count <= maxRPCBody,
              let root = try? JSONSerialization.jsonObject(with: data) as? JSONObject else { return nil }
        let command = root["command"] as? JSONObject
        let payload = command?["data"] as? JSONObject ?? root
        guard payload["signedIn"] as? Bool != false, payload["isSignedIn"] as? Bool != false else { return nil }
        let summary = payload["response"] as? JSONObject ?? payload["quotaSummary"] as? JSONObject
            ?? payload["quota_summary"] as? JSONObject ?? payload
        var result = Quotas(updatedAt: now, source: source)
        func add(_ id: BucketID, _ value: JSONObject) {
            guard let fraction = doubleValue(value["remainingFraction"] ?? value["remaining_fraction"]), fraction.isFinite,
                  (0...1).contains(fraction) else { return }
            let resetsAt = zcodeISOSeconds(value["resetTime"] ?? value["reset_time"]).flatMap { $0 > 0 ? $0 : nil }
            let quota = ZCodeQuota(usedPercent: (1 - fraction) * 100, resetsAt: resetsAt)
            if (result.buckets[id]?.usedPercent ?? -1) < (quota.usedPercent ?? -1) { result.buckets[id] = quota }
        }
        for group in summary["groups"] as? [JSONObject] ?? [] {
            for bucket in group["buckets"] as? [JSONObject] ?? [] {
                if let id = stringValue(bucket["bucketId"] ?? bucket["id"]).flatMap(BucketID.init(rawValue:)) {
                    add(id, bucket)
                }
            }
        }
        if result.buckets.isEmpty {
            let status = payload["userStatus"] as? JSONObject
            let config = status?["cascadeModelConfigData"] as? JSONObject
            for model in config?["clientModelConfigs"] as? [JSONObject] ?? [] {
                guard let quota = model["quotaInfo"] as? JSONObject else { continue }
                if let id = stringValue(quota["bucketId"]).flatMap(BucketID.init(rawValue:)) {
                    add(id, quota)
                    continue
                }
                guard let label = stringValue(model["label"] ?? model["modelName"]), !label.isEmpty else { continue }
                let normalizedLabel = label.lowercased()
                let gemini = normalizedLabel.contains("gemini") || normalizedLabel.contains("orchestrator")
                let weekly = quota["window"] as? String == "weekly"
                    || (zcodeISOSeconds(quota["resetTime"]).map { $0 - now > 5 * 3600 } ?? false)
                add(gemini ? (weekly ? .geminiWeekly : .gemini5h) : (weekly ? .thirdPartyWeekly : .thirdParty5h), quota)
            }
        }
        return result.buckets.isEmpty ? nil : result
    }

    static let quotaRPCRequests: [(method: String, body: String)] = [
        ("RetrieveUserQuotaSummary", #"{"forceRefresh":true}"#),
        ("RetrieveUserQuotaSummary", #"{"forceRefresh":false}"#),
        ("GetUserStatus", #"{"metadata":{"ideName":"antigravity"}}"#)
    ]

    private static func readRPC(_ directories: [URL]) async -> Quotas? {
        guard let daemon = newestDaemon(in: directories) else { return nil }
        let timeout: TimeInterval = 6
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration, delegate: AntigravityLoopbackDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        for (scheme, port) in [("http", daemon.httpPort), ("https", daemon.httpsPort)] {
            guard let port, (1...65535).contains(port) else { continue }
            for (method, body) in quotaRPCRequests {
                guard !Task.isCancelled, kill(daemon.pid, 0) == 0,
                      let url = URL(string: "\(scheme)://127.0.0.1:\(port)/exa.language_server_pb.LanguageServerService/\(method)")
                else { return nil }
                var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
                request.httpMethod = "POST"
                request.httpBody = Data(body.utf8)
                request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
                request.setValue(daemon.csrfToken, forHTTPHeaderField: "X-Codeium-Csrf-Token")
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                if let data = try? await readRPCBody(session, request: request),
                   let quotas = parseNativeQuota(data, source: "agy-rpc", now: Int(Date().timeIntervalSince1970)) {
                    return quotas
                }
            }
        }
        return nil
    }

    private static func readRPCBody(_ session: URLSession, request: URLRequest) async throws -> Data {
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            guard data.count <= maxRPCBody else { throw URLError(.dataLengthExceedsMaximum) }
        }
        return data
    }

    private static func readCLI() async -> Quotas? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let environment = ProcessInfo.processInfo.environment
        let paths = [home.appendingPathComponent(".local/bin/agy").path, "/opt/homebrew/bin/agy", "/usr/local/bin/agy"]
            + (environment["PATH"] ?? "").split(separator: ":").filter { $0.hasPrefix("/") }.map { "\($0)/agy" }
        guard let binary = paths.first(where: FileManager.default.isExecutableFile(atPath:)) else { return nil }
        let process = Process()
        let pipe = Pipe()
        let handle = pipe.fileHandleForReading
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["usage", "--json"]
        process.environment = environment.merging(["AGY_CLI_DISABLE_AUTO_UPDATE": "true"]) { _, new in new }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let fd = handle.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else { return nil }
        do { try process.run() } catch { return nil }
        defer {
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
            try? handle.close()
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 8
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while !Task.isCancelled, ProcessInfo.processInfo.systemUptime < deadline {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                output.append(contentsOf: buffer.prefix(count))
                guard output.count <= 1024 * 1024 else { return nil }
                continue
            }
            if count < 0, errno != EAGAIN, errno != EINTR { return nil }
            if count == 0, !process.isRunning {
                guard process.terminationStatus == 0 else { return nil }
                return parseNativeQuota(output, source: "agy-cli", now: Int(Date().timeIntervalSince1970))
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return nil
    }
}
