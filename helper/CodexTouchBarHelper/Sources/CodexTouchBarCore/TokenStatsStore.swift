import Foundation
import SQLite3

public final class TokenStatsStore {
    private let codexHome: URL
    private let cacheFile: URL
    private let version = 2
    private let normalDays = 2
    private var cache: JSONObject?
    private var inventory: [URL] = []
    private var discoveredAt = Date.distantPast
    private var needsArchiveRecovery = true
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

    public func invalidateDiscovery() {
        discoveredAt = .distantPast
        needsArchiveRecovery = true
    }

    public func flush() {
        guard dirty, let cache else { return }
        do {
            let data = try JSONSerialization.data(withJSONObject: cache, options: [.sortedKeys])
            try ZCodeAtomicFile.write(data, to: cacheFile)
            dirty = false
            persistedAt = Date()
        } catch { }
    }

    public func load(fullScan requestedFullScan: Bool = false) -> TokenStats {
        let now = Date()
        let previousCache = self.cache ?? loadCache()
        var cache = previousCache
        let archiveURL = cacheFile.appendingPathExtension("offsets.sqlite")
        let archivedTotal = intValue(cache["archived_total"]) ?? 0
        let currentGeneration = cache["archive_generation"] as? String
        let generation = currentGeneration ?? (archivedTotal > 0 ? cache["archive_id"] as? String : nil)
        let validatedArchive: ArchivedTokenOffsets?
        if !requestedFullScan, let generation {
            let index = ArchivedTokenOffsets(url: archiveURL, generation: generation)
            validatedArchive = index.matchesGeneration(legacy: currentGeneration == nil) ? index : nil
        } else {
            validatedArchive = nil
        }

        // Validate the sidecar on every load, including when the aggregate is already in memory.
        // A rebuild starts with empty totals, inventory and read cursors.
        let needsArchive = generation != nil || archivedTotal > 0
        let fullScan = requestedFullScan || (needsArchive && validatedArchive == nil)
        if fullScan {
            cache = emptyCache()
            pending.removeAll()
            readOffsets.removeAll()
        }
        let archive = validatedArchive ?? ArchivedTokenOffsets(url: archiveURL, generation: UUID().uuidString)
        var filesCache = cache["files"] as? JSONObject ?? [:]
        var daily = cache["daily"] as? JSONObject ?? [:]
        var total = intValue(cache["total"]) ?? 0

        let cutoff = now.addingTimeInterval(-7 * 24 * 3600).timeIntervalSince1970
        var archiveCandidates: [String] = []

        if fullScan || now.timeIntervalSince(discoveredAt) >= 60 {
            inventory = candidateFiles(cache: cache, fullScan: fullScan, archive: validatedArchive)
            discoveredAt = now
            needsArchiveRecovery = false
        }
        if !fullScan {
            let changed = changedPaths.sorted().map { URL(fileURLWithPath: $0) }
            let changedKeys = Set(changed.map(\.path))
            inventory = changed + inventory.filter { !changedKeys.contains($0.path) }
        }
        changedPaths.removeAll()
        var budget = fullScan ? Int.max : 2 * 1024 * 1024
        hasPendingWork = false
        for url in inventory {
            if Task.isCancelled { hasPendingWork = true; break }
            let key = url.path
            let size = fileSize(for: url)
            let modification = modificationDate(for: url)
            let entry = filesCache[key] as? JSONObject
            let archivedOffset: Int?
            do {
                archivedOffset = entry == nil ? try validatedArchive?.offset(for: key) : nil
            } catch {
                // An unreadable index must never cause previously counted data to be replayed.
                hasPendingWork = true
                continue
            }
            let priorOffset = UInt64(max(0, intValue(entry?["offset"]) ?? archivedOffset ?? 0))
            var offset = priorOffset
            if size < offset || size < (readOffsets[key] ?? offset) {
                offset = 0
                pending.removeValue(forKey: key)
                readOffsets.removeValue(forKey: key)
            }
            let readOffset = readOffsets[key] ?? offset
            if size == readOffset {
                if var entry, pending[key] == nil {
                    let previousMtime = doubleValue(entry["mtime"])
                    let mtime = modification.timeIntervalSince1970
                    if modification != .distantPast, offset == size, previousMtime != mtime {
                        entry["mtime"] = mtime
                        entry["size"] = Int(size)
                        filesCache[key] = entry
                        dirty = true
                    } else if let previousMtime, previousMtime < cutoff,
                              modification == .distantPast || offset == size {
                        archiveCandidates.append(key)
                    }
                }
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
                var fileDaily = entry?["daily"] as? [String: Int] ?? [:]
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
                        fileDaily[day, default: 0] += tokens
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
                if offset != priorOffset || entry == nil { dirty = true }
                filesCache[key] = [
                    "offset": Int(offset),
                    "size": Int(size),
                    "mtime": modification.timeIntervalSince1970,
                    "daily": fileDaily
                ]
                if fullScan, nextRead == size, offset == size,
                   modification.timeIntervalSince1970 < cutoff {
                    archiveCandidates.append(key)
                }
            } catch {
                if fullScan {
                    hasPendingWork = true
                    break
                }
            }
        }
        if fullScan && hasPendingWork {
            // Keep the previous aggregate on a cancelled or incomplete rebuild.
            pending.removeAll()
            readOffsets.removeAll()
            invalidateDiscovery()
            return stats(from: previousCache)
        }

        cache["version"] = version
        cache["files"] = filesCache
        cache["daily"] = daily
        cache["total"] = total
        self.cache = cache
        if fullScan { dirty = true }
        // Persist live offsets first. After a crash, a live entry takes precedence over the index.
        if !archiveCandidates.isEmpty { flush() }
        if !dirty, !archiveCandidates.isEmpty {
            let offsets = archiveCandidates.compactMap { path -> (String, Int)? in
                guard let entry = filesCache[path] as? JSONObject, let offset = intValue(entry["offset"]) else { return nil }
                return (path, offset)
            }
            if archive.record(offsets) {
                var archivedDaily = cache["archived_daily"] as? JSONObject ?? [:]
                var archivedTotal = intValue(cache["archived_total"]) ?? 0
                for (path, _) in offsets {
                    let entry = filesCache.removeValue(forKey: path) as? JSONObject
                    for (day, count) in entry?["daily"] as? [String: Int] ?? [:] {
                        archivedDaily[day] = (intValue(archivedDaily[day]) ?? 0) + count
                        daily[day] = (intValue(daily[day]) ?? 0) - count
                        if intValue(daily[day]) == 0 { daily.removeValue(forKey: day) }
                        archivedTotal += count
                        total -= count
                    }
                }
                cache["files"] = filesCache
                cache["daily"] = daily
                cache["total"] = total
                cache["archived_daily"] = archivedDaily
                cache["archived_total"] = archivedTotal
                cache["archive_generation"] = archive.generation
                cache.removeValue(forKey: "archive_id")
                let archivedPaths = Set(offsets.map { $0.0 })
                inventory.removeAll { archivedPaths.contains($0.path) }
                self.cache = cache
                dirty = true
                flush()
            }
        }
        if now.timeIntervalSince(persistedAt) >= 30 || fullScan { flush() }

        return stats(from: cache)
    }

