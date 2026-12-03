import AppKit
import ApplicationServices
import CodexTouchBarCore
import OSLog

func cachedCodexUsage(from store: UsageStore, cacheFile: URL) -> UsageSnapshot? {
    guard var snapshot = try? store.resolveCachedUsage() else { return nil }
    if let date = try? cacheFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
        snapshot.fetchedAt = Int(date.timeIntervalSince1970)
    }
    return snapshot
}

// Keep session scans and app-server waits off the UI executor.
private actor CodexUsageLoader {
    private let store: UsageStore
    private let cacheFile: URL
    private let codexHome: URL
    private var activeSignal: ActiveModelSignal?

    init(configuration: UsageStoreConfiguration) {
        store = UsageStore(configuration: configuration)
        cacheFile = configuration.cacheFile
        codexHome = configuration.codexHome
    }

    func cached() -> UsageSnapshot? { cachedCodexUsage(from: store, cacheFile: cacheFile) }

    func local(paths: [String], rescan: Bool, needsFallback: Bool) async -> (UsageSnapshot, UsageSnapshot?, Bool) {
        guard !Task.isCancelled else { return (.placeholder, nil, false) }
        store.logsChanged(paths)
        if rescan { store.invalidateLocalDiscovery() }
        let fallback = needsFallback ? try? await store.resolveUsage(
            allowRemote: false, cacheMaxAge: 0, writeCache: false
        ) : nil
        guard !Task.isCancelled else { return (.placeholder, nil, false) }
        let stats = autoreleasepool { store.resolveLocalTokenUsage() }
        return (stats, fallback, store.hasPendingTokenStats)
    }

    func signal(paths: [String], rescan: Bool) -> ActiveModelSignal? {
        if rescan || activeSignal == nil {
            activeSignal = ActiveModelSignal.latestCodexSession(codexHome: codexHome)
        } else if !paths.isEmpty,
                  let newest = ActiveModelSignal.latestCodexSession(codexHome: codexHome, changedPaths: paths),
                  (newest.observedAt ?? 0) >= (activeSignal?.observedAt ?? 0) {
            activeSignal = newest
        }
        return activeSignal
    }

    func remote() async throws -> UsageSnapshot {
        try Task.checkCancellation()
        return try await store.resolveOfficialUsage()
    }

    func flush() { store.flushLocalStats() }
}

struct ZCodeRouteObservation {
    private static let unknown = ZCodeQuotaRoute.zcode(.unknown)
    private(set) var route = Self.unknown
    private(set) var activeSignal: ActiveModelSignal?
    private(set) var isAwaitingSelection = true
    private(set) var isInGracePeriod = false

    mutating func receive(_ selection: ZCodeQuotaRoute?, signal: ActiveModelSignal? = nil) {
        if selection == nil, signal == nil, route != Self.unknown || activeSignal != nil {
            isInGracePeriod = true
            return
        }
        route = selection ?? Self.unknown
        activeSignal = signal
        isAwaitingSelection = false
        isInGracePeriod = false
    }

    mutating func expireGracePeriod() {
        guard isInGracePeriod else { return }
        route = Self.unknown
        activeSignal = nil
        isAwaitingSelection = false
        isInGracePeriod = false
    }

    mutating func stop() {
        isAwaitingSelection = true
        isInGracePeriod = false
    }

    func staleMessage(lockedOffscreen: Bool) -> String? {
        if lockedOffscreen { return "ZCode 不在前台，模型源可能已变化" }
        if isAwaitingSelection, route != Self.unknown || activeSignal != nil { return "正在确认 ZCode 模型源" }
        return nil
    }

    func panel(from snapshot: ZCodeUsageSnapshot, staleMessage: String?) -> TouchBarPanelModel {
        var snapshot = snapshot
        if case .zcode(let provider) = route { snapshot.provider = provider }
        if let staleMessage { snapshot.errors[snapshot.provider.rawValue] = staleMessage }
        return snapshot.toPanelModel(health: staleMessage == nil ? nil : .stale)
    }
}

@MainActor
final class HarnessCoordinator {
    private struct RemoteRequest {
        var force = false
        var includeAllProviders = false
    }

