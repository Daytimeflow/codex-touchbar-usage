import AppKit
import ApplicationServices
import CodexTouchBarCore
import Foundation

let arguments = Set(CommandLine.arguments.dropFirst())
let configuration = UsageStoreConfiguration()

if arguments.contains("--zcode-selection-json") {
    _ = NSApplication.shared
    if arguments.contains("--wait-for-zcode") {
        let deadline = Date().addingTimeInterval(30)
        while NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "dev.zcode.app", Date() < deadline {
            try await Task.sleep(nanoseconds: 250_000_000)
        }
    }
    let foregroundBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
    guard AXIsProcessTrusted() else {
        let result: [String: Any] = ["available": false, "permissionRequired": true,
                                     "foregroundBundleID": foregroundBundleID]
        let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        FileHandle.standardOutput.write(data + Data([10]))
        exit(2)
    }
    var selection: ZCodeModelSelection?
    let monitor = ZCodeModelMonitor { value in selection = value }
    monitor.start()
    let deadline = Date().addingTimeInterval(4)
    while selection == nil, Date() < deadline {
        try await Task.sleep(nanoseconds: 50_000_000)
    }
    monitor.stop()
    var result: [String: Any] = ["available": selection != nil, "permissionRequired": false]
    result["foregroundBundleID"] = foregroundBundleID
    if let selection {
        result["providerName"] = selection.providerName
        result["modelID"] = selection.modelID
    }
    let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
    FileHandle.standardOutput.write(data + Data([10]))
    exit(selection == nil ? 3 : 0)
}

if arguments.contains("--zcode-once-json") {
    let store = ZCodeUsageStore()
    _ = await store.refreshLocal()
    let snapshot = arguments.contains("--no-remote")
        ? await store.cachedSnapshot()
        : await store.refreshRemote()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    FileHandle.standardOutput.write(try encoder.encode(snapshot))
    FileHandle.standardOutput.write(Data("\n".utf8))
    exit(0)
}

if arguments.contains("--rebuild-token-stats") {
    let stats = TokenStatsStore(
        codexHome: configuration.codexHome,
        cacheFile: configuration.tokenStatsCacheFile
    ).load(fullScan: true)
    let data = try JSONEncoder().encode(stats)
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data("\n".utf8))
    exit(0)
}

if arguments.contains("--once-json") {
    do {
        let store = UsageStore(configuration: configuration)
        let snapshot: UsageSnapshot
        if arguments.contains("--official-only") {
            guard !arguments.contains("--no-remote") else {
                fputs("CodexTouchBarHelper: --official-only requires a remote query\n", stderr)
                exit(2)
            }
            snapshot = try await store.resolveOfficialUsage()
        } else {
            snapshot = try await store.resolveUsage(
                allowRemote: !arguments.contains("--no-remote"),
                cacheMaxAge: arguments.contains("--no-remote") ? 60 : nil
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(snapshot)
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data("\n".utf8))
        exit(0)
    } catch {
        fputs("CodexTouchBarHelper: \(error.localizedDescription)\n", stderr)
        exit(2)
    }
}

private func printDiagnostic<T: Encodable>(_ value: T) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    FileHandle.standardOutput.write(try encoder.encode(value) + Data([10]))
}

private struct HarnessDiagnostic: Encodable {
    let title: String
    let health: PanelHealth
    let summaryRow1: String
    let summaryRow2: String
    let updatedAt: Int?
    let activeModel: String?
    let subscriptionPool: SubscriptionPool
    let subscriptionLabel: String
    let effort: String?
    let evidence: SignalEvidence?
    let menuBarQuotaText: String?
    let quotaSource: String?

