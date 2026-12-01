import Foundation

public final class TokenStatsStore {
    private let codexHome: URL
    private let cacheFile: URL
    private let version = 1
    private let normalDays = 2
    private var cache: JSONObject?
    private var inventory: [URL] = []
    private var discoveredAt = Date.distantPast
    private var changedPaths: Set<String> = []
    private var pending: [String: Data] = [:]
    private var readOffsets: [String: UInt64] = [:]
    private var dirty = false
    private var persistedAt = Date.distantPast
    public private(set) var hasPendingWork = false

    public init(codexHome: URL, cacheFile: URL) {
        self.codexHome = codexHome
        self.cacheFile = cacheFile
    }

    public func logsChanged(_ paths: [String]) {
        let root = codexHome.appendingPathComponent("sessions").path + "/"
        changedPaths.formUnion(paths.filter { $0.hasPrefix(root) && $0.hasSuffix(".jsonl") })
    }

    public func invalidateDiscovery() { discoveredAt = .distantPast }

    public func flush() {
        guard dirty, let cache else { return }
        do {
            try writeJSONObject(cache, to: cacheFile)
            dirty = false
            persistedAt = Date()
        } catch { }
    }

    public func load(fullScan: Bool = false) -> TokenStats {
        let now = Date()
        var cache = fullScan ? emptyCache() : (self.cache ?? loadCache())
        if fullScan {
            pending.removeAll()
            readOffsets.removeAll()
        }
        var filesCache = cache["files"] as? JSONObject ?? [:]
        var daily = cache["daily"] as? JSONObject ?? [:]
        var total = intValue(cache["total"]) ?? 0

        if fullScan || now.timeIntervalSince(discoveredAt) >= 60 {
            inventory = candidateFiles(cache: cache, fullScan: fullScan)
            discoveredAt = now
        }
        let changed = changedPaths.sorted().map { URL(fileURLWithPath: $0) }
        changedPaths.removeAll()
        let changedKeys = Set(changed.map(\.path))
        inventory = changed + inventory.filter { !changedKeys.contains($0.path) }
        var budget = fullScan ? Int.max : 2 * 1024 * 1024
        hasPendingWork = false
        for url in inventory {
            if Task.isCancelled { hasPendingWork = true; break }
            let size = fileSize(for: url)
            let key = url.path
            let entry = filesCache[key] as? JSONObject ?? [:]
            var offset = fullScan ? 0 : UInt64(intValue(entry["offset"]) ?? 0)
            if size < offset || size < (readOffsets[key] ?? offset) {
                offset = 0
                pending.removeValue(forKey: key)
                readOffsets.removeValue(forKey: key)
            }
            let readOffset = readOffsets[key] ?? offset
            if size == readOffset {
                continue
            }
            guard budget > 0 else { hasPendingWork = true; break }

            do {
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                try handle.seek(toOffset: readOffset)
                let bytes = try handle.read(upToCount: min(budget, Int(size - readOffset))) ?? Data()
                budget -= bytes.count
                var tail = pending[key] ?? Data()
                tail.append(bytes)
                let completeCount = tail.lastIndex(of: 10).map { $0 + 1 } ?? 0
                let modification = modificationDate(for: url)
                let tokenUsageMarker = Data(#""last_token_usage""#.utf8)

                for part in tail.prefix(completeCount).split(separator: 10, omittingEmptySubsequences: true) {
                    guard part.range(of: tokenUsageMarker) != nil else { continue }
                    autoreleasepool {
                        let line = String(decoding: part, as: UTF8.self)
                        guard
                            let event = parseJSONLine(line),
                            let payload = event["payload"] as? JSONObject,
                            let info = payload["info"] as? JSONObject,
                            let lastUsage = info["last_token_usage"] as? JSONObject,
                            let tokens = intValue(lastUsage["total_tokens"]),
                            tokens > 0
                        else { return }

                        let day = dayKey(for: parseEventDate(event["timestamp"], fallbackModificationDate: modification))
                        daily[day] = (intValue(daily[day]) ?? 0) + tokens
                        total += tokens
                    }
                }

                offset += UInt64(completeCount)
                let nextRead = readOffset + UInt64(bytes.count)
                let remainder = Data(tail.dropFirst(completeCount))
                // Skip oversized non-statistic records instead of retaining their text.
                if remainder.count + pending.filter({ $0.key != key }).values.reduce(0, { $0 + $1.count }) > 8 * 1024 * 1024 {
                    offset = nextRead
                    pending.removeValue(forKey: key)
                } else if remainder.isEmpty {
                    pending.removeValue(forKey: key)
                } else {
                    pending[key] = remainder
                }
                if pending[key] == nil { readOffsets.removeValue(forKey: key) }
                else { readOffsets[key] = nextRead }
                if nextRead < size { hasPendingWork = true }
                if offset != UInt64(intValue(entry["offset"]) ?? 0) { dirty = true }
                filesCache[key] = [
                    "offset": Int(offset),
                    "size": Int(size),
                    "mtime": modification.timeIntervalSince1970
                ]
            } catch {
                continue
            }
        }

        cache["version"] = version
        cache["files"] = filesCache
        cache["daily"] = daily
        cache["total"] = total
        self.cache = cache
        if fullScan { dirty = true }
        if now.timeIntervalSince(persistedAt) >= 30 || fullScan { flush() }

        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()).map { dayKey(for: $0) } ?? ""
        return TokenStats(
            yesterdayTokens: intValue(daily[yesterday]) ?? 0,
            cumulativeTokens: total,
            yesterdayDate: yesterday
        )
    }