    private(set) var config: HarnessConfig
    private let touchBarController: TouchBarController
    private let menuBarController: MenuBarController
    private let codexLoader: CodexUsageLoader
    private let zcodeStore = ZCodeUsageStore()
    private let dshStore = DSHUsageStore()
    private let openCodeStore = OpenCodeUsageStore()
    private let claudeStore = ClaudeUsageStore()
    private let antigravityStore: AntigravityUsageStore
    private let antigravityLogRoot: URL
    private let codexLogRoot: URL
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private let logger = Logger(subsystem: "com.local.codex-touchbar-helper", category: "refresh")

    private lazy var frontmostMonitor = FrontmostAppMonitor(config: config) { [weak self] target in
        self?.frontmostChanged(target)
    }
    private lazy var modelMonitor = ZCodeModelMonitor { [weak self] selection in
        self?.selectionChanged(selection)
    }
    private var activeFrontmost: ForegroundTarget = .none
    private(set) var lockedHarness: HarnessID?
    private var requestedHarness: HarnessID? { lockedHarness ?? activeFrontmost.harnessID }
    private var isObservingZCode = false
    private var zcodeObservation = ZCodeRouteObservation()
    private var zcodeGraceTask: Task<Void, Never>?
    private var target: ForegroundTarget = .none
    private var remotePool: SubscriptionPool?
    private var remoteAttempts: [SubscriptionPool: Date] = [:]
    private var generation = 0
    private var startup: DispatchWorkItem?
    private var continuation: DispatchWorkItem?
    private var isRefreshing = false
    private var localTimer: Timer?
    private var remoteTimer: Timer?
    private var resetTimer: Timer?
    private var logMonitors: [LogChangeMonitor] = []

    private var localTasks: [ForegroundTarget: Task<Void, Never>] = [:]
    private var remoteTask: Task<Void, Never>?
    private var flushTasks: [ForegroundTarget: Task<Void, Never>] = [:]
    private var pendingLocal = false
    private var pendingRemote: RemoteRequest?
    private var pendingLogPaths: Set<String> = []
    private var pendingRescan = false

    private var panels: [HarnessID: TouchBarPanelModel] = [:]
    private var displayedModel: TouchBarPanelModel?
    private var codexSnapshot: UsageSnapshot?
    private var codexLocalStats: UsageSnapshot?
    private var lastOfficialSnapshot: UsageSnapshot?
    private var lastOfficialRefresh: Date?
    private var codexFailure: String?
    private var resetDeadline: Date?
    private var codexSignal: ActiveModelSignal?
    private var zcodeSnapshot: ZCodeUsageSnapshot?
    private var zcodeLocalSnapshot: ZCodeUsageSnapshot?
    private var zcodeDBSignal: ActiveModelSignal?
    private var zcodeQuotaTimes: [ZCodeProvider: Int] = [:]
    private var dshSnapshot: DSHUsageSnapshot?
    private var openCodeSnapshot: OpenCodeUsageSnapshot?
    private var claudeSnapshot: ClaudeUsageSnapshot?
    private var antigravitySnapshot = AntigravityUsageSnapshot()
    private var antigravityPreload: Task<Void, Never>?

    init(config: HarnessConfig, configuration: UsageStoreConfiguration,
         touchBarController: TouchBarController, menuBarController: MenuBarController) {
        self.config = config
        self.touchBarController = touchBarController
        self.menuBarController = menuBarController
        codexLoader = CodexUsageLoader(configuration: configuration)
        codexLogRoot = configuration.codexHome.appendingPathComponent("sessions")
        let brainRoot = home.appendingPathComponent(".gemini/antigravity/brain")
        antigravityLogRoot = brainRoot
        antigravityStore = AntigravityUsageStore(
            brainRoot: brainRoot, cacheDirectory: configuration.codexHome.appendingPathComponent("touchbar-usage")
        )
    }

    func start() {
        touchBarController.onToggleDetails = { [weak self] expanded in
            guard let self, expanded, self.target == .zcode else { return }
            self.refreshRemote(RemoteRequest(includeAllProviders: true))
        }
        menuBarController.start()
        updateMenuBar()
        if config.enabledHarnesses.contains(.antigravity) {
            antigravityPreload = Task { [weak self] in
                guard let self else { return }
                let cached = await self.antigravityStore.cachedSnapshot()
                guard !Task.isCancelled, self.antigravitySnapshot.fetchedAt == nil,
                      self.antigravitySnapshot.quotaUpdatedAt == nil else { return }
                self.antigravitySnapshot = cached
                self.panels[.antigravity] = cached.toPanelModel()
                if self.target == .antigravity { self.render() }
                else { self.updateMenuBar() }
            }
        }
        frontmostMonitor.start()
    }