    init(_ panel: TouchBarPanelModel, signal: ActiveModelSignal?, route: SubscriptionRoute,
         config: HarnessConfig, quotaSource: String?) {
        title = panel.title
        health = panel.health
        summaryRow1 = panel.summaryRow1
        summaryRow2 = panel.summaryRow2
        updatedAt = panel.updatedAt
        activeModel = signal?.modelID
        subscriptionPool = route.pool
        subscriptionLabel = route.subscriptionLabel
        effort = signal?.effort
        evidence = signal?.evidence
        let quota = panel.menuBarQuotaSummary(mode: config.menuBarQuotaMode)
        menuBarQuotaText = config.showMenuBarQuota ? quota?.text : nil
        self.quotaSource = quota == nil ? nil : quotaSource
    }

    private enum CodingKeys: String, CodingKey {
        case title, health, summaryRow1, summaryRow2, updatedAt, activeModel, subscriptionPool, subscriptionLabel
        case effort, evidence, menuBarQuotaText, quotaSource
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(title, forKey: .title)
        try container.encode(health, forKey: .health)
        try container.encode(summaryRow1, forKey: .summaryRow1)
        try container.encode(summaryRow2, forKey: .summaryRow2)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(activeModel, forKey: .activeModel)
        try container.encode(subscriptionPool, forKey: .subscriptionPool)
        try container.encode(subscriptionLabel, forKey: .subscriptionLabel)
        try container.encode(effort, forKey: .effort)
        try container.encode(evidence, forKey: .evidence)
        try container.encode(menuBarQuotaText, forKey: .menuBarQuotaText)
        try container.encode(quotaSource, forKey: .quotaSource)
    }
}

private struct HarnessDiagnostics: Encodable {
    let enabledHarnesses: [HarnessID]
    let refreshIntervalSeconds: TimeInterval
    let accessibilityTrusted: Bool
    let harnesses: [String: HarnessDiagnostic]
}

private func claudeDiagnostic(store: ClaudeUsageStore, maxPasses: Int) async -> ClaudeUsageSnapshot {
    var snapshot = await store.refreshLocal()
    for _ in 1..<maxPasses {
        guard await store.hasPendingWork else { break }
        snapshot = await store.refreshLocal()
    }
    return snapshot
}

private func withDiagnosticCache(_ names: [String], from source: URL,
                                 run: (URL) async throws -> Void) async throws {
    let files = FileManager.default
    let scratch = files.temporaryDirectory.appendingPathComponent("touchbar-diagnostics-" + UUID().uuidString)
    try files.createDirectory(at: scratch, withIntermediateDirectories: false,
                              attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: scratch) }
    // Let incremental stores reuse their progress while keeping writes in this private directory.
    for name in names {
        try? files.copyItem(at: source.appendingPathComponent(name), to: scratch.appendingPathComponent(name))
    }
    try await run(scratch)
}

if arguments.contains("--dsh-once-json") {
    try printDiagnostic(await DSHUsageStore().refreshLocal())
    exit(0)
}

let diagnosticsCache = configuration.codexHome.appendingPathComponent("touchbar-usage")

if arguments.contains("--opencode-once-json") {
    try await withDiagnosticCache(["opencode-stats-cache.json"], from: diagnosticsCache) { cache in
        let store = OpenCodeUsageStore(cacheDirectory: cache)
        let local = await store.refreshLocal()
        let snapshot = arguments.contains("--no-remote") ? local : await store.refreshRemote()
        try printDiagnostic(snapshot)
    }
    exit(0)
}

if arguments.contains("--claude-once-json") {
    try await withDiagnosticCache(["claude-stats-cache.json"], from: diagnosticsCache) { cache in
        let store = ClaudeUsageStore(cacheDirectory: cache)
        try printDiagnostic(await claudeDiagnostic(store: store, maxPasses: 64))
    }
    exit(0)
}

if arguments.contains("--antigravity-once-json") {
    try await withDiagnosticCache(["antigravity-stats-cache.json"], from: diagnosticsCache) { cache in
        let store = AntigravityUsageStore(cacheDirectory: cache)
        _ = await store.refreshLocal()
        for _ in 1..<64 {
            guard await store.hasPendingWork else { break }
            _ = await store.refreshLocal()
        }
        try printDiagnostic(await store.refreshNativeQuotas())
    }
    exit(0)
}