    private func stats(from cache: JSONObject) -> TokenStats {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()).map { dayKey(for: $0) } ?? ""
        return TokenStats(
            yesterdayTokens: (intValue((cache["daily"] as? JSONObject)?[yesterday]) ?? 0)
                + (intValue((cache["archived_daily"] as? JSONObject)?[yesterday]) ?? 0),
            cumulativeTokens: (intValue(cache["total"]) ?? 0) + (intValue(cache["archived_total"]) ?? 0),
            yesterdayDate: yesterday
        )
    }

    private func emptyCache() -> JSONObject {
        [
            "version": version,
            "files": JSONObject(),
            "daily": JSONObject(),
            "total": 0,
            "archived_total": 0,
            "archived_daily": JSONObject()
        ]
    }

    private func loadCache() -> JSONObject {
        guard
            let cache = try? readJSONObject(from: cacheFile),
            [1, version].contains(intValue(cache["version"]) ?? 0)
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
        // v1 totals already have live cursors. Keep the unattributed counts in the
        // live aggregate until a rebuild can recover per-file history from the logs.
        if intValue(cache["version"]) == 1 { dirty = true }
        return normalized
    }

    private func candidateFiles(cache: JSONObject, fullScan: Bool, archive: ArchivedTokenOffsets?) -> [URL] {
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
            let entry = value as? JSONObject ?? [:]
            let offset = UInt64(max(0, intValue(entry["offset"]) ?? 0))
            let age = Date().timeIntervalSince1970 - (doubleValue(entry["mtime"]) ?? 0)
            if age > 7 * 24 * 3600 || fileSize(for: url) > offset {
                candidates[url.path] = url
            }
        }

        if needsArchiveRecovery, let archive {
            for url in archive.grownFiles() { candidates[url.path] = url }
        }
        return Array(candidates.values).sorted { modificationDate(for: $0) < modificationDate(for: $1) }
    }
}
// Disk-backed cursors let FSEvents resume an archived file without replaying its history.
private final class ArchivedTokenOffsets {
    private let url: URL
    let generation: String
    private var connection: OpaquePointer?