    @discardableResult
    func stop() -> Task<Void, Never> {
        frontmostMonitor.stop()
        antigravityPreload?.cancel()
        antigravityPreload = nil
        stopObservingZCode()
        isObservingZCode = false
        stopRefresh()
        target = .none
        touchBarController.onToggleDetails = nil
        touchBarController.hideImmediately()
        menuBarController.stop()
        let flushes = Array(flushTasks.values)
        return Task {
            for flush in flushes { await flush.value }
        }
    }

    func selectLock(_ harness: HarnessID?) {
        if let harness, !config.enabledHarnesses.contains(harness) { return }
        lockedHarness = harness
        updateTarget()
    }

    func refreshNow() {
        guard target != .none else { return }
        if !isRefreshing {
            startup?.cancel()
            startRefresh(request: RemoteRequest(force: true))
        } else {
            refreshLocal(rescan: true)
            refreshRemote(RemoteRequest(force: true))
        }
    }

    public func setShowMenuBarQuota(_ show: Bool) {
        var next = config
        next.showMenuBarQuota = show
        saveMenuBarPreferences(next)
    }

    public func setMenuBarQuotaMode(_ mode: MenuBarQuotaMode) {
        var next = config
        next.menuBarQuotaMode = mode
        saveMenuBarPreferences(next)
    }

    private func saveMenuBarPreferences(_ next: HarnessConfig) {
        do {
            try next.save()
            config = next
            updateMenuBar()
        } catch {
            NSLog("AgentBar could not save Menu Bar quota preferences")
        }
    }

    func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    func openLogsFolder() {
        let url = home.appendingPathComponent(".codex/touchbar-usage")
        NSWorkspace.shared.open(url)
    }

    func quit() { NSApp.terminate(nil) }

    private func frontmostChanged(_ next: ForegroundTarget) {
        let alreadyShowingAntigravity = target == .antigravity
        activeFrontmost = next
        updateTarget()
        if alreadyShowingAntigravity, next == .antigravity, target == .antigravity {
            refreshLocal(rescan: true)
        }
    }

    private func updateTarget() {
        let requested = ForegroundTarget(harness: requestedHarness)
        let observe = requested == .zcode && activeFrontmost == .zcode
        if observe != isObservingZCode {
            isObservingZCode = observe
            if observe { modelMonitor.start() }
            else { stopObservingZCode() }
        }

        guard requested != target else {
            if requested == .zcode {
                render()
                if remotePool != SubscriptionRouter.resolve(activeSignal).pool { refreshRemote() }
            } else { updateMenuBar() }
            return
        }
        stopRefresh()
        target = requested
        if target == .none {
            displayedModel = nil
            touchBarController.hideAnimated()
            updateMenuBar()
            return
        }

        render(present: true)
        let expected = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == expected else { return }
            self.startRefresh()
        }
        startup = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func stopObservingZCode() {
        modelMonitor.stop()
        zcodeGraceTask?.cancel()
        zcodeGraceTask = nil
        zcodeObservation.stop()
    }