    private func emptyCache() -> JSONObject {
        [
            "version": version,
            "files": JSONObject(),
            "daily": JSONObject(),
            "total": 0
        ]
    }

    private func loadCache() -> JSONObject {
        guard
            let cache = try? readJSONObject(from: cacheFile),
            intValue(cache["version"]) == version
        else {
            return emptyCache()
        }
        var normalized = cache
        if normalized["files"] as? JSONObject == nil {
            normalized["files"] = JSONObject()
        }
        if normalized["daily"] as? JSONObject == nil {
            normalized["daily"] = JSONObject()
        }
        normalized["total"] = intValue(normalized["total"]) ?? 0
        return normalized
    }

    private func candidateFiles(cache: JSONObject, fullScan: Bool) -> [URL] {
        let sessionRoot = codexHome.appendingPathComponent("sessions")
        if fullScan {
            return jsonlFiles(under: sessionRoot).sorted { modificationDate(for: $0) < modificationDate(for: $1) }
        }

        var candidates: [String: URL] = [:]
        for offset in 0..<normalDays {
            guard let date = Calendar.current.date(byAdding: .day, value: -offset, to: Date()) else { continue }
            let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
            let dayDirectory = sessionRoot
                .appendingPathComponent(String(format: "%04d", components.year ?? 1970))
                .appendingPathComponent(String(format: "%02d", components.month ?? 1))
                .appendingPathComponent(String(format: "%02d", components.day ?? 1))
            guard let items = try? FileManager.default.contentsOfDirectory(at: dayDirectory, includingPropertiesForKeys: [.isRegularFileKey]) else {
                continue
            }
            for url in items where url.pathExtension == "jsonl" {
                candidates[url.path] = url
            }
        }

        let filesCache = cache["files"] as? JSONObject ?? [:]
        for (path, value) in filesCache {
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let entry = value as? JSONObject ?? [:]
            let offset = UInt64(intValue(entry["offset"]) ?? 0)
            if fileSize(for: url) > offset {
                candidates[url.path] = url
            }
        }

        return Array(candidates.values).sorted { modificationDate(for: $0) < modificationDate(for: $1) }
    }
}
