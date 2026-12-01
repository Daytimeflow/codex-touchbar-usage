import Darwin
import Foundation

public struct ClaudeUsageSnapshot: Codable, Equatable {
    public var activeSignal: ActiveModelSignal?
    public var todayTokens: Int?
    public var yesterdayTokens: Int?
    public var cumulativeTokens: Int?
    public var todayMessages: Int?
    public var cacheHitRatio: Double?
    public var latestModel: String?
    public var fetchedAt: Int?
    public var error: String?
    public var statsReady: Bool = true

    init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        activeSignal = try values.decodeIfPresent(ActiveModelSignal.self, forKey: .activeSignal)
        todayTokens = try values.decodeIfPresent(Int.self, forKey: .todayTokens)
        yesterdayTokens = try values.decodeIfPresent(Int.self, forKey: .yesterdayTokens)
        cumulativeTokens = try values.decodeIfPresent(Int.self, forKey: .cumulativeTokens)
        todayMessages = try values.decodeIfPresent(Int.self, forKey: .todayMessages)
        cacheHitRatio = try values.decodeIfPresent(Double.self, forKey: .cacheHitRatio)
        latestModel = try values.decodeIfPresent(String.self, forKey: .latestModel)
        fetchedAt = try values.decodeIfPresent(Int.self, forKey: .fetchedAt)
        error = try values.decodeIfPresent(String.self, forKey: .error)
        statsReady = try values.decodeIfPresent(Bool.self, forKey: .statsReady) ?? true
    }

    public func toPanelModel() -> TouchBarPanelModel {
        let todayCount = statsReady ? UsageFormatting.tokenCount(todayTokens) : "…"
        let yesterdayCount = statsReady ? UsageFormatting.tokenCount(yesterdayTokens) : "…"
        let today = "今日 " + todayCount
        let cumulative = "累计 " + (statsReady ? UsageFormatting.tokenCount(cumulativeTokens) : "…")
        let messages = todayMessages.map { "\($0)次" } ?? "--"
        let cache = UsageFormatting.percentLabel(cacheHitRatio.map { $0 * 100 })
        let model = UsageFormatting.shortModelName(latestModel)
        let todayRatio = todayTokens.flatMap { count -> Double? in
            let scale = max(count, yesterdayTokens ?? 0)
            return scale > 0 ? Double(count) / Double(scale) : nil
        }
        return TouchBarPanelModel(
            harness: .claude, title: "Claude", accent: .claudeTerracotta,
            row1: .metricBar(label: "今日", fillRatio: statsReady ? todayRatio : nil, primaryText: todayCount, secondaryText: messages),
            row2: .metricBar(label: "模型", fillRatio: cacheHitRatio, primaryText: model, secondaryText: "缓存 " + cache),
            summaryRow1: today, summaryRow2: cumulative,
            details: [
                PanelDetailEntry(title: "今日Token", value: todayCount),
                PanelDetailEntry(title: "昨日Token", value: yesterdayCount),
                PanelDetailEntry(title: "缓存命中", value: cache),
                PanelDetailEntry(title: "今日回复", value: messages),
                PanelDetailEntry(title: "最近模型", value: model)
            ],
            detailSummary1: today, detailSummary2: cumulative,
            health: !statsReady ? .loading
                : error != nil ? (fetchedAt == nil ? .error : .stale) : (fetchedAt == nil ? .loading : .live),
            statusMessage: error, updatedAt: fetchedAt)
    }
}