    private func selectionChanged(_ selection: ZCodeModelSelection?) {
        guard isObservingZCode else { return }
        let signal = selection?.activeModelSignal(observedAt: Int(Date().timeIntervalSince1970))
        let route: ZCodeQuotaRoute? = signal.map {
            switch SubscriptionRouter.resolve($0).pool {
            case .codexOfficial: return .codex
            case .opencodeGo: return .zcode(.go)
            case .glmCodingPlan: return .zcode(.glm)
            case .commandCodeGOAT: return .zcode(.commandCode)
            default: return .zcode(.unknown)
            }
        }
        zcodeObservation.receive(route, signal: signal)
        if zcodeObservation.isInGracePeriod {
            guard zcodeGraceTask == nil else { return }
            zcodeGraceTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled, let self else { return }
                self.zcodeGraceTask = nil
                self.zcodeObservation.expireGracePeriod()
                self.updateTarget()
            }
            return
        }
        zcodeGraceTask?.cancel()
        zcodeGraceTask = nil
        updateTarget()
    }

    private func startRefresh(request: RemoteRequest = RemoteRequest()) {
        isRefreshing = true
        startup = nil
        let expected = generation
        let roots: [(URL, Set<String>)]
        switch target {
        case .codex: roots = [(codexLogRoot, ["jsonl"])]
        case .zcode: roots = [
            (home.appendingPathComponent(".zcode/cli/rollout"), ["jsonl"]),
            (home.appendingPathComponent(".zcode/cli/db"), ["sqlite", "sqlite-wal"])
        ]
        case .dsh: roots = [
            (home.appendingPathComponent(".dsh/storages/cost-meter"), ["json"]),
            (home.appendingPathComponent(".dsh/profiles/desktop"), ["yml"]),
            (home.appendingPathComponent(".dsh/storages/dsh-opencode"), ["jsonl"])
        ]
        case .opencode: roots = [
            (home.appendingPathComponent(".local/state/opencode"), ["json"]),
            (home.appendingPathComponent(".local/share/opencode"), ["db", "db-wal"])
        ]
        case .claude: roots = [
            (home.appendingPathComponent(".claude/projects"), ["jsonl"]),
            (home.appendingPathComponent(".claude"), ["json"])
        ]
        case .antigravity: roots = [
            (antigravityLogRoot, ["jsonl"]),
            (antigravityLogRoot.deletingLastPathComponent(), ["db", "db-wal"])
        ]
        case .none: roots = []
        }
        logMonitors = roots.map { root, extensions in
            LogChangeMonitor(root: root, fileExtensions: extensions) { [weak self] paths, rescan in
                guard let self, self.generation == expected else { return }
                self.refreshLocal(paths: paths, rescan: rescan)
            }
        }
        let interval = target == .antigravity ? config.refreshIntervalSeconds : 60
        localTimer = scheduleTimer(interval: interval, generation: expected) { $0.refreshLocal() }
        remoteTimer = scheduleTimer(interval: config.refreshIntervalSeconds, generation: expected) { coordinator in
            if coordinator.remotePool == .codexOfficial, (coordinator.resetDeadline ?? .distantPast) > Date() { return }
            coordinator.refreshRemote()
        }
        refreshLocal(rescan: true)
        refreshRemote(request)
    }

    private func scheduleTimer(interval: TimeInterval, generation expected: Int,
                               action: @escaping @MainActor (HarnessCoordinator) -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == expected else { return }
                action(self)
            }
        }
        timer.tolerance = min(5, interval * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private func stopRefresh() {
        generation += 1
        isRefreshing = false
        startup?.cancel()
        startup = nil
        continuation?.cancel()
        continuation = nil
        localTimer?.invalidate()
        remoteTimer?.invalidate()
        resetTimer?.invalidate()
        localTimer = nil
        remoteTimer = nil
        resetTimer = nil
        logMonitors.forEach { $0.stop() }
        logMonitors.removeAll()
        remotePool = nil
        pendingLocal = false
        pendingRemote = nil
        pendingLogPaths.removeAll()
        pendingRescan = false

        let previous = target
        let local = localTasks[previous]
        local?.cancel()
        remoteTask?.cancel()
        // Keep the generation's slots occupied until cancellation has completed.
        guard previous != .none, previous != .dsh else { return }
        let precedingFlush = flushTasks[previous]
        let stoppedGeneration = generation
        flushTasks[previous] = Task { [weak self] in
            await precedingFlush?.value
            await local?.value
            guard let self else { return }
            switch previous {
            case .codex: await self.codexLoader.flush()
            case .zcode: await self.zcodeStore.flushLocalStats()
            case .opencode: await self.openCodeStore.flushLocalStats()
            case .claude: await self.claudeStore.flushLocalStats()
            case .antigravity: await self.antigravityStore.flushLocalStats()
            case .dsh, .none: break
            }
            if self.generation == stoppedGeneration { self.flushTasks[previous] = nil }
        }
    }

    private func refreshLocal(paths: [String] = [], rescan: Bool = false) {
        guard isRefreshing else { return }
        pendingLocal = true
        pendingLogPaths.formUnion(paths)
        pendingRescan = pendingRescan || rescan
        if pendingLogPaths.count > 128 {
            pendingLogPaths.removeAll()
            pendingRescan = true
        }
        drainLocal()
    }

    private func drainLocal() {
        let requested = target
        let expected = generation
        guard pendingLocal, localTasks[requested] == nil,
              requested != .zcode || remoteTask == nil else { return }
        let paths = Array(pendingLogPaths)
        let rescan = pendingRescan
        pendingLocal = false
        pendingLogPaths.removeAll()
        pendingRescan = false
        let flush = flushTasks[requested]
        localTasks[requested] = Task { [weak self] in
            guard let self else { return }
            defer {
                self.localTasks[requested] = nil
                self.drainRemote()
                self.drainLocal()
            }
            await flush?.value
            guard self.isCurrent(expected) else { return }
            await self.loadLocal(requested, paths: paths, rescan: rescan, generation: expected)
        }
    }

    private func loadLocal(_ requested: ForegroundTarget, paths: [String], rescan: Bool, generation expected: Int) async {
        var hasMore = false
        switch requested {
        case .codex:
            let signal = await codexLoader.signal(paths: paths, rescan: rescan)
            guard isCurrent(expected) else { return }
            codexSignal = signal
            if codexSnapshot == nil {
                let cached = await codexLoader.cached()
                guard isCurrent(expected) else { return }
                acceptCachedCodex(cached)
                if cached != nil { render() }
            }
            let needsFallback = lastOfficialSnapshot == nil
            let (stats, fallback, pending) = await codexLoader.local(
                paths: paths, rescan: rescan, needsFallback: needsFallback
            )
            guard isCurrent(expected) else { return }
            codexLocalStats = stats
            if lastOfficialSnapshot == nil, let fallback { codexSnapshot = fallback }
            if codexSnapshot == nil || codexSnapshot?.source == "local" { codexSnapshot = stats }
            hasMore = pending
        case .zcode:
            if zcodeSnapshot == nil {
                let cached = await zcodeStore.cachedSnapshot()
                guard isCurrent(expected) else { return }
                seedZCodeQuotas(cached)
            }
            if rescan { await zcodeStore.invalidateLocalDiscovery() }
            if !paths.isEmpty { await zcodeStore.logsChanged(paths) }
            guard isCurrent(expected) else { return }
            let snapshot = await zcodeStore.refreshLocal()
            let dbSignal = await zcodeStore.dbSignal
            guard isCurrent(expected) else { return }
            zcodeDBSignal = dbSignal
            zcodeLocalSnapshot = snapshot
            hasMore = !snapshot.statsReady
        case .dsh:
            if rescan || paths.contains(where: { $0.hasSuffix("/ledger.json") }) {
                await dshStore.invalidateDiscovery()
            }
            guard isCurrent(expected) else { return }
            let snapshot = await dshStore.refreshLocal()
            guard isCurrent(expected) else { return }
            dshSnapshot = snapshot
        case .opencode:
            let snapshot = await openCodeStore.refreshLocal()
            guard isCurrent(expected) else { return }
            var local = snapshot
            if let quota = openCodeSnapshot {
                local.goRolling = quota.goRolling
                local.goWeekly = quota.goWeekly
                local.goMonthly = quota.goMonthly
                local.goSampledAt = quota.goSampledAt
                local.remoteError = quota.remoteError
            }
            openCodeSnapshot = local
        case .claude:
            if rescan { await claudeStore.invalidateDiscovery() }
            if !paths.isEmpty { await claudeStore.logsChanged(paths) }
            guard isCurrent(expected) else { return }
            let snapshot = await claudeStore.refreshLocal()
            hasMore = await claudeStore.hasPendingWork
            guard isCurrent(expected) else { return }
            claudeSnapshot = snapshot
        case .antigravity:
            if rescan { await antigravityStore.invalidateDiscovery() }
            if !paths.isEmpty { await antigravityStore.logsChanged(paths) }
            guard isCurrent(expected) else { return }
            let snapshot = await antigravityStore.refreshLocal()
            hasMore = await antigravityStore.hasPendingWork
            guard isCurrent(expected) else { return }
            antigravitySnapshot = snapshot
        case .none: return
        }

        if SubscriptionRouter.resolve(activeSignal).pool == .codexOfficial,
           lastOfficialSnapshot == nil, requested != .codex {
            let cached = await codexLoader.cached()
            guard isCurrent(expected) else { return }
            acceptCachedCodex(cached)
        }
        render()
        let resolvedPool = SubscriptionRouter.resolve(activeSignal).pool
        if target != .antigravity, resolvedPool != remotePool {
            if resolvedPool == .unknown || resolvedPool == .payAsYouGo {
                switchRemotePool(to: resolvedPool)
            } else {
                // A model switch can revisit a pool before its polling interval elapses.
                remoteAttempts[resolvedPool] = nil
                refreshRemote()
            }
        }
        continuation?.cancel()
        if hasMore {
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.generation == expected else { return }
                self.refreshLocal()
            }
            continuation = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }
    }

    private var activeSignal: ActiveModelSignal? {
        switch target {
        case .codex: return codexSignal ?? ActiveModelSignal(harness: .codex, source: "codex-session")
        case .zcode:
            if AXIsProcessTrusted(), let selection = zcodeObservation.activeSignal,
               !zcodeObservation.isAwaitingSelection || isObservingZCode {
                return selection
            }
            return zcodeDBSignal
        case .dsh: return dshSnapshot?.activeSignal
        case .opencode: return openCodeSnapshot?.activeSignal
        case .claude: return claudeSnapshot?.activeSignal
        case .antigravity:
            return antigravitySnapshot.activeSignal ?? ActiveModelSignal(harness: .antigravity, source: "agy-transcript")
        case .none: return nil
        }
    }

    private func switchRemotePool(to pool: SubscriptionPool) {
        guard remotePool != pool else { return }
        remoteTask?.cancel()
        pendingRemote = nil
        remotePool = pool
        configureResetTimer()
    }

    private func refreshRemote(_ request: RemoteRequest = RemoteRequest()) {
        guard isRefreshing else { return }
        let pool = SubscriptionRouter.resolve(activeSignal).pool
        switchRemotePool(to: pool)
        guard pool != .unknown, pool != .payAsYouGo, pool != .claudeOfficial else { return }
        var pending = pendingRemote ?? RemoteRequest()
        pending.force = pending.force || request.force
        pending.includeAllProviders = pending.includeAllProviders || request.includeAllProviders
        pendingRemote = pending
        drainRemote()
    }

    private func drainRemote() {
        let requested = target
        let expected = generation
        guard isRefreshing, let pool = remotePool, let request = pendingRemote,
              remoteTask == nil, requested != .zcode || localTasks[requested] == nil else { return }
        pendingRemote = nil
        let now = Date()
        let interval: TimeInterval = pool == .codexOfficial && (resetDeadline ?? .distantPast) > now
            ? 8 : config.refreshIntervalSeconds
        if !request.force, !request.includeAllProviders, let last = remoteAttempts[pool],
           now.timeIntervalSince(last) < interval - 0.1 { return }
        remoteAttempts[pool] = now
        remoteTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.remoteTask = nil
                if Task.isCancelled { self.remoteAttempts[pool] = nil }
                self.drainLocal()
                self.drainRemote()
            }
            guard self.isCurrent(expected) else { return }
            switch pool {
            case .codexOfficial:
                await self.loadCodexRemote(generation: expected)
            case .opencodeGo, .commandCodeGOAT:
                if self.zcodeSnapshot == nil {
                    let cached = await self.zcodeStore.cachedSnapshot()
                    guard self.isCurrent(expected) else { return }
                    self.seedZCodeQuotas(cached)
                }
                if requested != .dsh {
                    let dsh = await self.dshStore.refreshLocal()
                    guard self.isCurrent(expected) else { return }
                    self.dshSnapshot = dsh
                    self.render()
                }
                if pool == .opencodeGo, requested != .zcode {
                    let snapshot = await self.openCodeStore.refreshRemote(force: request.force)
                    guard self.isCurrent(expected) else { return }
                    self.publishOpenCodeQuota(snapshot)
                    self.render()
                    if snapshot.remoteError == nil,
                       SubscriptionPanelComposer.hasCompleteGoQuota(rolling: snapshot.goRolling, weekly: snapshot.goWeekly,
                                                                  monthly: snapshot.goMonthly) {
                        return
                    }
                }
                await self.refreshZCode(pool == .opencodeGo ? .go : .commandCode, request: request, generation: expected)
                if pool == .opencodeGo, requested == .zcode, self.isCurrent(expected),
                   self.zcodeSnapshot?.errors["go"] != nil || !SubscriptionPanelComposer.hasCompleteGoQuota(
                       rolling: self.zcodeSnapshot?.goRolling, weekly: self.zcodeSnapshot?.goWeekly,
                       monthly: self.zcodeSnapshot?.goMonthly) {
                    let snapshot = await self.openCodeStore.refreshRemote(force: request.force)
                    guard self.isCurrent(expected) else { return }
                    self.publishOpenCodeQuota(snapshot)
                    self.render()
                }
            case .glmCodingPlan:
                await self.refreshZCode(.glm, request: request, generation: expected)
            case .antigravityGemini, .antigravityThirdParty:
                let snapshot = await self.antigravityStore.refreshNativeQuotas()
                guard self.isCurrent(expected) else { return }
                self.antigravitySnapshot = snapshot
                self.render()
            case .unknown, .payAsYouGo, .claudeOfficial: break
            }
        }
    }

    private func publishOpenCodeQuota(_ quota: OpenCodeUsageSnapshot) {
        var snapshot = openCodeSnapshot ?? quota
        snapshot.goRolling = quota.goRolling
        snapshot.goWeekly = quota.goWeekly
        snapshot.goMonthly = quota.goMonthly
        snapshot.goSampledAt = quota.goSampledAt
        snapshot.remoteError = quota.remoteError
        openCodeSnapshot = snapshot
    }

    private func refreshZCode(_ provider: ZCodeProvider, request: RemoteRequest, generation expected: Int) async {
        let previous = await zcodeStore.selectProvider(provider)
        guard isCurrent(expected) else { return }
        if zcodeSnapshot == nil { seedZCodeQuotas(previous) }
        let snapshot = await zcodeStore.refreshRemote(force: request.force, includeAllProviders: request.includeAllProviders)
        guard isCurrent(expected) else { return }
        let providers: [ZCodeProvider] = request.includeAllProviders ? [.go, .glm, .commandCode] : [provider]
        // Failed or unavailable providers clear their windows in ZCodeUsageStore.
        for provider in providers {
            let hasWindows: Bool
            switch provider {
            case .go:
                hasWindows = snapshot.goRolling != nil || snapshot.goWeekly != nil || snapshot.goMonthly != nil
            case .glm:
                hasWindows = snapshot.glmPrimary != nil || snapshot.glmWeekly != nil
            case .commandCode:
                hasWindows = snapshot.commandCodeRolling != nil || snapshot.commandCodeWeekly != nil || snapshot.commandCodeMonthly != nil
            case .unknown: hasWindows = false
            }
            if hasWindows { zcodeQuotaTimes[provider] = snapshot.fetchedAt }
        }
        zcodeSnapshot = snapshot
        render()
    }

    private func seedZCodeQuotas(_ snapshot: ZCodeUsageSnapshot) {
        zcodeSnapshot = snapshot
        for provider in [ZCodeProvider.go, .glm, .commandCode] {
            zcodeQuotaTimes[provider] = snapshot.fetchedAt
        }
    }

    private func loadCodexRemote(generation expected: Int) async {
        if lastOfficialSnapshot == nil {
            let cached = await codexLoader.cached()
            guard isCurrent(expected) else { return }
            acceptCachedCodex(cached)
            render()
        }
        do {
            let snapshot = try await codexLoader.remote()
            guard isCurrent(expected) else { return }
            let previous = lastOfficialSnapshot
            let stable = previous?.stabilizingQuota(from: snapshot) ?? snapshot
            if let previous {
                if stable.advancedPrimaryQuotaCycle(since: previous) { resetDeadline = nil }
                else if snapshot.consumedResetCredit(since: previous), resetDeadline == nil {
                    resetDeadline = Date().addingTimeInterval(180)
                }
            }
            lastOfficialSnapshot = stable
            codexSnapshot = stable
            lastOfficialRefresh = Date()
            codexFailure = nil
        } catch {
            guard isCurrent(expected) else { return }
            let message = error.localizedDescription
            if codexFailure != message {
                logger.error("Official refresh failed: \(message, privacy: .private)")
            }
            codexFailure = message
        }
        configureResetTimer()
        render()
    }

    private func acceptCachedCodex(_ cached: UsageSnapshot?) {
        guard let cached else { return }
        if ["app-server", "remote"].contains(cached.source) {
            if lastOfficialSnapshot == nil { lastOfficialSnapshot = cached }
        } else if target == .codex, codexSnapshot == nil {
            codexSnapshot = cached
        }
    }

    private func configureResetTimer() {
        guard remotePool == .codexOfficial, let deadline = resetDeadline, deadline > Date() else {
            if let deadline = resetDeadline, deadline <= Date() { resetDeadline = nil }
            resetTimer?.invalidate()
            resetTimer = nil
            return
        }
        guard resetTimer == nil else { return }
        resetTimer = scheduleTimer(interval: 8, generation: generation) { coordinator in
            if (coordinator.resetDeadline ?? .distantPast) <= Date() { coordinator.configureResetTimer() }
            else { coordinator.refreshRemote() }
        }
    }

    private func isCurrent(_ expected: Int) -> Bool {
        !Task.isCancelled && generation == expected
    }

    private func render(present: Bool = false) {
        guard let harness = target.harnessID else { return }
        let now = Date()
        let official = lastOfficialSnapshot
        let unexpired = (official?.primary?.resetsAt ?? 0) > Int(now.timeIntervalSince1970)
        var codex = official
        var status: String?
        var health: PanelHealth?
        if harness == .codex {
            codex = official ?? codexSnapshot
            if let local = codexLocalStats { codex = codex?.mergingLocalTokenUsage(from: local) ?? local }
            if let failure = codexFailure {
                status = failure
                health = codex == nil ? .error : .stale
            } else if official != nil && (!unexpired || lastOfficialRefresh == nil ||
                        now.timeIntervalSince(lastOfficialRefresh ?? .distantPast) > config.refreshIntervalSeconds * 2) {
                status = "Official quota is stale"
                health = .stale
            } else if codex != nil && official == nil {
                status = "Showing local usage until official quota is available"
                health = .stale
            }
        } else if harness == .zcode, activeSignal?.evidence != .recentRequest {
            status = zcodeObservation.staleMessage(lockedOffscreen: lockedHarness == .zcode && activeFrontmost != .zcode)
            if status != nil { health = .stale }
        }
        var zcode = zcodeSnapshot
        let quotaTime: Int?
        switch SubscriptionRouter.resolve(activeSignal).pool {
        case .opencodeGo: quotaTime = zcodeQuotaTimes[.go]
        case .glmCodingPlan: quotaTime = zcodeQuotaTimes[.glm]
        case .commandCodeGOAT: quotaTime = zcodeQuotaTimes[.commandCode]
        default: quotaTime = nil
        }
        if let quotaTime { zcode?.fetchedAt = quotaTime }
        if let local = zcodeLocalSnapshot {
            zcode?.todayTokens = local.todayTokens
            zcode?.cumulativeTokens = local.cumulativeTokens
            zcode?.statsReady = local.statsReady
            zcode?.errors["stats"] = local.errors["stats"]
        }
        let pools = SubscriptionPoolSnapshots(codex: codex, zcode: zcode, dsh: dshSnapshot,
                                              opencode: openCodeSnapshot, claude: claudeSnapshot,
                                              antigravity: antigravitySnapshot)
        let next = SubscriptionPanelComposer.compose(harness: harness, signal: activeSignal, pools: pools,
                                                     codexHealthOverride: health, codexStatusOverride: status,
                                                     now: Int(now.timeIntervalSince1970))
        let model = next.model
        panels[harness] = model
        // The menu uses the title as its summary heading.
        displayedModel = model.subtitleTag.map { tag in
            TouchBarPanelModel(harness: model.harness, title: model.title + " · " + tag, accent: model.accent,
                              row1: model.row1, row2: model.row2, summaryRow1: model.summaryRow1,
                              summaryRow2: model.summaryRow2, details: model.details,
                              detailSummary1: model.detailSummary1, detailSummary2: model.detailSummary2,
                              health: model.health, statusMessage: model.statusMessage, updatedAt: model.updatedAt,
                              effortBadge: model.effortBadge, evidenceLabel: model.evidenceLabel)
        } ?? model
        if present { touchBarController.show(model: model, target: target) }
        else { touchBarController.update(model: model) }
        updateMenuBar()
    }

    private func updateMenuBar() {
        let entries = Dictionary(uniqueKeysWithValues: HarnessID.allCases.map { harness in
            let panel = panels[harness]
            let enabled = config.enabledHarnesses.contains(harness)
            return (harness, MenuBarHarnessEntry(
                health: panel?.health ?? (enabled ? .loading : .stale),
                detail: panel?.statusMessage ?? (enabled ? nil : "Disabled in configuration"),
                updatedAt: panel?.updatedAt
            ))
        })
        menuBarController.update(status: MenuBarStatus(
            activeFrontmost: activeFrontmost.harnessID, lockedHarness: lockedHarness,
            displayedModel: displayedModel, accessibilityTrusted: AXIsProcessTrusted(), harnessHealth: entries,
            showMenuBarQuota: config.showMenuBarQuota, menuBarQuotaMode: config.menuBarQuotaMode
        ))
    }
}
