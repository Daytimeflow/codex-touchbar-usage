import Foundation

@main
struct QuotaResetHarness {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = UsageStoreConfiguration(codexHome: root, cacheFile: root.appendingPathComponent("usage.json"))
        let store = UsageStore(configuration: config)
        let now = Int(Date().timeIntervalSince1970)
        let raw: JSONObject = ["rate_limit": [
            "primary_window": ["used_percent": 0, "limit_window_seconds": 604800, "reset_at": now + 604800],
            "secondary_window": ["used_percent": 0, "limit_window_seconds": 18000, "reset_at": now + 18000]
        ]]
        try writeJSONObject(["raw": raw, "source": "app-server", "fetched_at": now], to: config.cacheFile)
        let fresh: UsageSnapshot
        do {
            fresh = try await store.resolveUsage(allowRemote: false, cacheMaxAge: 60, writeCache: false)
        } catch {
            print("FAIL: valid reset cache rejected: \(error)")
            exit(1)
        }
        precondition(fresh.primary?.usedPercent == 0)
        let staleCache = try await store.resolveUsage(allowRemote: false, cacheMaxAge: 0, writeCache: false)
        precondition(staleCache.primary?.usedPercent == 0)
        var previous = fresh
        previous.primary?.usedPercent = 94
        previous.primary?.resetsAt = now + 300000
        let reset = previous.stabilizingQuota(from: fresh, now: now)
        precondition(reset.primary?.usedPercent == 0, "new reset cycle must be accepted")
        var oldCycle = fresh
        oldCycle.primary?.resetsAt = previous.primary?.resetsAt
        precondition(previous.stabilizingQuota(from: oldCycle, now: now).primary?.usedPercent == 94,
                     "same-cycle regression must remain blocked")
        var removedWindow = fresh
        removedWindow.secondary = nil
        var retiredWindow = previous
        retiredWindow.secondary?.resetsAt = now - 1
        let updated = retiredWindow.stabilizingQuota(from: removedWindow, now: now)
        precondition(updated.secondary == nil, "expired removed windows must not block official cache writes")
        precondition(fresh.stabilizingQuota(from: removedWindow, now: now).secondary == fresh.secondary,
                     "temporarily missing active windows must remain protected")
        print("PASS: fresh/stale zero cache, reset cycle, same-cycle regression, expired removed window")
    }
}