public actor ClaudeUsageStore {
    private struct Message: Codable, Equatable {
        var input: Int
        var output: Int
        var cacheCreation: Int
        var cacheRead: Int
        var firstSeen: Date
        var modelSeen: Date?
        var model: String?

        var total: Int { [input, output, cacheCreation, cacheRead].reduce(0, addingCounts) }

        mutating func merge(_ other: Self) {
            input = max(input, other.input)
            output = max(output, other.output)
            cacheCreation = max(cacheCreation, other.cacheCreation)
            cacheRead = max(cacheRead, other.cacheRead)
            firstSeen = min(firstSeen, other.firstSeen)
            if let time = other.modelSeen,
               (time, other.model ?? "") >= (modelSeen ?? .distantPast, model ?? "") {
                modelSeen = time
                model = other.model
            }
        }
    }

    private struct Cursor: Codable, Equatable {
        let identity: String
        var offset: UInt64 = 0
        var skippingOversizedLine = false
    }

    private struct Tail {
        let identity: String
        var offset: UInt64
        var data: Data
    }

    private struct ModelObservation: Codable {
        let time: Date
        let model: String
    }

    private struct Settings: Decodable {
        struct Environment: Decodable {
            let host: String?
            let model: String?
            let opus: String?
            let sonnet: String?
            let haiku: String?

            private enum CodingKeys: String, CodingKey {
                case baseURL = "ANTHROPIC_BASE_URL"
                case model = "ANTHROPIC_MODEL"
                case opus = "ANTHROPIC_DEFAULT_OPUS_MODEL"
                case sonnet = "ANTHROPIC_DEFAULT_SONNET_MODEL"
                case haiku = "ANTHROPIC_DEFAULT_HAIKU_MODEL"
            }

            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                host = (try? values.decode(String.self, forKey: .baseURL))
                    .flatMap { URL(string: $0)?.host?.lowercased() }
                model = try? values.decode(String.self, forKey: .model)
                opus = try? values.decode(String.self, forKey: .opus)
                sonnet = try? values.decode(String.self, forKey: .sonnet)
                haiku = try? values.decode(String.self, forKey: .haiku)
            }
        }

        let model: String?
        let env: Environment?

        var effectiveModel: String? {
            let mapped: String?
            switch model?.lowercased() {
            case "opus": mapped = env?.opus
            case "sonnet": mapped = env?.sonnet
            case "haiku": mapped = env?.haiku
            default: mapped = nil
            }
            return [env?.model, mapped, model].compactMap(ActiveModelSignal.identifier).first
        }
    }

    private struct Cache: Codable {
        let rootPath: String
        var files: [String: Cursor] = [:]
        var messages: [String: Message] = [:]
        var latestAssistantModel: ModelObservation?
    }

    private let projectsRoot: URL
    private let settingsURL: URL
    private var latestMessageSignal: ActiveModelSignal?
    private let cacheFile: URL
    private var cache: Cache
    private var snapshot = ClaudeUsageSnapshot()
    private var queued: Set<String> = []
    private var tails: [String: Tail] = [:]
    private var discoveredAt = Date.distantPast
    private var persistedAt = Date.distantPast
    private var renderedDay: String?
    private var dirty = false
    public private(set) var hasPendingWork = false

    public init(
        projectsRoot: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects"),
        cacheDirectory: URL = UsageStoreConfiguration.defaultCodexHome().appendingPathComponent("touchbar-usage"),
        settingsURL: URL? = nil
    ) {
        self.projectsRoot = projectsRoot.standardizedFileURL
        self.settingsURL = settingsURL ?? projectsRoot.deletingLastPathComponent().appendingPathComponent("settings.json")
        self.cacheFile = cacheDirectory.appendingPathComponent("claude-stats-cache.json")
        let stored = (try? Data(contentsOf: cacheFile)).flatMap { try? JSONDecoder().decode(Cache.self, from: $0) }
        self.cache = stored.flatMap { $0.rootPath == projectsRoot.standardizedFileURL.path ? $0 : nil }
            ?? Cache(rootPath: projectsRoot.standardizedFileURL.path)
    }

    public func cachedSnapshot() -> ClaudeUsageSnapshot { snapshot }

    public func logsChanged(_ paths: [String]) {
        let prefix = projectsRoot.path + "/"
        let changed = paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        queued.formUnion(changed.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".jsonl") })
        hasPendingWork = !queued.isEmpty
    }

    public func invalidateDiscovery() { discoveredAt = .distantPast }

    public func refreshLocal() -> ClaudeUsageSnapshot {
        let now = Date()
        if now.timeIntervalSince(discoveredAt) >= 60 {
            if FileManager.default.fileExists(atPath: projectsRoot.path) {
                queued.formUnion(jsonlFiles(under: projectsRoot).map(\.path))
                discoveredAt = now
                snapshot.error = nil
            } else {
                snapshot.error = "Claude projects unavailable"
            }
        }

        var budget = 2 * 1024 * 1024
        var hadReadError = false
        // Finish queued tails before new files, with a stable order for equivalent records.
        let paths = queued.sorted { (tails[$0] == nil ? 1 : 0, $0) < (tails[$1] == nil ? 1 : 0, $1) }
        for path in paths {
            guard !Task.isCancelled, budget > 0 else { break }
            do {
                if try scan(path, budget: &budget) { queued.remove(path) }
            } catch {
                hadReadError = true
                queued.remove(path)
                invalidateDiscovery()
            }
        }
        let wasReady = snapshot.statsReady
        hasPendingWork = !queued.isEmpty
        snapshot.statsReady = !hasPendingWork
        if hadReadError { snapshot.error = "Claude log unavailable" }
        let day = dayKey(for: now)
        let needsRender = renderedDay != day
        if needsRender, snapshot.error == nil || !cache.messages.isEmpty {
            updateStats(at: now)
            renderedDay = day
        }
        if snapshot.statsReady, snapshot.error == nil, needsRender || !wasReady {
            snapshot.fetchedAt = Int(now.timeIntervalSince1970)
        }
        updateActiveSignal()
        if now.timeIntervalSince(persistedAt) >= 30 { flush() }
        return snapshot
    }

    public func flushLocalStats() { flush() }

    public func flush() {
        guard dirty, let data = try? JSONEncoder().encode(cache) else { return }
        do {
            try ZCodeAtomicFile.write(data, to: cacheFile)
            dirty = false
            persistedAt = Date()
        } catch {}
    }

    private func scan(_ path: String, budget: inout Int) throws -> Bool {
        let url = URL(fileURLWithPath: path)
        guard let info = fileMetadata(for: url), info.st_mode & S_IFMT == S_IFREG, info.st_size >= 0 else {
            tails.removeValue(forKey: path)
            return true
        }
        let size = UInt64(info.st_size)
        let identity = "\(info.st_dev):\(info.st_ino)"
        let saved = cache.files[path]
        var cursor = saved.flatMap { $0.identity == identity && $0.offset <= size ? $0 : nil }
            ?? Cursor(identity: identity)
        var tail = tails[path].flatMap { $0.identity == identity && $0.offset <= size ? $0 : nil }
            ?? Tail(identity: identity, offset: cursor.offset, data: Data())
        if tail.offset < size {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            try handle.seek(toOffset: tail.offset)
            let chunk = try handle.read(upToCount: Int(min(UInt64(budget), size - tail.offset))) ?? Data()
            guard !chunk.isEmpty else { return true }
            budget -= chunk.count
            tail.offset += UInt64(chunk.count)
            tail.data.append(chunk)

            if let newline = tail.data.lastIndex(of: 10) {
                let lines = tail.data.prefix(through: newline)
                for line in lines.split(separator: 10, omittingEmptySubsequences: false).dropLast() {
                    if cursor.skippingOversizedLine {
                        cursor.skippingOversizedLine = false
                    } else {
                        ingest(line, fallbackDate: modificationDate(from: info))
                    }
                }
                tail.data = Data(tail.data.dropFirst(lines.count))
                cursor.offset = tail.offset - UInt64(tail.data.count)
            }
            // Bound unfinished records in memory without treating their suffix as a new record.
            let otherTails = tails.reduce(0) { $0 + ($1.key == path ? 0 : $1.value.data.count) }
            if tail.data.count + otherTails > 8 * 1024 * 1024 {
                cursor.skippingOversizedLine = true
                cursor.offset = tail.offset
                tail.data.removeAll()
            }
        }
        tails[path] = tail.data.isEmpty ? nil : tail
        if cursor != saved {
            cache.files[path] = cursor
            dirty = true
        }
        return tail.offset >= size
    }

    private func ingest(_ line: Data, fallbackDate: Date) {
        guard let record = try? JSONSerialization.jsonObject(with: line) as? JSONObject,
              record["type"] as? String == "assistant",
              let message = record["message"] as? JSONObject else { return }
        let time = zcodeDate(record["timestamp"]) ?? fallbackDate
        let model = ActiveModelSignal.identifier(stringValue(message["model"]))
        if let model, cache.latestAssistantModel.map({ (time, model) > ($0.time, $0.model) }) ?? true {
            cache.latestAssistantModel = ModelObservation(time: time, model: model)
            renderedDay = nil
            dirty = true
        }
        guard let usage = message["usage"] as? JSONObject,
              let id = stringValue(message["id"]) ?? stringValue(record["uuid"]) else { return }
        let counts = ["input_tokens", "output_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"]
            .map { Int(zcodeNonNegativeInteger(usage[$0]) ?? 0) }
        let incoming = Message(input: counts[0], output: counts[1], cacheCreation: counts[2], cacheRead: counts[3],
                               firstSeen: time, modelSeen: model == nil ? nil : time, model: model)
        var merged = cache.messages[id] ?? incoming
        merged.merge(incoming)
        if cache.messages[id] != merged {
            cache.messages[id] = merged
            renderedDay = nil
            dirty = true
        }
    }

    private func updateActiveSignal() {
        var settingsSignal: ActiveModelSignal?
        if let metadata = fileMetadata(for: settingsURL),
           let data = try? Data(contentsOf: settingsURL),
           let settings = try? JSONDecoder().decode(Settings.self, from: data) {
            settingsSignal = ActiveModelSignal(harness: .claude, modelID: settings.effectiveModel,
                                               baseURLHost: settings.env?.host, source: "claude-settings",
                                               observedAt: Int(modificationDate(from: metadata).timeIntervalSince1970))
        }
        let settingsModel = settingsSignal?.modelID == nil ? nil : settingsSignal
        if let newest = ActiveModelSignal.newest(settingsModel, latestMessageSignal) {
            snapshot.activeSignal = ActiveModelSignal(harness: .claude, modelID: newest.modelID,
                                                       baseURLHost: settingsSignal?.baseURLHost, source: newest.source,
                                                       observedAt: newest.observedAt)
        } else {
            snapshot.activeSignal = settingsSignal?.baseURLHost == nil ? nil : settingsSignal
        }
    }

    private func updateStats(at now: Date) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        var todayTokens = 0
        var yesterdayTokens = 0
        var cumulativeTokens = 0
        var todayMessages = 0
        var cachedInput = 0.0
        var totalInput = 0.0
        var latestModel: (Date, String)?
        for message in cache.messages.values {
            cumulativeTokens = addingCounts(cumulativeTokens, message.total)
            if message.firstSeen >= today {
                todayTokens = addingCounts(todayTokens, message.total)
                todayMessages += 1
                cachedInput += Double(message.cacheRead)
                totalInput += Double(message.input) + Double(message.cacheCreation) + Double(message.cacheRead)
            } else if message.firstSeen >= yesterday {
                yesterdayTokens = addingCounts(yesterdayTokens, message.total)
            }
            if let time = message.modelSeen, let model = message.model,
               latestModel.map({ (time, model) > $0 }) ?? true {
                latestModel = (time, model)
            }
        }
        snapshot.todayTokens = todayTokens
        snapshot.yesterdayTokens = yesterdayTokens
        snapshot.cumulativeTokens = cumulativeTokens
        snapshot.todayMessages = todayMessages
        snapshot.cacheHitRatio = totalInput > 0 ? cachedInput / totalInput : nil
        snapshot.latestModel = latestModel?.1
        let observation = cache.latestAssistantModel ?? latestModel.map { ModelObservation(time: $0.0, model: $0.1) }
        latestMessageSignal = observation.flatMap { observation in
            ActiveModelSignal.identifier(observation.model).map {
                ActiveModelSignal(harness: .claude, modelID: $0, source: "claude-jsonl",
                                  observedAt: Int(observation.time.timeIntervalSince1970))
            }
        }
    }
}
