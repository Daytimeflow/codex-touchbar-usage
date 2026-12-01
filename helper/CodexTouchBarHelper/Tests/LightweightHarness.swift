import Foundation

@main
struct LightweightHarness {
    static func usage(_ tokens: Int, padding: Int = 0) throws -> Data {
        var data = try JSONSerialization.data(withJSONObject: [
            "timestamp": ISO8601DateFormatter().string(from: Date()),
            "padding": String(repeating: "x", count: padding),
            "payload": ["info": ["last_token_usage": ["total_tokens": tokens]]]
        ])
        data.append(10)
        return data
    }

    static func append(_ data: Data, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    @MainActor
    static func main() async throws {
        let manager = FileManager.default
        let root = URL(fileURLWithPath: "/private/tmp/touchbar-light-test-\(UUID().uuidString)")
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let sessions = root.appendingPathComponent("sessions")
        try manager.createDirectory(at: sessions, withIntermediateDirectories: true)
        let cache = root.appendingPathComponent("stats.json")
        try Data(#"{"version":1,"files":{},"daily":{},"total":0}"#.utf8).write(to: cache)
        let stats = TokenStatsStore(codexHome: root, cacheFile: cache)
        precondition(stats.load().cumulativeTokens == 0)

        var observed: Set<String> = []
        let monitor = LogChangeMonitor(root: sessions) { paths, rescan in
            observed.formUnion(paths)
            stats.logsChanged(paths)
            if rescan { stats.invalidateDiscovery() }
        }
        defer { monitor.stop() }
        let log = sessions.appendingPathComponent("new-session.jsonl")
        let started = Date()
        try usage(11).write(to: log)
        for _ in 0..<80 {
            if observed.contains(log.path) { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        precondition(observed.contains(log.path), "FSEvents did not report a new log")
        let deliveryTime = Date().timeIntervalSince(started)
        precondition(stats.load().cumulativeTokens == 11, "new log waited for inventory rescan")
        stats.flush()
        let persisted = try Data(contentsOf: cache)
        observed.removeAll()
        try append(usage(7), to: log)
        for _ in 0..<80 {
            if observed.contains(log.path) { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        precondition(observed.contains(log.path), "FSEvents did not report an append")
        precondition(stats.load().cumulativeTokens == 18)
        let batchedBytes = try Data(contentsOf: cache)
        precondition(batchedBytes == persisted, "cache wrote before batch interval")
        stats.flush()
        let flushedBytes = try Data(contentsOf: cache)
        precondition(flushedBytes != persisted, "explicit flush did not persist changes")
        let stableBytes = try Data(contentsOf: cache)
        let stableTime = modificationDate(for: cache)
        for _ in 0..<20 { precondition(stats.load().cumulativeTokens == 18) }
        stats.flush()
        let idleBytes = try Data(contentsOf: cache)
        precondition(idleBytes == stableBytes)
        precondition(modificationDate(for: cache) == stableTime, "unchanged stats rewrote cache")

        let large = sessions.appendingPathComponent("large.jsonl")
        try usage(41, padding: 3 * 1024 * 1024).write(to: large)
        stats.logsChanged([large.path])
        precondition(stats.load().cumulativeTokens == 18)
        precondition(stats.hasPendingWork, "large log was not bounded to two MiB")
        precondition(stats.load().cumulativeTokens == 59)
        precondition(!stats.hasPendingWork)
        let partial = try usage(5).dropLast()
        try append(Data(partial), to: log)
        stats.logsChanged([log.path])
        precondition(stats.load().cumulativeTokens == 59, "unfinished record counted")
        precondition(!stats.hasPendingWork, "unfinished EOF should not spin")
        try append(Data([10]), to: log)
        precondition(stats.load().cumulativeTokens == 64, "completed partial record lost")

        let zcode = root.appendingPathComponent("zcode")
        let rollout = zcode.appendingPathComponent("cli/rollout")
        try manager.createDirectory(at: rollout, withIntermediateDirectories: true)
        let zcache = root.appendingPathComponent("zstats.json")
        let zstats = ZCodeTokenStatsStore(zcodeHome: zcode, cacheFile: zcache)
        _ = zstats.refresh()
        let zlog = rollout.appendingPathComponent("model-io-sess_new.jsonl")
        var record = try JSONSerialization.data(withJSONObject: [
            "requestId": "new", "startedAt": "2026-10-09T10:00:00Z", "completedAt": "2026-10-09T10:00:10Z",
            "model": ["providerId": "builtin:bigmodel-coding-plan"],
            "response": ["usage": ["totalTokens": 50, "outputTokens": 20]]
        ])
        record.append(10)
        try record.write(to: zlog)
        zstats.logsChanged([zlog.path])
        precondition(zstats.refresh().cumulativeTokens == 50, "ZCode new log waited for inventory rescan")
        zstats.flush()
        let ztime = modificationDate(for: zcache)
        for _ in 0..<20 { _ = zstats.refresh() }
        zstats.flush()
        precondition(modificationDate(for: zcache) == ztime, "unchanged ZCode stats rewrote cache")
        print(String(format: "Lightweight checks PASS; FSEvents new-log delivery %.3f s; bounded reads, partial EOF, batched/idle writes", deliveryTime))
    }
}