if arguments.contains("--harnesses-json") {
    let config = HarnessConfig.load()
    try await withDiagnosticCache(
        ["token-stats-cache.json", "opencode-stats-cache.json", "claude-stats-cache.json", "antigravity-stats-cache.json"],
        from: diagnosticsCache
    ) { cache in
        var readOnlyConfiguration = configuration
        readOnlyConfiguration.tokenStatsCacheFile = cache.appendingPathComponent("token-stats-cache.json")
        let codexStore = UsageStore(configuration: readOnlyConfiguration)
        let codex = cachedCodexUsage(from: codexStore, cacheFile: configuration.cacheFile)
            ?? codexStore.resolveLocalTokenUsage()
        let zcodeStore = ZCodeUsageStore()
        let zcode = await zcodeStore.cachedSnapshot()
        let dsh = await DSHUsageStore().refreshLocal()
        let opencode = await OpenCodeUsageStore(cacheDirectory: cache).refreshLocal()
        let claude = await claudeDiagnostic(store: ClaudeUsageStore(cacheDirectory: cache), maxPasses: 64)
        let agyStore = AntigravityUsageStore(cacheDirectory: cache)
        var antigravity = await agyStore.refreshLocal()
        for _ in 1..<64 {
            guard await agyStore.hasPendingWork else { break }
            antigravity = await agyStore.refreshLocal()
        }
        antigravity = await agyStore.refreshNativeQuotas()
        var zcodeSignal: ActiveModelSignal?
        if AXIsProcessTrusted(), NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "dev.zcode.app" {
            var delivered = false
            let monitor = ZCodeModelMonitor { selection in
                zcodeSignal = selection?.activeModelSignal()
                delivered = true
            }
            monitor.start()
            let deadline = Date().addingTimeInterval(1)
            while !delivered, Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
            monitor.stop()
        }
        if zcodeSignal == nil { zcodeSignal = await zcodeStore.dbSignal }
        let signals: [HarnessID: ActiveModelSignal] = [
            .codex: ActiveModelSignal.latestCodexSession(codexHome: configuration.codexHome),
            .zcode: zcodeSignal,
            .dsh: dsh.activeSignal,
            .opencode: opencode.activeSignal,
            .claude: claude.activeSignal,
            .antigravity: antigravity.activeSignal
        ].compactMapValues { $0 }
        let pools = SubscriptionPoolSnapshots(codex: codex, zcode: zcode, dsh: dsh, opencode: opencode,
                                              claude: claude, antigravity: antigravity)
        let panels = HarnessID.allCases.map { harness in
            let signal = signals[harness]
            let result = SubscriptionPanelComposer.compose(harness: harness, signal: signal, pools: pools,
                                                           codexHealthOverride: harness == .codex ? .stale : nil)
            let quotaSource: String?
            switch result.route.pool {
            case .codexOfficial: quotaSource = codex.source
            case .claudeOfficial: quotaSource = claude.quotaSource
            case .antigravityGemini, .antigravityThirdParty: quotaSource = antigravity.quotaSource
            case .opencodeGo, .commandCodeGOAT, .glmCodingPlan: quotaSource = result.route.pool.rawValue
            case .unknown, .payAsYouGo: quotaSource = nil
            }
            return (harness.rawValue, HarnessDiagnostic(result.model, signal: signal, route: result.route,
                                                         config: config, quotaSource: quotaSource))
        }
        try printDiagnostic(HarnessDiagnostics(
            enabledHarnesses: config.enabledHarnesses,
            refreshIntervalSeconds: config.refreshIntervalSeconds,
            accessibilityTrusted: AXIsProcessTrusted(),
            harnesses: Dictionary(uniqueKeysWithValues: panels)
        ))
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate(configuration: configuration)
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