    init(url: URL, generation: String) {
        self.url = url
        self.generation = generation
    }

    deinit { sqlite3_close(connection) }

    private func open(create: Bool) -> OpaquePointer? {
        if let connection { return connection }
        if !create, !FileManager.default.fileExists(atPath: url.path) { return nil }
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | (create ? SQLITE_OPEN_CREATE : 0), nil) == SQLITE_OK,
              let db else {
            sqlite3_close(db)
            return nil
        }
        connection = db
        return db
    }

    private enum IndexError: Error { case unavailable }

    func matchesGeneration(legacy: Bool) -> Bool {
        guard let db = open(create: false) else { return false }
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        let sql = legacy ? "SELECT 1 FROM archived WHERE generation = ? LIMIT 1"
            : "SELECT 1 FROM archive_metadata WHERE id = 1 AND generation = ?"
        return sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK
            && sqlite3_bind_text(query, 1, generation, -1, sqliteTransient) == SQLITE_OK
            && sqlite3_step(query) == SQLITE_ROW
    }

    func grownFiles() -> [URL] {
        guard let db = open(create: false) else { return [] }
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        guard sqlite3_prepare_v2(db, "SELECT path, offset FROM archived WHERE generation = ?", -1, &query, nil) == SQLITE_OK,
              sqlite3_bind_text(query, 1, generation, -1, sqliteTransient) == SQLITE_OK else { return [] }
        var files: [URL] = []
        while sqlite3_step(query) == SQLITE_ROW {
            guard let path = sqlite3_column_text(query, 0) else { continue }
            let file = URL(fileURLWithPath: String(cString: path))
            let offset = UInt64(max(0, sqlite3_column_int64(query, 1)))
            if fileSize(for: file) > offset { files.append(file) }
        }
        return files
    }

    func offset(for path: String) throws -> Int? {
        guard FileManager.default.fileExists(atPath: url.path) else { throw IndexError.unavailable }
        guard let db = open(create: false) else { throw IndexError.unavailable }
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        let sql = "SELECT offset FROM archived WHERE path = ? AND generation = ?"
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK,
              sqlite3_bind_text(query, 1, path, -1, sqliteTransient) == SQLITE_OK,
              sqlite3_bind_text(query, 2, generation, -1, sqliteTransient) == SQLITE_OK else {
            throw IndexError.unavailable
        }
        switch sqlite3_step(query) {
        case SQLITE_ROW: return Int(sqlite3_column_int64(query, 0))
        case SQLITE_DONE: return nil
        default: throw IndexError.unavailable
        }
    }

    func record(_ entries: [(String, Int)]) -> Bool {
        guard let db = open(create: true),
              sqlite3_exec(db, "CREATE TABLE IF NOT EXISTS archived (path TEXT PRIMARY KEY, generation TEXT, offset INTEGER)", nil, nil, nil) == SQLITE_OK,
              sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else { return false }
        defer { sqlite3_exec(db, "ROLLBACK", nil, nil, nil) }
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        let sql = "INSERT OR REPLACE INTO archived(path, generation, offset) VALUES (?, ?, ?)"
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { return false }
        for (path, offset) in entries {
            sqlite3_bind_text(query, 1, path, -1, sqliteTransient)
            sqlite3_bind_text(query, 2, generation, -1, sqliteTransient)
            sqlite3_bind_int64(query, 3, Int64(offset))
            guard sqlite3_step(query) == SQLITE_DONE else { return false }
            sqlite3_reset(query)
        }
        let schema = "CREATE TABLE IF NOT EXISTS archive_metadata (id INTEGER PRIMARY KEY, generation TEXT NOT NULL)"
        guard sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK else { return false }
        var marker: OpaquePointer?
        defer { sqlite3_finalize(marker) }
        let markerSQL = "INSERT OR REPLACE INTO archive_metadata(id, generation) VALUES (1, ?)"
        guard sqlite3_prepare_v2(db, markerSQL, -1, &marker, nil) == SQLITE_OK,
              sqlite3_bind_text(marker, 1, generation, -1, sqliteTransient) == SQLITE_OK,
              sqlite3_step(marker) == SQLITE_DONE else { return false }
        return sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK
    }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
