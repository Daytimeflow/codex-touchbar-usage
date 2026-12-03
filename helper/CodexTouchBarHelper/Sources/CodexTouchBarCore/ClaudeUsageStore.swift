import Darwin
import Foundation
import zlib

public struct ClaudeUsageSnapshot: Codable, Equatable {
    public var activeSignal: ActiveModelSignal?
    public var fiveHour: ZCodeQuota?
    public var sevenDay: ZCodeQuota?
    public var sevenDayOpus: ZCodeQuota?
    public var sevenDaySonnet: ZCodeQuota?
    public var quotaUpdatedAt: Int?
    public var quotaSource: String?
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
        fiveHour = try values.decodeIfPresent(ZCodeQuota.self, forKey: .fiveHour)
        sevenDay = try values.decodeIfPresent(ZCodeQuota.self, forKey: .sevenDay)
        sevenDayOpus = try values.decodeIfPresent(ZCodeQuota.self, forKey: .sevenDayOpus)
        sevenDaySonnet = try values.decodeIfPresent(ZCodeQuota.self, forKey: .sevenDaySonnet)
        quotaUpdatedAt = try values.decodeIfPresent(Int.self, forKey: .quotaUpdatedAt)
        quotaSource = try values.decodeIfPresent(String.self, forKey: .quotaSource)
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
        var effort: String? = nil
        var speed: String? = nil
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
    private var quotaReader: ClaudeLocalQuotaReader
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
        settingsURL: URL? = nil,
        usageCacheURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json"),
        desktopCacheURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/Cache/Cache_Data")
    ) {
        quotaReader = ClaudeLocalQuotaReader(codeURL: usageCacheURL, desktopURL: desktopCacheURL)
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
        quotaReader.update(&snapshot, now: now)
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
              let message = record["message"] as? JSONObject, message["model"] as? String != "<synthetic>" else { return }
        let time = zcodeDate(record["timestamp"]) ?? fallbackDate
        let model = ActiveModelSignal.identifier(stringValue(message["model"]))
        if let model, cache.latestAssistantModel.map({ (time, model) > ($0.time, $0.model) }) ?? true {
            let effort = ActiveModelSignal.normalizedEffort(stringValue(record["perTurnEffort"])
                ?? stringValue(message["perTurnEffort"]) ?? stringValue(record["effort"]) ?? stringValue(message["effort"]))
            let usage = message["usage"] as? JSONObject
            cache.latestAssistantModel = ModelObservation(time: time, model: model, effort: effort,
                speed: usage?["speed"] as? String == "fast" ? "fast" : nil)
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
                                               observedAt: Int(modificationDate(from: metadata).timeIntervalSince1970), evidence: .configured)
        }
        let settingsModel = settingsSignal?.modelID == nil ? nil : settingsSignal
        if let newest = ActiveModelSignal.newest(settingsModel, latestMessageSignal) {
            snapshot.activeSignal = ActiveModelSignal(harness: .claude, modelID: newest.modelID,
                                                       baseURLHost: settingsSignal?.baseURLHost, source: newest.source,
                                                       observedAt: newest.observedAt, evidence: newest.evidence, effort: newest.effort,
                                                       speedMode: newest.speedMode)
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
                                  observedAt: Int(observation.time.timeIntervalSince1970), evidence: .sessionHistory,
                                  effort: observation.effort, speedMode: observation.speed)
            }
        }
    }
}

private struct ClaudeLocalQuotaReader {
    struct Window: Decodable {
        let utilization: Double
        let resets_at: String?

        var quota: ZCodeQuota? {
            guard utilization.isFinite, (0...100).contains(utilization) else { return nil }
            return ZCodeQuota(usedPercent: utilization, resetsAt: zcodeISOSeconds(resets_at))
        }
    }

    struct ScopedLimit: Decodable {
        let kind: String?
        let model: String?
        let utilization: Double?
        let resets_at: String?
    }

    struct Usage: Decodable {
        let five_hour: Window?
        let seven_day: Window?
        let seven_day_opus: Window?
        let seven_day_sonnet: Window?
        let limits: [ScopedLimit]?

