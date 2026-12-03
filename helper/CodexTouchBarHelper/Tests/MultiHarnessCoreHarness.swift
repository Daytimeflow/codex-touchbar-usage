#if COORDINATOR_TESTING
@testable import CodexTouchBarCore
#endif
import Foundation
import SQLite3

private final class FixtureUsageProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var requests: [String] = []
    private static var shouldFailGo = false

    static func drainRequests(failGo: Bool = false) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        let previous = requests
        requests.removeAll()
        shouldFailGo = failGo
        return previous
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let host = url.host!
        let isGo = host == "opencode.ai"
        let isGOAT = host == "api.commandcode.ai"
        precondition(isGo || isGOAT || host == "open.bigmodel.cn")
        let key = isGo ? "fixture-go" : (isGOAT ? "fixture-goat" : "fixture-glm")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + key)
        Self.lock.lock()
        Self.requests.append(host)
        let status = isGo && Self.shouldFailGo ? 401 : 200
        Self.lock.unlock()
        let body: String
        if isGo {
            precondition(url.path == "/zen/go/v1/usage")
            body = #"{"usage":{"rolling":{"percent":20},"weekly":{"percent":30},"monthly":{"percent":40}}}"#
        } else if isGOAT {
            body = url.path.hasSuffix("/credits")
                ? #"{"credits":{"monthlyCredits":35},"windowLimits":{"fiveHour":{"used":7,"cap":14}}}"#
                : #"{"success":true,"data":{"status":"active","planId":"individual-goat","currentPeriodEnd":"2099-01-01T00:00:00Z"}}"#
        } else {
            body = #"{"code":"200","success":1,"data":{"limits":[{"type":"TOKENS_LIMIT","unit":3,"number":5,"percentage":"42"},{"type":"TOKENS_LIMIT","unit":6,"percentage":true}]}}"#
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@main
struct MultiHarnessCoreHarness {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        ZCodeHTTP.testingProtocolClasses = [FixtureUsageProtocol.self]
        try testConfig(root)
        try testCodexArchive(root)
        try await testZCode(root)
        try await testDSH(root)
        try await testOpenCode(root)
        try await testClaude(root)
        try await testAntigravity(root)
        testLegacyPanels()
        testSubscriptionRouter()
        testSharedSubscriptionPanels()
        try testCodexActiveSignal(root)
        try await testDSHActiveSignals(root)
        try await testClaudeSettings(root)
        try await testNativeAntigravity(root)
        try await testClaudeOfficialQuota(root)
        try await testZCodeDatabase(root)
        try testMenuBarQuota(root)
        #if COORDINATOR_TESTING
        testZCodeRouteObservation()
        #endif
        print("AgentBar 0.6.0 fixtures: native quota parsing, retention, local quota sources, DB fallback, effort and Menu Bar preferences PASS")
        print("Multi-harness Core: config, archival, ZCode selection, DSH, OpenCode, Claude, Antigravity, legacy panels and subscription routing PASS")
    }

    static func write(_ json: JSONObject, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]).write(to: url)
    }

    static func append(_ data: Data, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    static func line(_ json: JSONObject) throws -> Data {
        var line = try JSONSerialization.data(withJSONObject: json)
        line.append(10)
        return line
    }

    static func testConfig(_ root: URL) throws {
        let file = root.appendingPathComponent("config.json")
        let env = ["CODEX_TOUCHBAR_TARGET_APPS": " Alternate Codex,custom.codex, ,ZCode "]
        let defaults = HarnessConfig.load(from: file, environment: env)
        precondition(defaults.enabledHarnesses == HarnessID.allCases && defaults.refreshIntervalSeconds == 30)
        precondition(defaults.resolveHarness(bundleIdentifier: nil, candidates: ["Alternate Codex"]) == .codex)
        precondition(defaults.resolveHarness(bundleIdentifier: "custom.codex", candidates: []) == .codex)
        precondition(defaults.resolveHarness(bundleIdentifier: nil, candidates: ["ZCode"]) == .zcode)
        precondition(defaults.resolveHarness(bundleIdentifier: "dev.webcodex.desktop", candidates: ["Claude"]) == .codex)
        precondition(defaults.resolveHarness(bundleIdentifier: "com.deepseek.dsh", candidates: []) == .dsh)
        precondition(defaults.resolveHarness(bundleIdentifier: "ai.opencode.desktop", candidates: []) == .opencode)
        precondition(defaults.resolveHarness(bundleIdentifier: "com.anthropic.claudefordesktop", candidates: []) == .claude)
        precondition(defaults.resolveHarness(bundleIdentifier: "com.google.antigravity", candidates: ["Codex"]) == .antigravity)
        precondition(defaults.resolveHarness(bundleIdentifier: nil, candidates: ["Antigravity"]) == .antigravity)
        try write(["enabledHarnesses": ["codex", "dsh"], "refreshIntervalSeconds": 1000,
                   "customAppMatchers": ["dsh": ["Custom DSH"], "codex": ["Custom Codex"]]], to: file)
        let config = HarnessConfig.load(from: file, environment: env)
        precondition(config.refreshIntervalSeconds == 300)
        precondition(config.customAppMatchers[.codex] == ["Custom Codex", "Alternate Codex", "custom.codex", "ZCode"])
        precondition(config.resolveHarness(bundleIdentifier: nil, candidates: ["Custom DSH"]) == .dsh)
        precondition(config.resolveHarness(bundleIdentifier: "ai.opencode.desktop", candidates: ["OpenCode"]) == nil)
        try Data("broken".utf8).write(to: file)
        precondition(HarnessConfig.load(from: file, environment: env).enabledHarnesses == HarnessID.allCases)
        precondition(HarnessConfig(refreshIntervalSeconds: 1).refreshIntervalSeconds == 10)
    }

    static func testCodexArchive(_ root: URL) throws {
        let home = root.appendingPathComponent("codex")
        let old = home.appendingPathComponent("sessions/2020/01/01/old.jsonl")
        let cache = home.appendingPathComponent("stats.json")
        try FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        let now = Date()
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
        let oldest = Date(timeIntervalSince1970: 1_600_000_000)
        let formatter = ISO8601DateFormatter()
        func record(_ tokens: Int, _ date: Date) throws -> Data {
            try line(["timestamp": formatter.string(from: date),
                      "payload": ["info": ["last_token_usage": ["total_tokens": tokens]]]])
        }
        let bytes = try record(19, yesterday)
        try bytes.write(to: old)
        try FileManager.default.setAttributes([.modificationDate: oldest], ofItemAtPath: old.path)
        try write(["version": 1, "files": [old.path: [
            "offset": bytes.count, "size": bytes.count, "mtime": modificationDate(for: old).timeIntervalSince1970
        ]], "daily": [dayKey(for: yesterday): 19], "total": 50], to: cache)
        let originalSize = fileSize(for: cache)
        let store = TokenStatsStore(codexHome: home, cacheFile: cache)
        let migrated = store.load()
        precondition(migrated.cumulativeTokens == 50 && migrated.yesterdayTokens == 19)
        let pruned = try readJSONObject(from: cache)
        precondition(intValue(pruned["version"]) == 2 && intValue(pruned["total"]) == 50)
        precondition(pruned["archive_generation"] is String)
        precondition((pruned["files"] as? JSONObject)?.isEmpty == true && fileSize(for: cache) < originalSize)
        let reopened = TokenStatsStore(codexHome: home, cacheFile: cache)
        reopened.logsChanged([old.path])
        precondition(reopened.load().cumulativeTokens == 50, "archived event replayed the original log")
        try append(record(8, now), to: old)
        reopened.logsChanged([old.path])
        precondition(reopened.load().cumulativeTokens == 58, "archived log append was lost or replayed")

        try FileManager.default.setAttributes([.modificationDate: oldest], ofItemAtPath: old.path)
        let rebuilt = reopened.load(fullScan: true)
        precondition(rebuilt.cumulativeTokens == 27 && rebuilt.yesterdayTokens == 19)
        let rebuiltCache = try readJSONObject(from: cache)
        precondition(intValue(rebuiltCache["archived_total"]) == 27)
        precondition((rebuiltCache["files"] as? JSONObject)?.isEmpty == true)
        precondition(rebuiltCache["archive_generation"] is String)
        try append(record(4, now), to: old)
        precondition(reopened.load().cumulativeTokens == 27, "steady-state tick unexpectedly scanned the archive")
        reopened.invalidateDiscovery()
        precondition(reopened.load().cumulativeTokens == 31, "offline append was missed or replayed")
        precondition(reopened.load().cumulativeTokens == 31)
        try FileManager.default.setAttributes([.modificationDate: oldest], ofItemAtPath: old.path)
        precondition(reopened.load(fullScan: true).cumulativeTokens == 31)
        try append(record(2, now), to: old)
        let coldStart = TokenStatsStore(codexHome: home, cacheFile: cache)
        precondition(coldStart.load().cumulativeTokens == 33, "startup missed an archived append")

        let sidecar = cache.appendingPathExtension("offsets.sqlite")
        try FileManager.default.setAttributes([.modificationDate: oldest], ofItemAtPath: old.path)
        precondition(coldStart.load(fullScan: true).cumulativeTokens == 33)
        try append(record(3, now), to: old)
        try FileManager.default.setAttributes([.modificationDate: oldest], ofItemAtPath: old.path)
        try FileManager.default.removeItem(at: sidecar)
        coldStart.logsChanged([old.path])
        let recoveredInMemory = coldStart.load()
        precondition(recoveredInMemory.cumulativeTokens == 36 && recoveredInMemory.yesterdayTokens == 19,
                     "missing sidecar replayed the archived total: \(recoveredInMemory)")
        precondition(FileManager.default.fileExists(atPath: sidecar.path))

        try FileManager.default.removeItem(at: sidecar)
        let restarted = TokenStatsStore(codexHome: home, cacheFile: cache)
        let recoveredFromDisk = restarted.load()
        precondition(recoveredFromDisk.cumulativeTokens == 36 && recoveredFromDisk.yesterdayTokens == 19,
                     "startup failed to rebuild after sidecar deletion: \(recoveredFromDisk)")
        precondition(FileManager.default.fileExists(atPath: sidecar.path))
        let freshCache = try readJSONObject(from: cache)
        var mismatched = freshCache
        mismatched["archive_generation"] = "unrelated-generation"
        try write(mismatched, to: cache)
        let mismatchedStore = TokenStatsStore(codexHome: home, cacheFile: cache)
        mismatchedStore.logsChanged([old.path])
        precondition(mismatchedStore.load().cumulativeTokens == 36, "wrong generation replayed the archived total")
        let repaired = try readJSONObject(from: cache)
        precondition(repaired["archive_generation"] as? String != "unrelated-generation")
    }

    static func testZCode(_ root: URL) async throws {
        let home = root.appendingPathComponent("zcode")
        let auth = root.appendingPathComponent("no-auth.json")
        let config = home.appendingPathComponent("v2/provider_config.json")
        let reader = ZCodeCredentialReader(zcodeHome: home, fallbackAuthURL: auth)
        func writeRules(_ rules: [JSONObject]) throws {
            try write(["config": ["providerConfigRules": ["providerRules": rules]]], to: config)
        }
        func glmRule(_ id: String, url: String? = nil) -> JSONObject {
            var config: JSONObject = ["access": ["apiKey": "fixture-glm"]]
            if let url { config["api"] = ["baseURL": url] }
            return ["providerId": id, "name": "my-glm", "config": config]
        }
        try writeRules([glmRule("my-glm", url: "https://proxy.example.com")])
        precondition(reader.discover().glmKey == nil)
        for invalid in ["https://proxy.example.com", "http://open.bigmodel.cn",
                        "https://open.bigmodel.cn.evil.example", "https://user:pass@open.bigmodel.cn",
                        "https://open.bigmodel.cn:444"] {
            try writeRules([glmRule("builtin:bigmodel-coding-plan", url: invalid)])
            precondition(reader.discover().glmKey == nil)
        }
        try writeRules([glmRule("builtin:bigmodel-coding-plan")])
        precondition(reader.discover().glmKey == "fixture-glm")

        let rules: [JSONObject] = [
            glmRule("third-party", url: "HTTPS://OPEN.BIGMODEL.CN:443/api"),
            ["providerId": "opencode-go", "config": ["access": ["apiKey": "fixture-go"]]],
            ["providerId": "goat-id", "config": [
                "access": ["apiKey": "fixture-goat"],
                "api": ["baseUrl": "https://api.commandcode.ai/provider/v1"]
            ]]
        ]
        try writeRules(rules + [[
            "providerId": "custom-go-id", "name": "Preferred Gateway", "config": [
                "api": ["baseURL": "https://opencode.ai/zen/go/v1"]
            ]
        ], [
            "providerId": "custom-api", "name": "Custom Router", "config": [
                "api": ["baseURL": "https://openrouter.ai/api/v1"]
            ]
        ]])
        let goAlias = ZCodeModelSelection(providerName: "Preferred Gateway", modelID: "gpt-fixture")
            .activeModelSignal(zcodeHome: home)
        precondition(goAlias.baseURLHost == "opencode.ai" && SubscriptionRouter.resolve(goAlias).pool == .opencodeGo)
        let apiAlias = ZCodeModelSelection(providerName: "Custom Router", modelID: "gpt-fixture")
            .activeModelSignal(zcodeHome: home)
        precondition(apiAlias.baseURLHost == "openrouter.ai" && SubscriptionRouter.resolve(apiAlias).pool == .payAsYouGo)
        try writeRules(rules)
        let credentials = reader.discover()
        precondition(credentials.glmKey == "fixture-glm")
        let store = ZCodeUsageStore(zcodeHome: home, cacheDirectory: home, fallbackAuthURL: auth)
        _ = await store.selectProvider(.go)
        let go = await store.refreshRemote(force: true)
        precondition(FixtureUsageProtocol.drainRequests() == ["opencode.ai"])
        precondition(go.goRolling?.usedPercent == 20 && go.glmPrimary == nil)
        _ = await store.selectProvider(.glm)
        let glm = await store.refreshRemote(force: true)
        precondition(FixtureUsageProtocol.drainRequests() == ["open.bigmodel.cn"])
        precondition(glm.glmPrimary?.usedPercent == 42 && glm.glmWeekly?.usedPercent == nil)
        _ = await store.selectProvider(.commandCode)
        let goat = await store.refreshRemote(force: true)
        precondition(FixtureUsageProtocol.drainRequests() == ["api.commandcode.ai", "api.commandcode.ai"])
        precondition(goat.commandCodeMonthly?.usedPercent == 50)
        _ = await store.refreshRemote(force: true, includeAllProviders: true)
        let expected = ["api.commandcode.ai", "api.commandcode.ai", "open.bigmodel.cn", "opencode.ai"]
        precondition(FixtureUsageProtocol.drainRequests().sorted() == expected)
        _ = await store.selectProvider(.unknown)
        _ = await store.refreshRemote(force: true)
        precondition(FixtureUsageProtocol.drainRequests().sorted() == expected)
        for valid in ["true", "1", #""true""#, #""1""#, #"" TrUe ""#] {
            let payload = #"{"code":200,"success":\#(valid),"data":{"limits":[]}}"#
            _ = try ZCodeGLMQuotaParser.parse(Data(payload.utf8))
        }
        for value in ["false", "0", #""false""#, #""0""#, #""yes""#, "null"] {
            let payload = #"{"code":200,"success":\#(value),"data":{"limits":[]}}"#
            precondition((try? ZCodeGLMQuotaParser.parse(Data(payload.utf8))) == nil)
        }
        for invalid in [#"{"code":200,"success":2,"data":{"limits":[]}}"#,
                        #"{"code":200.5,"success":true,"data":{"limits":[]}}"#] {
            precondition((try? ZCodeGLMQuotaParser.parse(Data(invalid.utf8))) == nil)
        }
    }

    static func testDSH(_ root: URL) async throws {
        let home = root.appendingPathComponent("dsh")
        let file = home.appendingPathComponent("storages/cost-meter/ledger.json")
        let now = Date()
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
        let reset = "2099-01-01T00:00:00Z"
        let rolling: [JSONObject] = [["t": 2_000, "p": 25, "r": reset],
                                     ["t": 1_000, "p": 10, "r": reset],
                                     ["t": 3_000, "p": 120, "r": reset]]
        var ledger: JSONObject = [
            "planSamples": ["go": ["fiveHour": rolling, "weekly": [["t": 1_000, "p": 10, "r": reset]],
                                   "monthly": ["t": 1_000, "p": 5, "r": reset]],
                            "commandcode": ["weekly": [["t": 500, "p": 80, "r": reset]]]],
            "config": ["currency": "CNY", "symbol": "¥"], "balanceRef": ["total": 12.5, "currency": "CNY"],
            "days": [
                dayKey(for: now): ["input": 100, "output": 10, "cacheRead": 4, "cacheWrite": 3, "reasoning": 2,
                                   "calls": 3, "cost": 0.5, "costCny": 3.5,
                                   "byProviderModel": ["go/model-a": ["calls": 1], "go/model-b": ["calls": 2]]],
                dayKey(for: yesterday): ["input": 10, "calls": 1, "costCny": 1.0]
            ]
        ]
        try write(ledger, to: file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)],
                                              ofItemAtPath: file.path)
        let store = DSHUsageStore(dshHome: home)
        let snapshot = await store.refreshLocal()
        precondition(snapshot.todayTokens == 119 && snapshot.cumulativeTokens == 129)
        precondition(snapshot.todayCost == 3.5 && snapshot.totalCost == 4.5)
        precondition(snapshot.mostActiveModel == "go/model-b" && snapshot.balance == 12.5)
        precondition(snapshot.rolling?.usedPercent == 25 && snapshot.weekly?.usedPercent == 10)
        precondition(snapshot.goSampledAt == 2_000 && snapshot.goRollingSampledAt == 2_000)
        precondition(snapshot.goWeeklySampledAt == 1_000 && snapshot.goMonthlySampledAt == 1_000)
        precondition(snapshot.commandCodeSampledAt == 500 && snapshot.commandCodeWeeklySampledAt == 500)
        precondition(snapshot.commandCodeRollingSampledAt == nil && snapshot.commandCodeMonthlySampledAt == nil)
        let legacy = try JSONDecoder().decode(DSHUsageSnapshot.self, from: Data(
            #"{"goSampledAt":2000,"commandCodeSampledAt":500,"currency":"USD","currencySymbol":"$"}"#.utf8))
        precondition(legacy.goSampledAt == 2_000 && legacy.commandCodeSampledAt == 500)
        precondition(legacy.goRollingSampledAt == nil && legacy.commandCodeWeeklySampledAt == nil)
        let panel = snapshot.toPanelModel()
        precondition(panel.title == "DSH" && panel.accent == .dshCobalt && panel.summaryRow2 == "费 ¥3.50")
        precondition(panel.row1 == .quotaBar(label: "5小时", usedPercent: 25, resetsAt: 4_070_908_800))
        precondition(panel.details.count == 5 && panel.details[3].subtitle == "余 ¥12.50")
        let stamp = modificationDate(for: file)
        let size = fileSize(for: file)
        // A same-length replacement with the original timestamp must be skipped until invalidated.
        try Data(repeating: 32, count: Int(size)).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: file.path)
        precondition(modificationDate(for: file) == stamp, "fixture timestamp changed")
        let skipped = await store.refreshLocal()
        precondition(skipped == snapshot)
        await store.invalidateDiscovery()
        let failed = await store.refreshLocal()
        precondition(failed.toPanelModel().health == .stale)
        ledger["planSamples"] = [
            "go": ["monthly": ["t": 3_500, "p": 20, "r": reset]],
            "commandcode": ["fiveHour": [["t": 3_000, "p": 80, "r": reset]],
                            "monthly": [["t": 4_000, "p": 65, "r": reset]]]
        ]
        try write(ledger, to: file)
        let newer = await store.refreshLocal()
        precondition(newer.plan == "commandcode" && newer.rolling?.usedPercent == 80)
        precondition(newer.monthly?.usedPercent == 65)
        precondition(newer.toPanelModel().row2 == .quotaBar(label: "1月", usedPercent: 65, resetsAt: 4_070_908_800))
        ledger.removeValue(forKey: "planSamples")
        try write(ledger, to: file)
        let metric = await store.refreshLocal().toPanelModel()
        precondition(metric.row2 == .metricBar(label: "今日费", fillRatio: nil, primaryText: "¥3.50", secondaryText: "余 ¥12.50"))
        ledger["config"] = ["currency": "USD", "symbol": "$"]
        var days = ledger["days"] as! [String: JSONObject]
        days[dayKey(for: now)]?.removeValue(forKey: "cost")
        ledger["days"] = days
        try write(ledger, to: file)
        let fallback = await store.refreshLocal()
        precondition(fallback.todayCost == 3.5 && fallback.totalCost == 4.5 && fallback.currency == "CNY")
        precondition(fallback.toPanelModel().summaryRow2 == "费 ¥3.50")
        days[dayKey(for: now)]?["cost"] = 0.5
        ledger["days"] = days
        try write(ledger, to: file)
        let mixed = await store.refreshLocal()
        precondition(mixed.todayCost == 0.5 && mixed.totalCost == nil)
        precondition(mixed.toPanelModel().summaryRow2 == "费 $0.50")
    }

    static func testOpenCode(_ root: URL) async throws {
        let dir = root.appendingPathComponent("opencode")
        let auth = dir.appendingPathComponent("auth.json")
        try write(["opencode-go": ["key": "fixture-go"]], to: auth)
        let databaseURL = dir.appendingPathComponent("opencode.db")
        var db: OpaquePointer?
        precondition(sqlite3_open(databaseURL.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        func sql(_ statement: String) {
            precondition(sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK, "fixture SQL failed")
        }
        sql("PRAGMA journal_mode=WAL")
        sql("CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT, time_created INTEGER, time_updated INTEGER, data TEXT)")
        sql("CREATE TABLE part (id TEXT PRIMARY KEY, data TEXT)")
        sql(#"INSERT INTO part VALUES ('p1','{"role":"assistant","tokens":{"input":99999}}')"#)
        let now = Int64(Date().timeIntervalSince1970 * 1_000)
        let past = now - 3 * 86_400_000
        func insert(_ id: String, session: String, created: Int64, updated: Int64, data: String) {
            sql("INSERT INTO message VALUES ('\(id)','\(session)',\(created),\(updated),'\(data)')")
        }
        insert("old", session: "s0", created: past, updated: past,
               data: #"{"role":"assistant","tokens":{"input":12}}"#)
        insert("z", session: "s1", created: now, updated: now,
               data: #"{"role":"assistant","tokens":{"input":10,"output":7,"reasoning":2,"cache":{"read":3,"write":4}},"modelID":"open/model-a","providerID":"opencode-go","cost":0.5}"#)
        insert("user", session: "s1", created: now, updated: now,
               data: #"{"role":"user","tokens":{"input":9999}}"#)
        let zcodeHome = root.appendingPathComponent("zcode")
        let stateURL = dir.appendingPathComponent("model.json")
        try write(["recent": [["providerID": "deepseek", "modelID": "deepseek-v4"]]], to: stateURL)
        try setModified(stateURL, seconds: Int(now / 1_000) - 1)
        let store = OpenCodeUsageStore(databaseURL: databaseURL, authURL: auth, cacheDirectory: dir,
                                      zcodeHome: zcodeHome, stateURL: stateURL)
        let before = await store.refreshLocal()
        precondition(before.todayTokens == 26 && before.cumulativeTokens == 38 && before.sessionCount == 1)
        precondition(before.latestProvider == "opencode-go" && before.todayCost == 0.5)
        let steady = await store.refreshLocal()
        precondition(steady == before)
        precondition(before.activeSignal?.source == "opencode-state")
        precondition(before.activeSignal?.observedAt == Int(now / 1_000) - 1)
        precondition(before.activeSignal?.providerID == "deepseek")
        try setModified(stateURL, seconds: Int(now / 1_000) + 5)
        let picked = await store.refreshLocal()
        precondition(picked.activeSignal?.source == "opencode-state")
        precondition(SubscriptionRouter.resolve(picked.activeSignal).pool == .payAsYouGo)
        try write(["providerID": "openai", "modelID": "gpt-fixture"], to: stateURL)
        try setModified(stateURL, seconds: Int(now / 1_000) + 6)
        let direct = await store.refreshLocal()
        precondition(direct.activeSignal?.modelID == "gpt-fixture")
        try FileManager.default.removeItem(at: stateURL)
        sql(#"UPDATE message SET data = '{"role":"assistant","tokens":{"input":40},"modelID":"model-b","cost":1}' WHERE id='z'"#)
        insert("a", session: "s2", created: now, updated: now,
               data: #"{"role":"assistant","tokens":{"input":2}}"#)
        let updated = await store.refreshLocal()
        precondition(updated.todayTokens == 42 && updated.cumulativeTokens == 54 && updated.sessionCount == 2)
        precondition(updated.latestModel == "model-b" && updated.cumulativeCost == 1)
        precondition(updated.activeSignal?.source == "opencode-db" && updated.activeSignal?.modelID == "model-b")
        insert("import", session: "s0", created: past, updated: past,
               data: #"{"role":"assistant","tokens":{"input":9}}"#)
        let imported = await store.refreshLocal()
        precondition(imported.todayTokens == 42 && imported.cumulativeTokens == 63)
        sql("BEGIN")
        sql(#"UPDATE message SET time_updated = time_created - 1, data = '{"role":"assistant","tokens":{"input":19}}' WHERE id='old'"#)
        sql(#"UPDATE message SET time_updated = time_created + 1, data = '{"role":"assistant","tokens":{"input":41},"modelID":"model-b","cost":1}' WHERE id='z'"#)
        sql("COMMIT")
        let corrected = await store.refreshLocal()
        precondition(corrected.todayTokens == 43 && corrected.cumulativeTokens == 71,
                     "historical update was skipped in a transaction that also advanced the newest timestamp")
        sql("DELETE FROM message WHERE id='import'")
        let removed = await store.refreshLocal()
        precondition(removed.cumulativeTokens == 62, "deleted row remained in the cache")
        await store.flushLocalStats()
        let restarted = OpenCodeUsageStore(databaseURL: databaseURL, authURL: auth, cacheDirectory: dir,
                                          zcodeHome: zcodeHome, stateURL: stateURL)
        let replayed = await restarted.refreshLocal()
        precondition(replayed.cumulativeTokens == 62)
        let cacheURL = dir.appendingPathComponent("opencode-stats-cache.json")
        let invalidIDs = ["private white space", "private@example.test", "https://private.test",
                          "model?token=private", String(repeating: "x", count: 121)]
        let validID = String(repeating: "x", count: 120)
        for (i, invalid) in invalidIDs.enumerated() {
            try write(["providerID": invalid, "modelID": invalid], to: stateURL)
            let encoded = try JSONSerialization.data(withJSONObject: [
                "role": "assistant", "modelID": invalid, "providerID": invalid
            ])
            insert("invalid-\(i)", session: "s1", created: now + Int64(i + 1), updated: now + Int64(i + 10),
                   data: String(decoding: encoded, as: UTF8.self))
            let scrubbed = await restarted.refreshLocal()
            precondition(scrubbed.latestModel == "model-b" && scrubbed.latestProvider == nil)
            precondition(scrubbed.activeSignal?.modelID == "model-b" && scrubbed.activeSignal?.providerID == nil)
        }
        await restarted.flushLocalStats()
        let cachedIDs = try readJSONObject(from: cacheURL)["messages"] as? [String: JSONObject]
        for i in invalidIDs.indices {
            let message = cachedIDs?["invalid-\(i)"]
            precondition(message != nil && message?["model"] == nil && message?["provider"] == nil)
        }
        try write(["providerID": "go", "modelID": validID], to: stateURL)
        let boundary = await restarted.refreshLocal()
        precondition(boundary.activeSignal?.modelID == validID)

        // Old caches can contain raw identifiers. Scrub them even when SQLite is unavailable.
        let legacyCache = dir.appendingPathComponent("legacy-cache")
        let legacyFile = legacyCache.appendingPathComponent("opencode-stats-cache.json")
        try write(["messages": ["legacy": ["created": now, "updated": now, "session": "s1",
                                           "tokens": 1, "cost": 0, "model": invalidIDs[0], "provider": invalidIDs[1]]]],
                  to: legacyFile)
        let legacy = OpenCodeUsageStore(databaseURL: dir.appendingPathComponent("missing.db"), authURL: auth,
                                       cacheDirectory: legacyCache, zcodeHome: zcodeHome, stateURL: stateURL)
        _ = await legacy.refreshLocal()
        let legacyMessages = try readJSONObject(from: legacyFile)["messages"] as? [String: JSONObject]
        precondition(legacyMessages?["legacy"]?["tokens"] as? Int == 1)
        precondition(legacyMessages?["legacy"]?["model"] == nil && legacyMessages?["legacy"]?["provider"] == nil)
        let quota = await restarted.refreshRemote(force: true)
        let panel = quota.toPanelModel()
        precondition(panel.title == "OpenC" && panel.summaryRow2 == "周余 70%" && panel.details.count == 5)
        precondition(FixtureUsageProtocol.drainRequests(failGo: true) == ["opencode.ai"])
        _ = await restarted.refreshRemote(force: true)
        let backedOff = await restarted.refreshRemote()
        precondition(backedOff.toPanelModel().health == .stale && backedOff.goRolling?.usedPercent == 20)
        precondition(FixtureUsageProtocol.drainRequests() == ["opencode.ai"])
        let dsh = DSHUsageSnapshot(goRolling: ZCodeQuota(usedPercent: 61), goWeekly: ZCodeQuota(usedPercent: 30),
                                   goSampledAt: Int(now / 1_000))
        let routed = SubscriptionPanelComposer.compose(
            harness: .opencode, signal: ActiveModelSignal(harness: .opencode, providerID: "go", source: "fixture"),
            pools: SubscriptionPoolSnapshots(dsh: dsh, opencode: backedOff))
        precondition(routed.model.subtitleTag == "Go" && routed.model.row1 == .quota("5小时", dsh.goRolling))
        precondition(routed.model.summaryRow2 == "周余 70%" && routed.model.health == .live)
        try FileManager.default.removeItem(at: auth)
        let fallback = await restarted.refreshRemote(force: true)
        precondition(fallback.remoteError == nil && FixtureUsageProtocol.drainRequests() == ["opencode.ai"])
    }

    static func testClaude(_ root: URL) async throws {
        let projects = root.appendingPathComponent("claude/projects")
        let file = projects.appendingPathComponent("project-a/log.jsonl")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let now = Date()
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
        let formatter = ISO8601DateFormatter()
        func assistant(_ id: String?, uuid: String = "event", at time: Date,
                       input: Int, output: Int, cacheRead: Int, cacheCreation: Int = 0) throws -> Data {
            var message: JSONObject = ["model": "claude-opus-4-5-20251101", "usage": [
                "input_tokens": input, "output_tokens": output,
                "cache_read_input_tokens": cacheRead, "cache_creation_input_tokens": cacheCreation
            ]]
            message["id"] = id
            return try line(["type": "assistant", "uuid": uuid, "timestamp": formatter.string(from: time), "message": message])
        }
        var initial = try assistant("today", at: now, input: 10, output: 2, cacheRead: 30, cacheCreation: 10)
        initial.append(try assistant("today", uuid: "another-event", at: now, input: 8, output: 7, cacheRead: 30))
        initial.append(try assistant(nil, uuid: "yesterday", at: yesterday, input: 3, output: 4, cacheRead: 0))
        initial.append(try line(["type": "user", "message": ["usage": ["input_tokens": 99_999]]]))
        try initial.write(to: file)
        let store = ClaudeUsageStore(projectsRoot: projects, cacheDirectory: root,
            usageCacheURL: root.appendingPathComponent("fixture-claude.json"),
            desktopCacheURL: root.appendingPathComponent("fixture-Cache_Data"))
        let first = await store.refreshLocal()
        precondition(first.todayTokens == 57 && first.yesterdayTokens == 7 && first.cumulativeTokens == 64)
        precondition(first.todayMessages == 1 && first.cacheHitRatio == 0.6)
        let panel = first.toPanelModel()
        precondition(panel.accent == .claudeTerracotta && panel.details.count == 5)
        precondition(panel.row2 == .metricBar(label: "模型", fillRatio: 0.6, primaryText: "opus-4.5", secondaryText: "缓存 60%"))
        let newLine = try assistant("today", at: now, input: 10, output: 20, cacheRead: 30)
        try append(Data(newLine.dropLast()), to: file)
        await store.logsChanged([file.path])
        let partial = await store.refreshLocal()
        precondition(partial.cumulativeTokens == 64)
        try append(Data([10]), to: file)
        await store.logsChanged([file.path])
        let streamed = await store.refreshLocal()
        precondition(streamed.todayTokens == 70 && streamed.todayMessages == 1)
        await store.flushLocalStats()

        let restarted = ClaudeUsageStore(projectsRoot: projects, cacheDirectory: root,
            usageCacheURL: root.appendingPathComponent("fixture-claude.json"),
            desktopCacheURL: root.appendingPathComponent("fixture-Cache_Data"))
        let reloaded = await restarted.refreshLocal()
        precondition(reloaded.cumulativeTokens == 77)
        let oversized = try line(["type": "user", "padding": String(repeating: "x", count: 3 * 1024 * 1024)])
        try append(oversized + assistant("second", at: now, input: 4, output: 1, cacheRead: 0), to: file)
        await restarted.logsChanged([file.path])
        let bounded = await restarted.refreshLocal()
        let pending = await restarted.hasPendingWork
        precondition(pending && !bounded.statsReady && bounded.cumulativeTokens == 77
                     && bounded.fetchedAt == reloaded.fetchedAt)
        let loading = bounded.toPanelModel()
        precondition(loading.health == .loading && loading.summaryRow1 == "今日 …" && loading.summaryRow2 == "累计 …")
        precondition(loading.details[1].value == "…")
        let encoded = try JSONEncoder().encode(bounded)
        let decoded = try JSONDecoder().decode(ClaudeUsageSnapshot.self, from: encoded)
        precondition(!decoded.statsReady)
        let legacy = try JSONDecoder().decode(ClaudeUsageSnapshot.self, from: Data(#"{"cumulativeTokens":77}"#.utf8))
        precondition(legacy.statsReady && legacy.cumulativeTokens == 77)
        let finished = await restarted.refreshLocal()
        let done = await restarted.hasPendingWork
        precondition(!done && finished.statsReady && finished.toPanelModel().health == .live)
        precondition(finished.cumulativeTokens == 82 && finished.todayMessages == 2)

        let fresh = ClaudeUsageStore(projectsRoot: projects, cacheDirectory: root.appendingPathComponent("fresh"),
            usageCacheURL: root.appendingPathComponent("fixture-claude.json"),
            desktopCacheURL: root.appendingPathComponent("fixture-Cache_Data"))
        let freshPartial = await fresh.refreshLocal()
        precondition(!freshPartial.statsReady && freshPartial.fetchedAt == nil)
        let freshComplete = await fresh.refreshLocal()
        precondition(freshComplete.statsReady && freshComplete.fetchedAt != nil && freshComplete.cumulativeTokens == 82)
    }

    #if COORDINATOR_TESTING
    static func testZCodeRouteObservation() {
        var observation = ZCodeRouteObservation()
        let snapshot = ZCodeUsageSnapshot(provider: .go, statsReady: true, fetchedAt: 100)
        observation.receive(.zcode(.go))
        observation.receive(nil)
        precondition(observation.isInGracePeriod && observation.route == .zcode(.go))
        observation.receive(.zcode(.go))
        observation.expireGracePeriod()
        precondition(!observation.isInGracePeriod && observation.route == .zcode(.go))
        observation.receive(nil)
        observation.expireGracePeriod()
        precondition(observation.route == .zcode(.unknown))
        observation.receive(.zcode(.glm))
        observation.stop()
        let away = observation.staleMessage(lockedOffscreen: true)
        let stale = observation.panel(from: snapshot, staleMessage: away)
        precondition(stale.title == "GLM" && stale.health == .stale && stale.statusMessage == away && away != nil)
        precondition(observation.staleMessage(lockedOffscreen: false) != nil)
        observation.receive(.zcode(.glm))
        let back = observation.staleMessage(lockedOffscreen: false)
        precondition(observation.panel(from: snapshot, staleMessage: back).health == .live && back == nil)
        print("ZCode route observation: transient nil, expiry, offscreen lock and foreground refresh PASS")
    }
    #endif

    static func testAntigravity(_ root: URL) async throws {
        let fixture = root.appendingPathComponent("antigravity")
        let cockpit = fixture.appendingPathComponent("cockpit")
        let brain = fixture.appendingPathComponent("brain")
        let cache = fixture.appendingPathComponent("cache")
        let cacheFile = cache.appendingPathComponent("antigravity-stats-cache.json")
        let transcript = brain.appendingPathComponent("session/.system_generated/logs/transcript.jsonl")
        let full = transcript.deletingLastPathComponent().appendingPathComponent("transcript_full.jsonl")
        let misplaced = brain.appendingPathComponent("session/logs/transcript.jsonl")
        let now = Date()
        let seconds = Int(now.timeIntervalSince1970)
        let today = Calendar.current.startOfDay(for: now)
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        let formatter = ISO8601DateFormatter()
        let reset = "2030-01-02T03:04:05Z"
        let resetSeconds = Int(formatter.date(from: reset)!.timeIntervalSince1970)
        let email = "Quota-Fixture@Example.TEST"
        let hash = "f7453f7ca1e6a63a57b7bc667e7ce995f56cb4f38a32490731cd3ac86f43db02"
        let primary = cockpit.appendingPathComponent("cache/quota_api_v1_desktop/authorized/\(hash).json")
        try write(["email": "  \(email)\n"], to: cockpit.appendingPathComponent("current_account.json"))
        func bucket(_ id: String, _ remaining: Double) -> JSONObject {
            ["bucketId": id, "remainingFraction": remaining, "resetTime": reset, "window": id]
        }
        func writePrimary(at timestamp: Int, remaining: Double = 0.75) throws {
            let groups: [JSONObject] = [
                ["displayName": email, "buckets": [bucket("gemini-5h", remaining), bucket("gemini-weekly", 0.5)]],
                ["displayName": "Third party", "buckets": [bucket("3p-5h", 0.125), bucket("3p-weekly", 1)]]
            ]
            try write(["updatedAt": timestamp * 1000,
                       "payload": ["quota_summary": ["groups": groups], "models": [:]]], to: primary)
        }
        try writePrimary(at: seconds)

        func planner(_ input: Int, date: Date = today, model: String = "gemini-current") -> JSONObject {
            ["type": "PLANNER_RESPONSE", "created_at": formatter.string(from: date),
             "input_tokens": input, "output_tokens": 4, "cache_read_tokens": 6, "model": model,
             "content": "PRIVATE_CONTENT", "thinking": "PRIVATE_THINKING",
             "tool_calls": ["PRIVATE_TOOL_CALL"], "prompt": "PRIVATE_PROMPT"]
        }
        try FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: misplaced.deletingLastPathComponent(), withIntermediateDirectories: true)
        try line(planner(10_000, model: "wrong-source")).write(to: full)
        try line(planner(20_000, model: "wrong-path")).write(to: misplaced)
        var user = planner(30_000)
        user["type"] = "USER_MESSAGE"
        var invalid = planner(40_000)
        invalid["cache_read_tokens"] = true
        var incomplete = planner(50_000)
        incomplete.removeValue(forKey: "cache_read_tokens")
        var large = planner(9, date: today.addingTimeInterval(1))
        large["content"] = String(repeating: "x", count: 2 * 1024 * 1024)
        var bytes = try line(planner(5, date: yesterday, model: "gemini-old"))
        for record in [user, invalid, incomplete, planner(-1), large] {
            try bytes.append(line(record))
        }
        try bytes.write(to: transcript)

        let store = AntigravityUsageStore(cockpitHome: cockpit, brainRoot: brain, cacheDirectory: cache)
        let cached = await store.cachedSnapshot()
        precondition(cached.quotaSource == "cockpit-cache" && cached.quotaUpdatedAt == seconds)
        precondition(cached.gemini5h == ZCodeQuota(usedPercent: 25, resetsAt: resetSeconds))
        precondition(cached.geminiWeekly == ZCodeQuota(usedPercent: 50, resetsAt: resetSeconds))
        precondition(cached.thirdParty5h == ZCodeQuota(usedPercent: 87.5, resetsAt: resetSeconds))
        precondition(cached.thirdPartyWeekly == ZCodeQuota(usedPercent: 0, resetsAt: resetSeconds))
        let bounded = await store.refreshLocal()
        let pending = await store.hasPendingWork
        precondition(pending && !bounded.statsReady && bounded.cumulativeTokens == 15)

        // Restart midway through a large line using only the committed offset.
        let reopened = AntigravityUsageStore(cockpitHome: cockpit, brainRoot: brain, cacheDirectory: cache)
        _ = await reopened.refreshLocal()
        let local = await reopened.refreshLocal()
        precondition(local.statsReady && local.todayTokens == 19 && local.yesterdayTokens == 15)
        precondition(local.cumulativeTokens == 34 && local.latestModel == "gemini-current")
        let panel = local.toPanelModel(now: seconds)
        precondition(panel.harness == .antigravity && panel.title == "AGY" && panel.accent == .antigravityIndigo)
        precondition(panel.health == .live && panel.details.map(\.title) == ["Gem 5h", "Gem 周", "3P 5h", "3P 周", "最近模型"])
        precondition(local.toPanelModel(now: seconds + 1200).health == .live)
        let stale = local.toPanelModel(now: seconds + 1201)
        precondition(stale.health == .stale && stale.statusMessage == "配额缓存较旧（请确认 Cockpit Tools 运行中）")

        let more = try line(planner(7, date: today.addingTimeInterval(2), model: "gemini-latest"))
        try append(Data(more.prefix(more.count / 2)), to: transcript)
        await reopened.logsChanged([full.path, misplaced.path])
        let ignored = await reopened.hasPendingWork
        precondition(!ignored)
        await reopened.logsChanged([transcript.path])
        let partial = await reopened.refreshLocal()
        precondition(partial.statsReady && partial.cumulativeTokens == 34)
        try append(Data(more.dropFirst(more.count / 2)), to: transcript)
        await reopened.logsChanged([transcript.path])
        try writePrimary(at: seconds - 1201, remaining: 0.125)
        let appended = await reopened.refreshLocal()
        precondition(appended.cumulativeTokens == 51 && appended.latestModel == "gemini-latest")
        precondition(appended.gemini5h?.usedPercent == 87.5 && appended.toPanelModel(now: seconds).health == .stale)
        await reopened.flushLocalStats()

        let cold = AntigravityUsageStore(cockpitHome: cockpit, brainRoot: brain, cacheDirectory: cache)
        let coldCached = await cold.cachedSnapshot()
        let rescanned = await cold.refreshLocal()
        precondition(coldCached.cumulativeTokens == 51 && rescanned.cumulativeTokens == 51)
        let diagnostic = try JSONEncoder().encode(rescanned)
        let helperFiles = try FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil)
        precondition(helperFiles.map(\.lastPathComponent).contains(cacheFile.lastPathComponent))
        let helperCaches = try helperFiles.map { try Data(contentsOf: $0) }
        for output in helperCaches + [diagnostic] {
            let contents = String(decoding: output, as: UTF8.self).lowercased()
            for secret in [email.lowercased(), "private_", "content", "thinking", "tool_calls", "prompt"] {
                precondition(!contents.contains(secret), "sensitive field in Antigravity consumer output")
            }
        }

        try FileManager.default.removeItem(at: primary)
        let database = cockpit.appendingPathComponent("platform-quota-history-v1.sqlite")
        do {
            var db: OpaquePointer?
            precondition(sqlite3_open(database.path, &db) == SQLITE_OK)
            defer { sqlite3_close(db) }
            let observed = seconds * 1000
            let sql = """
                CREATE TABLE quota_observations(platform, account_id, metric, label, observed_at, remaining, reset_at);
                INSERT INTO quota_observations VALUES
                  ('antigravity', 'active', 'gemini-5h', '', \(observed - 3000), 99, NULL),
                  ('antigravity', 'active', 'gemini', '5h', \(observed), 75, \(resetSeconds * 1000 + 999)),
                  ('antigravity', 'active', 'gemini', 'weekly', \(observed - 1000), 55.5, NULL),
                  ('antigravity', 'active', '3p-5h', '5h', \(observed), 12.5, NULL),
                  ('antigravity', 'active', 'unmapped', '3p-weekly', \(observed), 90, NULL),
                  ('antigravity', 'other', 'gemini-weekly', '', \(observed - 500), 1, NULL),
                  ('other-platform', 'active', 'gemini-5h', '', \(observed + 1000), 0, NULL);
                """
            precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }
        let fallback = await cold.refreshLocal()
        precondition(fallback.quotaSource == "cockpit-sqlite" && fallback.quotaUpdatedAt == seconds)
        precondition(fallback.gemini5h == ZCodeQuota(usedPercent: 25, resetsAt: resetSeconds))
        precondition(fallback.geminiWeekly == ZCodeQuota(usedPercent: 44.5, resetsAt: nil))
        precondition(fallback.thirdParty5h?.usedPercent == 87.5 && fallback.thirdPartyWeekly?.usedPercent == 10)
        try Data("unreadable JSON".utf8).write(to: primary)
        let corrupt = await cold.refreshLocal()
        precondition(corrupt.quotaSource == "cockpit-sqlite" && corrupt.error == nil)

        let finalLine = try line(planner(1, date: today.addingTimeInterval(3), model: "gemini-final"))
        try append(Data(finalLine.dropLast()), to: transcript)
        await cold.invalidateDiscovery()
        let withoutNewline = await cold.refreshLocal()
        precondition(withoutNewline.cumulativeTokens == 62 && withoutNewline.latestModel == "gemini-final")
        try append(Data([10]), to: transcript)
        await cold.logsChanged([transcript.path])
        let withNewline = await cold.refreshLocal()
        precondition(withNewline.cumulativeTokens == 62)

        let summaries = fixture.appendingPathComponent("conversation_summaries.db")
        var summaryDB: OpaquePointer?
        precondition(sqlite3_open(summaries.path, &summaryDB) == SQLITE_OK)
        let metadata = """
            CREATE TABLE conversation_summaries(conversation_id TEXT, parent_conversation_id TEXT);
            INSERT INTO conversation_summaries VALUES ('session', NULL), ('subagent', 'session'), ('second-main', '   ');
            """
        precondition(sqlite3_exec(summaryDB, metadata, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(summaryDB)
        let subagent = brain.appendingPathComponent("subagent/.system_generated/logs/transcript.jsonl")
        try FileManager.default.createDirectory(at: subagent.deletingLastPathComponent(), withIntermediateDirectories: true)
        try line(planner(1, date: today.addingTimeInterval(12), model: "claude-subagent")).write(to: subagent)
        await cold.logsChanged([subagent.path])
        let main = await cold.refreshLocal()
        precondition(main.activeSignal?.modelID == "gemini-final" && main.toPanelModel(now: seconds).subtitleTag == "Gem")
        let secondMain = brain.appendingPathComponent("second-main/.system_generated/logs/transcript.jsonl")
        try FileManager.default.createDirectory(at: secondMain.deletingLastPathComponent(), withIntermediateDirectories: true)
        try line(["type": "PLANNER_RESPONSE", "created_at": formatter.string(from: today.addingTimeInterval(7)),
                  "model": "claude-opus-4-5"]).write(to: secondMain)
        await cold.logsChanged([secondMain.path])
        let thirdParty = await cold.refreshLocal()
        precondition(thirdParty.activeSignal?.modelID == "claude-opus-4-5")
        let thirdPartyPanel = thirdParty.toPanelModel(now: seconds)
        precondition(thirdPartyPanel.subtitleTag == "3P")
        precondition(thirdPartyPanel.row1 == .quota("3P 5h", thirdParty.thirdParty5h))
        precondition(thirdPartyPanel.row2 == .quota("3P 周", thirdParty.thirdPartyWeekly))
        let unindexed = brain.appendingPathComponent("new-main/.system_generated/logs/transcript.jsonl")
        try FileManager.default.createDirectory(at: unindexed.deletingLastPathComponent(), withIntermediateDirectories: true)
        try line(planner(1, date: today.addingTimeInterval(9), model: "gemini-new-main")).write(to: unindexed)
        await cold.logsChanged([unindexed.path])
        let beforeIndex = await cold.refreshLocal()
        precondition(beforeIndex.activeSignal?.modelID == "gemini-new-main")

        precondition(sqlite3_open(summaries.path, &summaryDB) == SQLITE_OK)
        precondition(sqlite3_exec(summaryDB, "BEGIN EXCLUSIVE", nil, nil, nil) == SQLITE_OK)
        let whileLocked = await cold.refreshLocal()
        precondition(whileLocked.activeSignal?.modelID == "claude-opus-4-5")
        precondition(sqlite3_exec(summaryDB, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        sqlite3_close(summaryDB)
        try FileManager.default.removeItem(at: summaries)
        let withoutDatabase = await cold.refreshLocal()
        precondition(withoutDatabase.activeSignal?.modelID == "claude-opus-4-5")
        await cold.flushLocalStats()
        let restarted = AntigravityUsageStore(cockpitHome: cockpit, brainRoot: brain, cacheDirectory: cache)
        let restored = await restarted.refreshLocal()
        precondition(restored.activeSignal?.modelID == "claude-opus-4-5")

        let fallbackBrain = fixture.appendingPathComponent("fallback-brain")
        let fallbackMain = fallbackBrain.appendingPathComponent("unindexed/.system_generated/logs/transcript.jsonl")
        let fallbackSub = fallbackBrain.appendingPathComponent("unindexed-sub/.system_generated/logs/transcript.jsonl")
        for path in [fallbackMain, fallbackSub] {
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try line(planner(1, date: today, model: "gemini-fallback")).write(to: fallbackMain)
        let origin = try line(["type": "SESSION_METADATA", "parent_conversation_id": "unindexed"])
        try (origin + line(planner(1, date: today.addingTimeInterval(15), model: "claude-fallback-sub"))).write(to: fallbackSub)
        let fallbackStore = AntigravityUsageStore(cockpitHome: cockpit, brainRoot: fallbackBrain, cacheDirectory: cache)
        let transcriptFallback = await fallbackStore.refreshLocal()
        precondition(transcriptFallback.activeSignal?.modelID == "gemini-fallback" && transcriptFallback.cumulativeTokens == 22)

        let chunk = Data(repeating: 32, count: 2 * 1024 * 1024)
        let initialSize = try Data(contentsOf: fallbackMain).count
        for _ in 0..<5 {
            try append(chunk, to: fallbackMain)
            await fallbackStore.logsChanged([fallbackMain.path])
            let partial = await fallbackStore.refreshLocal()
            precondition(partial.statsReady && partial.cumulativeTokens == 22)
        }
        await fallbackStore.flushLocalStats()
        let persisted = try JSONSerialization.jsonObject(with: Data(contentsOf: cacheFile)) as! JSONObject
        let cursors = persisted["files"] as! [String: JSONObject]
        let skippedOffset = initialSize + 5 * chunk.count
        precondition(cursors.values.contains {
            $0["skippingOversizedLine"] as? Bool == true && $0["offset"] as? Int == skippedOffset
        }, "oversized unterminated bytes must be discarded and their offset committed")
        try append(line(planner(10_000, model: "gemini-oversized-suffix")), to: fallbackMain)
        try append(line(planner(2, date: today.addingTimeInterval(1), model: "gemini-after-oversized")), to: fallbackMain)
        let afterRestart = AntigravityUsageStore(cockpitHome: cockpit, brainRoot: fallbackBrain, cacheDirectory: cache)
        let recovered = await afterRestart.refreshLocal()
        precondition(recovered.statsReady && recovered.cumulativeTokens == 34)
        precondition(recovered.latestModel == "gemini-after-oversized")
    }

    static func setModified(_ url: URL, seconds: Int) throws {
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(seconds))],
                                              ofItemAtPath: url.path)
    }

    static func testSubscriptionRouter() {
        let matrix: [(String?, String?, String?, SubscriptionPool, String?)] = [
            ("opencode-go-responses", "gpt-model", nil, .opencodeGo, "Go"),
            ("go", nil, nil, .opencodeGo, "Go"),
            (nil, nil, "opencode.ai", .opencodeGo, "Go"),
            ("builtin:bigmodel-coding-plan", "gpt-model", nil, .glmCodingPlan, "GLM"),
            ("zai", nil, nil, .glmCodingPlan, "GLM"),
            (nil, nil, "open.bigmodel.cn", .glmCodingPlan, "GLM"),
            ("command-code", "gpt-model", nil, .commandCodeGOAT, "GOAT"),
            ("goat", nil, nil, .commandCodeGOAT, "GOAT"),
            (nil, nil, "api.commandcode.ai", .commandCodeGOAT, "GOAT"),
            ("dsh-codex-subscription", "glm-model", nil, .codexOfficial, "GPT"),
            ("openai-codex", "o3", nil, .codexOfficial, "GPT"),
            ("openai", nil, nil, .codexOfficial, "GPT"),
            ("chatgpt", nil, nil, .codexOfficial, "GPT"),
            ("custom", "chatgpt-model", nil, .codexOfficial, "GPT"),
            (nil, "codex-mini", nil, .codexOfficial, "GPT"),
            ("antigravity", "GEMINI-flash", nil, .antigravityGemini, "Gem"),
            ("verified-antigravity", "gpt-model", nil, .antigravityThirdParty, "3P"),
            ("openai", "gpt-model", "api.deepseek.com", .payAsYouGo, "API"),
            (nil, "gpt-model", "api.anthropic.com", .payAsYouGo, "API"),
            (nil, nil, "api.siliconflow.cn", .payAsYouGo, "API"),
            ("openrouter", "gpt-model", nil, .payAsYouGo, "API"),
            ("deepseek", nil, nil, .payAsYouGo, "API"),
            (nil, "custom-model", nil, .payAsYouGo, "API"),
            (nil, nil, nil, .unknown, nil)
        ]
        for harness in [HarnessID.zcode, .dsh, .opencode, .claude] {
            for (provider, model, host, pool, tag) in matrix {
                let route = SubscriptionRouter.resolve(
                    ActiveModelSignal(harness: harness, providerID: provider, modelID: model,
                                      baseURLHost: host, source: "fixture"))
                let officialClaude = harness == .claude && (host == nil || host == "api.anthropic.com")
                precondition(route.pool == (officialClaude ? .claudeOfficial : pool)
                    && route.subscriptionTag == (officialClaude ? nil : tag), "routing matrix failed for \(harness)")
            }
        }
        for (provider, model, host, _, _) in matrix {
            let route = SubscriptionRouter.resolve(ActiveModelSignal(harness: .codex, providerID: provider, modelID: model,
                                                                       baseURLHost: host, source: "fixture"))
            precondition(route.pool == .codexOfficial && route.subscriptionTag == nil && route.accent == .codexLime)
        }
        for model in ["", "gemini-flash", "Gemini Pro", "claude-sonnet", "gpt-5", "o3", "opus"] {
            let route = SubscriptionRouter.resolve(ActiveModelSignal(harness: .antigravity, modelID: model, source: "fixture"))
            let gemini = model.isEmpty || model.lowercased().contains("gemini")
            precondition(route.pool == (gemini ? .antigravityGemini : .antigravityThirdParty))
            precondition(route.subscriptionTag == (model.isEmpty ? nil : (gemini ? "Gem" : "3P")))
        }
    }

    static func testSharedSubscriptionPanels() {
        let now = 1_700_000_000
        let dsh = DSHUsageSnapshot(goRolling: ZCodeQuota(usedPercent: 51), goWeekly: ZCodeQuota(usedPercent: 29),
                                   goMonthly: ZCodeQuota(usedPercent: 41), goSampledAt: now - 10,
                                   commandCodeRolling: ZCodeQuota(usedPercent: 62), commandCodeSampledAt: now - 15,
                                   todayTokens: 25, todayCalls: 5, todayCost: 0.25)
        let zcode = ZCodeUsageSnapshot(provider: .go, goRolling: ZCodeQuota(usedPercent: 12),
                                      commandCodeRolling: ZCodeQuota(usedPercent: 14), fetchedAt: now - 20)
        let opencode = OpenCodeUsageSnapshot(goSampledAt: now - 30,
                                          goRolling: ZCodeQuota(usedPercent: 27), todayTokens: 43, fetchedAt: now)
        var pools = SubscriptionPoolSnapshots(zcode: zcode, dsh: dsh, opencode: opencode)
        func panel(_ harness: HarnessID, _ provider: String, model: String = "gpt-fixture") -> TouchBarPanelModel {
            SubscriptionPanelComposer.compose(
                harness: harness, signal: ActiveModelSignal(harness: harness, providerID: provider, modelID: model,
                    baseURLHost: harness == .claude ? "proxy.example.test" : nil, source: "fixture"),
                pools: pools, now: now).model
        }
        let go = panel(.opencode, "go")
        precondition(go.title == "OpenC" && go.subtitleTag == "Go" && go.summaryRow1 == "今日 43")
        precondition(go.updatedAt == now - 10 && go.row1 == .quota("5小时", dsh.goRolling))
        pools.opencode?.goSampledAt = now - 5
        precondition(panel(.claude, "go").row1 == .quota("5小时", opencode.goRolling))
        pools.opencode?.goRolling?.resetsAt = now - 1
        precondition(panel(.claude, "go").row1 == .quota("5小时", dsh.goRolling))
        let goat = panel(.dsh, "commandcode")
        precondition(goat.subtitleTag == "GOAT" && goat.row1 == .quota("5小时", dsh.commandCodeRolling))
        let rolling = ZCodeQuota(usedPercent: 12, resetsAt: now + 100)
        let weekly = ZCodeQuota(usedPercent: 29, resetsAt: now + 100)
        let monthly = ZCodeQuota(usedPercent: 41, resetsAt: now + 100)
        pools.zcode?.goRolling = rolling
        pools.zcode?.goWeekly = ZCodeQuota(usedPercent: 20)
        pools.opencode?.goRolling = nil
        pools.opencode?.goMonthly = monthly
        pools.dsh?.goRollingSampledAt = now - 40
        pools.dsh?.goWeekly = weekly
        pools.dsh?.goWeeklySampledAt = now - 1
        pools.dsh?.goMonthly = nil
        let mixedGo = panel(.opencode, "go")
        precondition(mixedGo.row1 == .quota("5小时", rolling) && mixedGo.row2 == .quota("1月", monthly))
        precondition(mixedGo.summaryRow2 == "周余 71%" && mixedGo.updatedAt == now - 1)

        pools.zcode?.commandCodeRolling = rolling
        pools.zcode?.commandCodeMonthly = monthly
        pools.dsh?.commandCodeRollingSampledAt = now - 40
        pools.dsh?.commandCodeWeekly = weekly
        pools.dsh?.commandCodeWeeklySampledAt = now - 2
        let mixedGoat = panel(.dsh, "commandcode")
        precondition(mixedGoat.row1 == .quota("5小时", rolling) && mixedGoat.row2 == .quota("1月", monthly))
        precondition(mixedGoat.summaryRow2 == "周余 71%" && mixedGoat.updatedAt == now - 2)

        // Both coordinator paths use this decision to request the other Go source.
        let staleRolling = ZCodeQuota(usedPercent: 12, resetsAt: now)
        let partialWindows: [(ZCodeQuota?, ZCodeQuota?, ZCodeQuota?)] = [
            (nil, weekly, monthly), (rolling, nil, monthly), (rolling, weekly, nil), (staleRolling, weekly, monthly)
        ]
        for partial in partialWindows {
            precondition(!SubscriptionPanelComposer.hasCompleteGoQuota(
                rolling: partial.0, weekly: partial.1, monthly: partial.2, now: now))
        }
        precondition(SubscriptionPanelComposer.hasCompleteGoQuota(
            rolling: rolling, weekly: weekly, monthly: monthly, now: now))

        let api = panel(.dsh, "deepseek", model: "deepseek-v4")
        precondition(api.subtitleTag == "API" && api.summaryRow1 == "今日 25")
        precondition(api.row1 == .metricBar(label: "今日", fillRatio: nil, primaryText: "25", secondaryText: "5次"))
        precondition(api.row2 == .metricBar(label: "模型", fillRatio: nil, primaryText: "deepseek-v4", secondaryText: "费 $0.25"))
        var codex = UsageSnapshot.placeholder
        codex.source = "session"
        codex.primary?.usedPercent = 37
        codex.primary?.resetsAt = now + 10
        pools.codex = codex
        for harness in [HarnessID.zcode, .dsh, .opencode, .claude] {
            let local = panel(harness, "codex")
            precondition(local.row1 == .quota("5小时", nil) && local.health == .stale)
        }
        for source in ["app-server", "remote"] {
            pools.codex?.source = source
            let official = panel(.dsh, "codex")
            precondition(official.title == "DSH" && official.subtitleTag == "GPT" && official.summaryRow1 == "今日 25")
            precondition(official.row1 == .quota("5小时", ZCodeQuota(usedPercent: 37, resetsAt: now + 10)))
        }
        let secondary = LimitWindow(name: "fixture-weekly", usedPercent: 44, windowMinutes: 10_080, resetsAt: now + 20)
        let secondaryLabel = UsageFormatting.windowLabel(secondary)
        for reset: Int? in [nil, now - 1, now, now + 20] {
            var window = secondary
            window.resetsAt = reset
            pools.codex?.secondary = window
            let crossHarness = panel(.dsh, "codex")
            precondition(crossHarness.details.contains { $0.title == secondaryLabel } == (reset == now + 20))
        }
        pools.codex?.primary?.resetsAt = now
        let secondaryOnly = panel(.zcode, "codex")
        precondition(secondaryOnly.row1 == .quota("--", nil))
        precondition(secondaryOnly.health == .live && secondaryOnly.details.contains { $0.title == secondaryLabel })
        pools.codex?.secondary?.resetsAt = nil
        precondition(panel(.zcode, "codex").health == .stale)
    }

    static func testCodexActiveSignal(_ root: URL) throws {
        let home = root.appendingPathComponent("codex-model")
        let log = home.appendingPathComponent("sessions/rollout.jsonl")
        try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        let meta = try line(["type": "session_meta", "payload": ["model_provider": "openai"]])
        let turn = try line(["type": "turn_context", "payload": ["model": "gpt-fixture", "service_tier": "fast",
            "collaboration_mode": ["settings": ["reasoning_effort": "xhigh"]]]])
        try (meta + turn).write(to: log)
        let signal = ActiveModelSignal.latestCodexSession(codexHome: home)
        precondition(signal?.providerID == "openai" && signal?.modelID == "gpt-fixture")
        precondition(signal?.effort == "xhigh" && signal?.speedMode == "fast" && signal?.evidence == .sessionHistory)
        let applied = try line(["type": "event_msg", "payload": ["type": "thread_settings_applied", "effort": "max"]])
        try append(applied, to: log)
        precondition(ActiveModelSignal.latestCodexSession(codexHome: home)?.effort == "max")
    }

    static func testDSHActiveSignals(_ root: URL) async throws {
        let home = root.appendingPathComponent("dsh-routing")
        let patch = home.appendingPathComponent("profiles/desktop/cordis.patch.yml")
        let requests = home.appendingPathComponent("storages/dsh-opencode/requests.jsonl")
        let ledger = home.appendingPathComponent("storages/cost-meter/ledger.json")
        let now = Int(Date().timeIntervalSince1970)
        try FileManager.default.createDirectory(at: patch.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: requests.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("""
            - id: some-plugin
              config:
                provider: go-other
            - id: agent-default-model
              name: agent-default-model
              config:
                provider: 'opencode-go'
                model: "model-go" # comment
                reasoningEffort: High
            - id: next-plugin
              config:
                provider: should-not-match
            """.utf8).write(to: patch)
        try setModified(patch, seconds: now - 20)
        let store = DSHUsageStore(dshHome: home)
        func expect(_ pool: SubscriptionPool, source: String) async {
            let snapshot = await store.refreshLocal()
            precondition(snapshot.activeSignal?.source == source)
            precondition(SubscriptionRouter.resolve(snapshot.activeSignal).pool == pool)
        }
        await expect(.opencodeGo, source: "cordis-patch")
        let configured = await store.cachedSnapshot()
        precondition(configured.activeSignal?.effort == "high" && configured.activeSignal?.evidence == .configured)
        let request = try line(["at": (now - 15) * 1_000, "provider": "dsh-codex-subscription", "model": "gpt-fixture"])
        try (Data(repeating: 32, count: 32_768) + Data([10]) + request + Data("invalid\n\n".utf8)).write(to: requests)
        await expect(.codexOfficial, source: "requests-jsonl")

        try Data("agent-default-model:\n  provider: openai-codex\n  model: gpt-6.2-sol\n".utf8).write(to: patch)
        try setModified(patch, seconds: now - 20)
        var backgroundRequests = Data()
        for (offset, purpose) in ["composer-prediction", "session-title", "compaction"].enumerated() {
            backgroundRequests += try line(["at": (now + offset) * 1_000, "purpose": purpose,
                                            "provider": "opencode-go-direct", "model": "deepseek-v4.1-flash"])
        }
        try backgroundRequests.write(to: requests)
        await expect(.codexOfficial, source: "cordis-patch")
        let conversation = try line(["at": (now - 15) * 1_000, "purpose": "CHAT",
                                     "provider": "openai-codex", "model": "gpt-6-luna"])
        try (conversation + backgroundRequests).write(to: requests)
        await expect(.codexOfficial, source: "requests-jsonl")

        let sessions: [JSONObject] = [
            ["at": (now - 10) * 1_000, "byProviderModel": [
                "openai-codex:gpt-6.2-sol": ["input": 100, "calls": 3],
                "opencode-go-direct:deepseek-v4.1-flash": ["input": 5, "calls": 200],
                "deepseek:deepseek-other": ["input": 100, "calls": 1]
            ]],
            ["at": (now - 30) * 1_000, "byProviderModel": ["go:go-old": ["calls": 10]]]
        ]
        let reset = "2099-01-01T00:00:00Z"
        try write(["days": ["2026-01-01": ["sessions": sessions]],
                   "planSamples": ["go": ["weekly": ["t": now * 1_000, "p": 30, "r": reset]],
                                   "commandcode": ["fiveHour": ["t": (now + 1) * 1_000, "p": 20, "r": reset]]]],
                  to: ledger)
        await expect(.codexOfficial, source: "ledger-session")
        let samples = await store.refreshLocal()
        precondition(samples.activeSignal?.modelID == "gpt-6.2-sol")
        precondition(samples.goSampledAt == now && samples.commandCodeSampledAt == now + 1)
        precondition(samples.goWeekly?.usedPercent == 30 && samples.commandCodeRolling?.usedPercent == 20)
        try Data("agent-default-model:\n  provider: deepseek\n  model: deepseek-v4\n".utf8).write(to: patch)
        try setModified(patch, seconds: now - 5)
        await expect(.payAsYouGo, source: "cordis-patch")
    }

    static func testClaudeSettings(_ root: URL) async throws {
        let home = root.appendingPathComponent("claude-routing")
        let projects = home.appendingPathComponent("projects")
        let settings = home.appendingPathComponent("settings.json")
        let transcript = projects.appendingPathComponent("sample/log.jsonl")
        let now = Int(Date().timeIntervalSince1970)
        let date = Date(timeIntervalSince1970: Double(now))
        try FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        try line(["type": "assistant", "uuid": "assistant", "timestamp": ISO8601DateFormatter().string(from: date),
                  "message": ["model": "claude-sonnet-fixture", "usage": ["input_tokens": 8]]]).write(to: transcript)
        let secrets = ["SECRET_AUTH_FIXTURE", "SECRET_KEY_FIXTURE", "PRIVATE_USER", "PRIVATE_PATH", "PRIVATE_QUERY", "PRIVATE_OTHER"]
        let store = ClaudeUsageStore(projectsRoot: projects, cacheDirectory: home, settingsURL: settings,
            usageCacheURL: home.appendingPathComponent("fixture-claude.json"),
            desktopCacheURL: home.appendingPathComponent("fixture-Cache_Data"))
        let hosts: [(String, SubscriptionPool)] = [("open.bigmodel.cn", .glmCodingPlan),
                                                    ("opencode.ai", .opencodeGo), ("api.deepseek.com", .payAsYouGo)]
        for (host, pool) in hosts {
            try write(["model": "opus", "env": [
                "ANTHROPIC_BASE_URL": "https://PRIVATE_USER:pass@\(host)/PRIVATE_PATH?query=PRIVATE_QUERY",
                "ANTHROPIC_DEFAULT_OPUS_MODEL": "configured-opus",
                "ANTHROPIC_MODEL": "configured-default",
                "ANTHROPIC_AUTH_TOKEN": secrets[0], "ANTHROPIC_API_KEY": secrets[1], "OTHER": secrets[5]
            ]], to: settings)
            try setModified(settings, seconds: now + 1)
            let configured = await store.refreshLocal()
            precondition(configured.activeSignal?.baseURLHost == host && configured.activeSignal?.modelID == "configured-default")
            precondition(configured.activeSignal?.source == "claude-settings")
            precondition(SubscriptionRouter.resolve(configured.activeSignal).pool == pool)
            try setModified(settings, seconds: now - 1)
            let chat = await store.refreshLocal()
            precondition(chat.activeSignal?.modelID == "claude-sonnet-fixture" && chat.activeSignal?.source == "claude-jsonl")
            precondition(chat.activeSignal?.baseURLHost == host)
            let snapshotJSON = try JSONEncoder().encode(chat) + JSONEncoder().encode(configured)
            await store.flushLocalStats()
            let cacheJSON = try Data(contentsOf: home.appendingPathComponent("claude-stats-cache.json"))
            let outputs = String(decoding: snapshotJSON + cacheJSON, as: UTF8.self)
            for secret in secrets + ["ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_API_KEY"] {
                precondition(!outputs.contains(secret), "Claude credentials escaped the settings reader")
            }
        }
        for (top, envModel, expected) in [("opus", "", "configured-opus"), ("opus", " ", "configured-opus"),
                                          ("claude-opus-version", "", "claude-opus-version")] {
            try write(["model": top, "env": ["ANTHROPIC_MODEL": envModel,
                                            "ANTHROPIC_DEFAULT_OPUS_MODEL": "configured-opus"]], to: settings)
            try setModified(settings, seconds: now + 1)
            let configured = await store.refreshLocal()
            precondition(configured.activeSignal?.modelID == expected)
        }
    }

    static func testLegacyPanels() {
        let codex = UsageSnapshot(primary: LimitWindow(name: "primary", usedPercent: 12, windowMinutes: 300, resetsAt: 100),
                                  secondary: LimitWindow(name: "secondary", usedPercent: 25, windowMinutes: 10_080, resetsAt: 200),
                                  contextWindow: 200_000, totalTokens: 10, lastTokens: nil, yesterdayTokens: 7,
                                  cumulativeTokens: 99, inputTokens: nil, outputTokens: nil, planType: "plus",
                                  source: "official", fetchedAt: 90, resetCreditsAvailable: 2, resetCreditsExpiresAt: 300)
        let panel = codex.toPanelModel()
        precondition(panel.harness == .codex && panel.accent == .codexLime)
        precondition(panel.row1 == .quotaBar(label: "5小时", usedPercent: 12, resetsAt: 100))
        precondition(panel.row2 == .tickets(label: "重置卡", availableCount: 2, expiresAt: 300))
        precondition(panel.summaryRow1 == "昨日 7" && panel.summaryRow2 == "累计 99")
        precondition(panel.details.count == 4 && panel.details.last?.subtitle == "plus")
        precondition(codex.toPanelModel(displayTitle: "GPT", health: .stale, statusMessage: "cached").accent == .gptEmerald)
        precondition(UsageSnapshot.placeholder.toPanelModel().details.isEmpty)
        var zcode = ZCodeUsageSnapshot(provider: .go, glmPrimary: ZCodeQuota(usedPercent: 12),
                                      goWeekly: ZCodeQuota(usedPercent: 15), commandCodeWeekly: ZCodeQuota(usedPercent: 20),
                                      todayTokens: 23, cumulativeTokens: 89, statsReady: true, fetchedAt: 100)
        let go = zcode.toPanelModel()
        precondition(go.title == "Go" && go.accent == .goTeal && go.summaryRow2 == "周余 85%" && go.details.count == 5)
        zcode.provider = .commandCode
        let goat = zcode.toPanelModel()
        precondition(goat.title == "GOAT" && goat.summaryRow2 == "周余 80%" && goat.details.count == 3)
        zcode.provider = .glm
        let glm = zcode.toPanelModel()
        precondition(glm.title == "GLM" && glm.summaryRow2 == "累计 89" &&
                     glm.row2 == .quotaBar(label: "1周", usedPercent: nil, resetsAt: nil))
        zcode.provider = .unknown
        let unknown = zcode.toPanelModel(lastKnownProvider: .commandCode)
        precondition(unknown.title == "ZCode" && unknown.summaryRow2 == "累计 89" && unknown.details.count == 3)
    }
}

extension MultiHarnessCoreHarness {
    static func testNativeAntigravity(_ root: URL) async throws {
        precondition(AntigravityUsageStore.quotaRPCRequests.elementsEqual([
            ("RetrieveUserQuotaSummary", #"{"forceRefresh":true}"#),
            ("RetrieveUserQuotaSummary", #"{"forceRefresh":false}"#),
            ("GetUserStatus", #"{"metadata":{"ideName":"antigravity"}}"#)
        ], by: ==), "RPC must request fresh quota before trying cached quota and user status")

        let daemonRoot = root.appendingPathComponent("native/daemon")
        let hub = daemonRoot.appendingPathComponent("hub_fixture.json")
        let ls = daemonRoot.appendingPathComponent("ls_fixture.json")
        let pid = ProcessInfo.processInfo.processIdentifier
        try write(["pid": pid, "httpPort": 3456, "csrfToken": "fixture-only"], to: hub)
        try write(["pid": pid, "httpsPort": 4567, "csrfToken": "fixture-only"], to: ls)
        try write(["pid": Int32.max, "httpPort": 3456, "csrfToken": "fixture-only"],
                  to: daemonRoot.appendingPathComponent("hub_dead.json"))
        try setModified(hub, seconds: 100)
        try setModified(ls, seconds: 101)
        precondition(AntigravityUsageStore.newestDaemon(in: [daemonRoot])?.httpsPort == 4567)
        try setModified(hub, seconds: 102)
        precondition(AntigravityUsageStore.newestDaemon(in: [daemonRoot])?.httpPort == 3456)
        let input = Data(#"{"command":{"data":{"groups":[{"buckets":[{"bucketId":"gemini-5h","remainingFraction":0.75},{"bucketId":"3p-weekly","remainingFraction":0.5,"resetTime":"2026-01-01T00:20:20Z"}]}]}}}"#.utf8)
        let now = zcodeISOSeconds("2026-01-01T00:00:00Z")!
        let parsed = AntigravityUsageStore.parseNativeQuota(input, source: "agy-cli", now: now)!
        precondition(parsed.buckets[.gemini5h]?.usedPercent == 25 && parsed.buckets[.thirdPartyWeekly]?.usedPercent == 50)
        let rpcSummary = Data("""
            {"response":{"groups":[{"buckets":[
                {"bucketId":"gemini-5h","remainingFraction":0.75,"resetTime":"2026-01-01T00:20:20Z"},
                {"bucketId":"gemini-weekly","remainingFraction":0.62,"resetTime":"2026-12-08T09:50:14Z"},
                {"bucketId":"3p-5h","remainingFraction":1,"resetTime":"1970-01-01T00:00:00Z"},
                {"bucketId":"3p-weekly","remainingFraction":0.5,"resetTime":"2026-12-08T09:50:14Z"}
            ]}]}}
            """.utf8)
        let rpcBuckets = AntigravityUsageStore.parseNativeQuota(rpcSummary, source: "agy-rpc", now: now)?
            .unexpired(at: now)?.buckets
        precondition(rpcBuckets?.count == 4 && rpcBuckets?[.thirdParty5h]?.usedPercent == 0
                     && rpcBuckets?[.thirdParty5h]?.resetsAt == nil, "RPC must retain all four buckets at epoch zero")

        let cliSummary = Data("""
            {"command":{"data":{"groups":[{"buckets":[
                {"id":"gemini-5h","window":"5h","remaining_fraction":0.75,"reset_time":"2026-01-01T00:20:20Z"},
                {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.61,"reset_time":"2026-12-08T09:50:14Z"},
                {"id":"3p-5h","window":"5h","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"},
                {"id":"3p-weekly","window":"weekly","remaining_fraction":0.5,"reset_time":"2026-12-08T09:50:14Z"}
            ]}]}}}
            """.utf8)
        let cliBuckets = AntigravityUsageStore.parseNativeQuota(cliSummary, source: "agy-cli", now: now)?.buckets
        let weeklyReset = zcodeISOSeconds("2026-12-08T09:50:14Z")!
        precondition(cliBuckets == [
            .gemini5h: ZCodeQuota(usedPercent: 25, resetsAt: now + 1220),
            .geminiWeekly: ZCodeQuota(usedPercent: 39, resetsAt: weeklyReset),
            .thirdParty5h: ZCodeQuota(usedPercent: 0, resetsAt: nil),
            .thirdPartyWeekly: ZCodeQuota(usedPercent: 50, resetsAt: weeklyReset)
        ], "CLI must parse snake_case fields for all four buckets")

        let rpc = Data(#"{"userStatus":{"cascadeModelConfigData":{"clientModelConfigs":[{"label":"Gemini Pro","quotaInfo":{"remainingFraction":0.5,"resetTime":"2026-01-01T00:20:20Z"}},{"label":"Orchestrator (Neon)","quotaInfo":{"remainingFraction":0.25,"window":"weekly","resetTime":"1970-01-01T00:00:00Z"}}]}}}"#.utf8)
        let partial = AntigravityUsageStore.parseNativeQuota(rpc, source: "agy-cli", now: now + 1201)!
        precondition(partial.buckets[.geminiWeekly]?.resetsAt == nil)

        let store = AntigravityUsageStore(cockpitHome: root.appendingPathComponent("native/no-cockpit"),
                                        brainRoot: root.appendingPathComponent("native/no-brain"),
                                        cacheDirectory: root, daemonDirectories: [])
        let cli = await store.refreshNativeQuotas(clock: { (now, 100) }, readCLI: { parsed })
        precondition(cli.thirdPartyWeekly != nil && cli.quotaUpdatedAt == now)
        let retained = await store.refreshNativeQuotas(clock: { (now + 1201, 1301) }, readCLI: { partial })
        precondition(retained.gemini5h?.usedPercent == 50 && retained.thirdPartyWeekly?.usedPercent == 50)
        precondition(retained.quotaUpdatedAt == now && retained.toPanelModel(now: now + 1201).statusMessage == "配额缓存较旧")
        let throttled = await store.refreshNativeQuotas(clock: { (now + 1220, 1320) }, readCLI: {
            preconditionFailure("CLI must stay throttled at the reset boundary")
        })
        precondition(throttled.thirdPartyWeekly == nil && throttled.gemini5h == nil)
        precondition(throttled.geminiWeekly?.usedPercent == 75 && throttled.quotaUpdatedAt == now + 1201)
        precondition(throttled.quotaSource == "agy-cli")
        for (suffix, effort) in [("high", "high"), ("xhigh", "xhigh"), ("max", "max"), ("extra-low", "low"), ("extra", "xhigh")] {
            precondition(AntigravityUsageStore.modelEffort("gemini-pro-" + suffix) == effort)
        }
    }

    static func testClaudeOfficialQuota(_ root: URL) async throws {
        let home = root.appendingPathComponent("claude-official")
        let log = home.appendingPathComponent("projects/log.jsonl")
        let code = home.appendingPathComponent(".claude.json")
        let desktop = home.appendingPathComponent("Cache_Data")
        try FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        let now = Int(Date().timeIntervalSince1970)
        func time(_ seconds: Int) -> String {
            ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: Double(seconds)))
        }
        let reset = time(now + 3600)
        let accepted = try line(["type": "assistant", "uuid": "a", "timestamp": time(now), "perTurnEffort": "HIGH",
            "effort": "low", "message": ["model": "claude-sonnet", "usage": ["input_tokens": 11, "speed": "fast"]]])
        let synthetic = try line(["type": "assistant", "uuid": "b", "timestamp": time(now + 1),
            "message": ["model": "<synthetic>", "usage": ["input_tokens": 999]]])
        try (accepted + synthetic).write(to: log)
        func writeCode(account: String, fetchedAt: Int = now - 20) throws {
            try write(["oauthAccount": ["accountUuid": "account-a", "accessToken": "SECRET_FIXTURE"],
                "cachedUsageUtilization": ["accountUuid": account, "fetchedAtMs": fetchedAt * 1000,
                "utilization": ["five_hour": ["utilization": 20, "resets_at": reset],
                                "seven_day": ["utilization": 33, "resets_at": reset],
                                "seven_day_opus": ["utilization": 44, "resets_at": reset]]]], to: code)
        }
        func simpleCache(key: String, body: Data, status: String, file: String, modified: Int) throws {
            func le<T: FixedWidthInteger>(_ value: T) -> Data {
                var copy = value.littleEndian
                return withUnsafeBytes(of: &copy) { Data($0) }
            }
            func eof(_ streamSize: Int) -> Data {
                le(UInt64(0xf4fa6f45970d41d8)) + Data(count: 8) + le(UInt32(streamSize)) + Data(count: 4)
            }
            let keyBytes = Data(key.utf8)
            let header = le(UInt64(0xfcfb6d1ba7725c30)) + le(UInt32(9)) + le(UInt32(keyBytes.count)) + Data(count: 8)
            let metadata = Data(("HTTP/1.1 " + status + "\0").utf8)
            let path = desktop.appendingPathComponent(file)
            try (header + keyBytes + body + eof(0) + metadata + eof(metadata.count)).write(to: path)
            try setModified(path, seconds: modified)
        }
        let key = "https://claude.ai/api/organizations/desktop-account/usage"
        let plain = Data(#"{"five_hour":{"utilization":41}}"#.utf8)
        let gzip = Data(base64Encoded: "H4sIAAAAAAAC/6tWSsssS43PyC8tUrJSqFYqLcnMyaxKLMnMzwPyTQxqawElS+OEIgAAAA==")!
        let invalid = Data(#"{"five_hour":{"utilization":100}}"#.utf8)
        try simpleCache(key: "1/0/" + key, body: plain, status: "200 OK", file: "plain_0", modified: now - 15)
        try simpleCache(key: "1/0/" + key, body: gzip, status: "200 OK", file: "usage_0", modified: now - 10)
        try simpleCache(key: key + "?leaky=1", body: invalid,
                        status: "200 OK", file: "badkey_0", modified: now - 1)
        try simpleCache(key: key, body: invalid,
                        status: "401 Unauthorized", file: "badstatus_0", modified: now - 1)
        try writeCode(account: "account-a")
        let store = ClaudeUsageStore(projectsRoot: log.deletingLastPathComponent(), cacheDirectory: home,
                                     usageCacheURL: code, desktopCacheURL: desktop)
        let snapshot = await store.refreshLocal()
        precondition(snapshot.fiveHour?.usedPercent == 40 && snapshot.sevenDay == nil && snapshot.sevenDayOpus == nil)
        precondition(snapshot.quotaSource == "claude-desktop-cache" && snapshot.quotaUpdatedAt == now - 10)
        precondition(snapshot.cumulativeTokens == 11)
        precondition(snapshot.activeSignal?.effort == "high" && snapshot.activeSignal?.speedMode == "fast")
        let official = SubscriptionPanelComposer.compose(harness: .claude, signal: snapshot.activeSignal,
                                                         pools: SubscriptionPoolSnapshots(claude: snapshot))
        precondition(official.route.pool == .claudeOfficial && official.model.row1 == .quota("5小时", snapshot.fiveHour))
        precondition(official.model.subtitleTag == nil && official.model.accent == .claudeTerracotta)
        precondition(official.model.effortBadge == "high" && official.model.evidenceLabel == "会话历史")
        try writeCode(account: "account-a", fetchedAt: now)
        let newerCode = await store.refreshLocal()
        precondition(newerCode.fiveHour?.usedPercent == 20 && newerCode.sevenDay?.usedPercent == 33)
        precondition(newerCode.sevenDayOpus?.usedPercent == 44)
        precondition(newerCode.quotaSource == "claude-code-cache" && newerCode.quotaUpdatedAt == now)
        try writeCode(account: "another-account", fetchedAt: now)
        let mismatch = await store.refreshLocal()
        precondition(mismatch.sevenDay == nil && mismatch.quotaSource == "claude-desktop-cache")
        let fallback = SubscriptionPanelComposer.compose(harness: .claude, signal: nil, pools: SubscriptionPoolSnapshots())
        precondition(fallback.route.pool == .claudeOfficial)
        guard case .metricBar(label: "今日", _, _, _) = fallback.model.row1,
              case .metricBar(label: "模型", _, _, _) = fallback.model.row2 else {
            preconditionFailure("Claude official must fall back to local metrics")
        }
    }

    static func testZCodeDatabase(_ root: URL) async throws {
        let home = root.appendingPathComponent("zcode-db")
        let path = home.appendingPathComponent("cli/db/db.sqlite")
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            var db: OpaquePointer?
            precondition(sqlite3_open(path.path, &db) == SQLITE_OK)
            defer { sqlite3_close(db) }
            let sql = """
                CREATE TABLE model_usage(provider_id, model_id, variant, started_at, completed_at, query_source);
                INSERT INTO model_usage VALUES
                    ('go', 'gemini-fixture', 'XHIGH', 1700000000000, NULL, NULL),
                    ('glm', 'fixture', NULL, 1700000000100, NULL, 'compact'),
                    ('glm', 'fixture', NULL, 1700000000200, NULL, 'session_title'),
                    ('glm', 'fixture', NULL, 1700000000300, NULL, 'goal_completion_verification');
                """
            precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }
        let store = ZCodeUsageStore(zcodeHome: home, cacheDirectory: home)
        let signal = await store.dbSignal
        precondition(signal?.providerID == "go" && signal?.modelID == "gemini-fixture" && signal?.observedAt == 1_700_000_000)
        precondition(signal?.evidence == .recentRequest && signal?.effort == "xhigh" && signal?.source == "zcode-db")
        precondition(SubscriptionRouter.resolve(signal).pool == .opencodeGo)
    }

    static func testMenuBarQuota(_ root: URL) throws {
        let url = root.appendingPathComponent("v060/config.json")
        try write(["enabledHarnesses": ["claude"], "refreshIntervalSeconds": 72,
                   "futureSetting": ["nested": [1, 2]],
                   "customAppMatchers": ["claude": ["Test"], "futureHarness": ["bundleID": "dev.future"]]], to: url)
        var config = HarnessConfig.load(from: url, environment: ["CODEX_TOUCHBAR_TARGET_APPS": "Legacy"])
        precondition(config.showMenuBarQuota && config.menuBarQuotaMode == .remaining)
        config.showMenuBarQuota = false
        config.menuBarQuotaMode = .used
        try config.save(to: url)
        let saved = HarnessConfig.load(from: url, environment: [:])
        precondition(!saved.showMenuBarQuota && saved.menuBarQuotaMode == .used)
        precondition(saved.enabledHarnesses == [.claude] && saved.refreshIntervalSeconds == 72)
        precondition(saved.customAppMatchers == [.claude: ["Test"]])
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! JSONObject
        precondition(raw["futureSetting"] as? [String: [Int]] == ["nested": [1, 2]])
        let matchers = raw["customAppMatchers"] as? JSONObject
        precondition(matchers?["futureHarness"] as? [String: String] == ["bundleID": "dev.future"])
        try HarnessConfig(customAppMatchers: [.claude: ["Updated"]]).save(to: url)
        let updated = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! JSONObject
        let updatedMatchers = updated["customAppMatchers"] as? JSONObject
        precondition(updatedMatchers?["claude"] as? [String] == ["Updated"])
        precondition(updatedMatchers?["futureHarness"] as? [String: String] == ["bundleID": "dev.future"])
        for invalid in [Data("{invalid".utf8), Data("[]".utf8)] {
            try invalid.write(to: url)
            do {
                try config.save(to: url)
                preconditionFailure("save must reject an invalid existing config")
            } catch {
                let preserved = try Data(contentsOf: url)
                precondition(preserved == invalid)
            }
        }
        let panel = TouchBarPanelModel(harness: .antigravity, title: "AGY", accent: .antigravityIndigo,
            row1: .quotaBar(label: "5h", usedPercent: 37, resetsAt: nil),
            row2: .quotaBar(label: "1周", usedPercent: 95, resetsAt: nil),
            summaryRow1: "", summaryRow2: "", detailSummary1: "", detailSummary2: "", health: .live,
            updatedAt: Int(Date().timeIntervalSince1970) - 3601)
        let remaining = panel.menuBarQuotaSummary(mode: .remaining)
        precondition(remaining?.text == "AGY 63%·5%" && remaining?.isCritical == true && remaining?.isStale == true)
        precondition(panel.menuBarQuotaSummary(mode: .used)?.text == "AGY 37%·95%")
    }
}