        func scoped(_ model: String) -> ZCodeQuota? {
            let direct = model == "opus" ? seven_day_opus : seven_day_sonnet
            if let quota = direct?.quota { return quota }
            guard let limit = limits?.first(where: {
                $0.kind == "weekly_scoped" && $0.model?.lowercased().contains(model) == true
            }), let utilization = limit.utilization else { return nil }
            return Window(utilization: utilization, resets_at: limit.resets_at).quota
        }
    }

    private struct CodeCache: Decodable {
        struct Account: Decodable { let accountUuid: String? }
        struct Sample: Decodable {
            let fetchedAtMs: Int
            let accountUuid: String?
            let utilization: Usage
        }
        let oauthAccount: Account?
        let cachedUsageUtilization: Sample?
    }

    private struct Sample {
        let usage: Usage
        let date: Int
        let source: String
    }

    private struct FileVersion: Equatable {
        let url: URL
        let size: Int
        let modified: Date

        init?(_ url: URL) {
            guard let info = fileMetadata(for: url), info.st_mode & S_IFMT == S_IFREG else { return nil }
            self.url = url
            size = Int(info.st_size)
            modified = modificationDate(from: info)
        }
    }

    let codeURL: URL
    let desktopURL: URL
    private var desktopVersions: [FileVersion] = []
    private var desktopSamples: [Sample] = []
    private var scannedAt = Date.distantPast
    private static let maxEntry = 256 * 1024

    init(codeURL: URL, desktopURL: URL) {
        self.codeURL = codeURL
        self.desktopURL = desktopURL
    }

    mutating func update(_ snapshot: inout ClaudeUsageSnapshot, now: Date) {
        if now.timeIntervalSince(scannedAt) >= 60 {
            scannedAt = now
            let urls = (try? FileManager.default.contentsOfDirectory(at: desktopURL, includingPropertiesForKeys: nil)) ?? []
            let candidates = urls.filter { $0.lastPathComponent.hasSuffix("_0") }.compactMap(FileVersion.init)
                .filter { $0.size <= Self.maxEntry && now.timeIntervalSince($0.modified) < 7 * 86400 }
                .sorted { ($0.modified, $0.url.path) > ($1.modified, $1.url.path) }.prefix(200)
            if candidates.elementsEqual(desktopVersions) == false {
                desktopVersions = Array(candidates)
                desktopSamples = candidates.compactMap(Self.readDesktop)
            }
        }
        var samples = desktopSamples
        if let code = Self.readCode(codeURL) { samples.append(code) }
        let seconds = Int(now.timeIntervalSince1970)
        samples = samples.filter { $0.date > seconds - 7 * 86400 && $0.date <= seconds + 300 }
            .sorted { $0.date > $1.date }
        snapshot.fiveHour = nil
        snapshot.sevenDay = nil
        snapshot.sevenDayOpus = nil
        snapshot.sevenDaySonnet = nil
        snapshot.quotaUpdatedAt = nil
        snapshot.quotaSource = nil
        func unexpired(_ quota: ZCodeQuota?) -> ZCodeQuota? {
            guard let quota, quota.resetsAt.map({ $0 > seconds }) ?? true else { return nil }
            return quota
        }
        for sample in samples {
            let five = unexpired(sample.usage.five_hour?.quota)
            let seven = unexpired(sample.usage.seven_day?.quota)
            let opus = unexpired(sample.usage.scoped("opus"))
            let sonnet = unexpired(sample.usage.scoped("sonnet"))
            guard five != nil || seven != nil || opus != nil || sonnet != nil else { continue }
            snapshot.fiveHour = five
            snapshot.sevenDay = seven
            snapshot.sevenDayOpus = opus
            snapshot.sevenDaySonnet = sonnet
            snapshot.quotaUpdatedAt = sample.date
            snapshot.quotaSource = sample.source
            break
        }
    }

    private static func readCode(_ url: URL) -> Sample? {
        autoreleasepool {
            guard let version = FileVersion(url), version.size <= 16 * 1024 * 1024,
                  let bytes = try? Data(contentsOf: url),
                  let cache = try? JSONDecoder().decode(CodeCache.self, from: bytes),
                  let sample = cache.cachedUsageUtilization,
                  cache.oauthAccount?.accountUuid == nil || sample.accountUuid == nil
                    || cache.oauthAccount?.accountUuid == sample.accountUuid else { return nil }
            return Sample(usage: sample.utilization, date: sample.fetchedAtMs / 1000, source: "claude-code-cache")
        }
    }

    private static func readDesktop(_ file: FileVersion) -> Sample? {
        let fd = open(file.url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size == file.size else { return nil }
        func read(_ count: Int, at offset: Int) -> Data? {
            guard count >= 0, offset >= 0, offset <= file.size, count <= file.size - offset else { return nil }
            try? handle.seek(toOffset: UInt64(offset))
            guard let bytes = try? handle.read(upToCount: count), bytes.count == count else { return nil }
            return bytes
        }
        func u32(_ data: Data, _ offset: Int) -> Int {
            Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }.littleEndian)
        }
        let initial = Data([0x30, 0x5c, 0x72, 0xa7, 0x1b, 0x6d, 0xfb, 0xfc])
        let final = Data([0xd8, 0x41, 0x0d, 0x97, 0x45, 0x6f, 0xfa, 0xf4])
        guard let header = read(24, at: 0), header.starts(with: initial) else { return nil }
        let keyLength = u32(header, 12)
        guard (1...4072).contains(keyLength), let bytes = read(keyLength, at: 24),
              let key = String(data: bytes, encoding: .utf8) else { return nil }
        let prefix = #"^[01]/[0-9]+/(?:_dk_.* )?"#
        let url = key.replacingOccurrences(of: prefix, with: "", options: .regularExpression)
        guard url.range(of: #"^https://claude\.ai/api/organizations/[A-Za-z0-9-]+/usage\z"#,
                        options: .regularExpression) != nil else { return nil }

        // Chromium stores the response body in stream 1, followed by stream 0 metadata.
        let bodyStart = 24 + keyLength
        guard let eof = read(24, at: file.size - 24), eof.starts(with: final) else { return nil }
        let metadataSize = u32(eof, 16)
        let metadataStart = file.size - 24 - (u32(eof, 8) & 2 == 0 ? 0 : 32) - metadataSize
        let bodyEnd = metadataStart - 24
        guard bodyEnd > bodyStart, let bodyEOF = read(24, at: bodyEnd), bodyEOF.starts(with: final),
              let statusPrefix = read(min(metadataSize, 256), at: metadataStart),
              let status = statusPrefix.range(of: Data("HTTP/".utf8)),
              statusPrefix[status.upperBound...].prefix(12).contains(32),
              let codeStart = statusPrefix[status.upperBound...].firstIndex(of: 32),
              statusPrefix.dropFirst(codeStart + 1).starts(with: Data("200".utf8)),
              [0, 13, 32].contains(statusPrefix.dropFirst(codeStart + 4).first ?? 0),
              let body = read(bodyEnd - bodyStart, at: bodyStart) else { return nil }
        guard let usage = (try? JSONDecoder().decode(Usage.self, from: body))
            ?? Self.inflate(body).flatMap({ try? JSONDecoder().decode(Usage.self, from: $0) }) else { return nil }
        return Sample(usage: usage, date: Int(file.modified.timeIntervalSince1970), source: "claude-desktop-cache")
    }

    private static func inflate(_ data: Data) -> Data? {
        var stream = z_stream()
        guard inflateInit2_(&stream, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { inflateEnd(&stream) }
        var output = Data(count: maxEntry)
        let result = data.withUnsafeBytes { input in
            output.withUnsafeMutableBytes { decoded in
                stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
                stream.avail_in = UInt32(input.count)
                stream.next_out = decoded.bindMemory(to: UInt8.self).baseAddress
                stream.avail_out = UInt32(decoded.count)
                return zlib.inflate(&stream, Z_FINISH)
            }
        }
        return result == Z_STREAM_END ? Data(output.prefix(Int(stream.total_out))) : nil
    }
}
