import AppKit
import OSLog
import CodexTouchBarCore

// Keep synchronous session scans and app-server waits off the UI executor.
private actor CodexUsageLoader {
    let store: UsageStore
    init(configuration: UsageStoreConfiguration) { store = UsageStore(configuration: configuration) }
    func cached() throws -> UsageSnapshot { try store.resolveCachedUsage() }
    func local() -> UsageSnapshot { autoreleasepool { store.resolveLocalTokenUsage() } }
    func hasPendingStats() -> Bool { store.hasPendingTokenStats }
    func logsChanged(_ paths: [String], rescan: Bool) {
        store.logsChanged(paths)
        if rescan { store.invalidateLocalDiscovery() }
    }
    func invalidateDiscovery() { store.invalidateLocalDiscovery() }
    func flush() { store.flushLocalStats() }
    func remote(officialOnly: Bool) async throws -> UsageSnapshot {
        try Task.checkCancellation()
        if officialOnly { return try await store.resolveOfficialUsage() }
        return try await store.resolveUsage(allowRemote: true, cacheMaxAge: 0)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let codexLoader: CodexUsageLoader
    private let zcodeStore = ZCodeUsageStore()
    private let touchBarController = TouchBarController()
    private var frontmostMonitor: FrontmostAppMonitor?
    private lazy var modelMonitor = ZCodeModelMonitor { [weak self] selection in
        self?.handleModelSelection(selection)
    }
    private var frontmostTarget: ForegroundTarget = .none
    private var modelSelection: ZCodeModelSelection?
    private var zcodeProvider: ZCodeProvider = .unknown
    private var selectionTask: Task<Void, Never>?
    private var localTimer: Timer?
    private var remoteTimer: Timer?
    private var resetTimer: Timer?
    private var startup: DispatchWorkItem?
    private var statsContinuation: DispatchWorkItem?
    private var preloadTask: Task<Void, Never>?
    private var localTasks: [ForegroundTarget: Task<Void, Never>] = [:]
    private var remoteTasks: [ForegroundTarget: Task<Void, Never>] = [:]
    private var target: ForegroundTarget = .none
    private var generation = 0
    private var codexSnapshot: UsageSnapshot?
    private var lastOfficialSnapshot: UsageSnapshot?
    private var zcodeSnapshot = ZCodeUsageSnapshot.placeholder
    private var zcodeLoaded = false
    private var lastRemoteSuccess: [ForegroundTarget: Date] = [:]
    private var resetDeadline: Date?
    private var lastFailure: String?
    private let logger = Logger(subsystem: "com.local.codex-touchbar-helper", category: "refresh")
    private let codexLogRoot: URL
    private var logMonitor: LogChangeMonitor?
    private var logTask: Task<Void, Never>?
    private var pendingLogPaths: Set<String> = []
    private var pendingLogRescan = false
    private var pendingLocalRefresh: Set<ForegroundTarget> = []

    init(configuration: UsageStoreConfiguration) {
        codexLoader = CodexUsageLoader(configuration: configuration)
        codexLogRoot = configuration.codexHome.appendingPathComponent("sessions")
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.set(false, forKey: "DFRSystemModalShowsCloseBox")
        frontmostMonitor = FrontmostAppMonitor(targetNames: targetApplicationNames()) { [weak self] target in
            self?.handleFrontmostChange(target)
        }
        frontmostMonitor?.start()
        preloadTask = Task { [weak self] in
            guard let self else { return }
            let cached = try? await codexLoader.cached()
            guard !Task.isCancelled else { return }
            if codexSnapshot == nil, let cached {
                codexSnapshot = cached
                if ["app-server", "remote"].contains(cached.source) { lastOfficialSnapshot = cached }
                touchBarController.update(visibleCodexSnapshot(cached))
            }
            let cachedZCode = await zcodeStore.cachedSnapshot()
            guard !Task.isCancelled else { return }
            if !zcodeLoaded {
                zcodeSnapshot = selectedSnapshot(cachedZCode)
                touchBarController.update(zcodeSnapshot)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        modelMonitor.stop()
        selectionTask?.cancel()
        stopRefresh()
        preloadTask?.cancel()
        touchBarController.hideImmediately()
    }

    private func handleFrontmostChange(_ next: ForegroundTarget) {
        guard frontmostTarget != next else { return }
        let previous = frontmostTarget
        frontmostTarget = next
        if next == .zcode {
            modelSelection = nil
            zcodeProvider = .unknown
            zcodeSnapshot.provider = .unknown
            selectionTask?.cancel()
            selectionTask = Task { _ = await zcodeStore.selectProvider(.unknown) }
            handleTargetChange(.zcode)
            modelMonitor.start()
        } else {
            modelMonitor.stop()
            modelSelection = nil
            selectionTask?.cancel()
            touchBarController.setCodexTitle("Codex")
            handleTargetChange(next, force: previous == .zcode && next == .codex && target == .codex)
        }
    }

    private func handleModelSelection(_ selection: ZCodeModelSelection?) {
        guard frontmostTarget == .zcode, selection != modelSelection else { return }
        modelSelection = selection
        let route = selection?.quotaRoute() ?? .zcode(.unknown)
        let next = ForegroundTarget.quotaTarget(frontmost: frontmostTarget, selection: route)
        if case .zcode(let provider) = route { zcodeProvider = provider }
        else { zcodeProvider = .unknown }
        zcodeSnapshot.provider = zcodeProvider
        touchBarController.setCodexTitle(next == .codex ? "GPT" : "Codex")
        selectionTask?.cancel()
        let provider = zcodeProvider
        selectionTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            let snapshot = await zcodeStore.selectProvider(provider)
            guard !Task.isCancelled, frontmostTarget == .zcode, modelSelection == selection else { return }
            zcodeSnapshot = selectedSnapshot(snapshot)
            if target == .zcode { touchBarController.update(zcodeSnapshot) }
        }
        if next == target {
            if next == .zcode { touchBarController.update(zcodeSnapshot) }
        } else {
            handleTargetChange(next)
        }
    }

    private func selectedSnapshot(_ snapshot: ZCodeUsageSnapshot) -> ZCodeUsageSnapshot {
        var snapshot = snapshot
        snapshot.provider = zcodeProvider
        return snapshot
    }

    private func visibleCodexSnapshot(_ snapshot: UsageSnapshot) -> UsageSnapshot {
        if frontmostTarget == .zcode,
           (!(["app-server", "remote"].contains(snapshot.source)) ||
            (snapshot.primary?.resetsAt ?? 0) <= Int(Date().timeIntervalSince1970)) {
            return .placeholder
        }
        return snapshot
    }

    private func handleTargetChange(_ next: ForegroundTarget, force: Bool = false) {
        guard target != next || force else { return }
        stopRefresh()
        generation += 1
        target = next
        if next == .none {
            touchBarController.hideAnimated()
            return
        }
        if next == .codex { touchBarController.update(visibleCodexSnapshot(codexSnapshot ?? .placeholder)) }
        else { touchBarController.update(zcodeSnapshot) }
        touchBarController.show(for: next)
        scheduleStartup()
    }

    private func scheduleStartup() {
        startup?.cancel()
        statsContinuation?.cancel()
        let expected = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == expected, self.target != .none else { return }
            self.startRefresh()
        }
        startup = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func startRefresh() {
        let expected = generation
        localTimer?.invalidate()
        remoteTimer?.invalidate()
        let requested = target
        let usesLocalStats = requested != .codex || frontmostTarget != .zcode
        if usesLocalStats {
            let root = requested == .codex ? codexLogRoot : FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".zcode/cli/rollout")
            logMonitor = LogChangeMonitor(root: root) { [weak self] paths, rescan in
                self?.logsChanged(paths, rescan: rescan, for: requested, generation: expected)
            }
            Task {
                if requested == .codex { await codexLoader.invalidateDiscovery() }
                else { await zcodeStore.invalidateLocalDiscovery() }
                guard target == requested, generation == expected else { return }
                refreshLocal()
            }
            localTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == expected else { return }
                    self.refreshLocal()
                }
            }
            localTimer?.tolerance = 5
        }
        refreshRemote()
        remoteTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == expected else { return }
                self.refreshRemote()
            }
        }
        remoteTimer?.tolerance = 3
        configureResetTimer()
    }

    private func stopRefresh() {
        logMonitor?.stop()
        logMonitor = nil
        logTask?.cancel()
        logTask = nil
        pendingLogPaths.removeAll()
        pendingLogRescan = false
        pendingLocalRefresh.removeAll()
        let previous = target
        Task {
            if previous == .codex { await codexLoader.flush() }
            else if previous == .zcode { await zcodeStore.flushLocalStats() }
        }
        startup?.cancel()
        statsContinuation?.cancel()
        localTimer?.invalidate()
        remoteTimer?.invalidate()
        resetTimer?.invalidate()
        localTimer = nil
        remoteTimer = nil
        resetTimer = nil
        for task in localTasks.values { task.cancel() }
        for task in remoteTasks.values { task.cancel() }
        // Occupy task slots until cancellation has actually completed.
    }

    private func logsChanged(_ paths: [String], rescan: Bool, for requested: ForegroundTarget, generation expected: Int) {
        guard target == requested, generation == expected else { return }
        pendingLogPaths.formUnion(paths)
        pendingLogRescan = pendingLogRescan || rescan
        if pendingLogPaths.count > 128 {
            pendingLogPaths.removeAll()
            pendingLogRescan = true
        }
        guard logTask == nil else { return }
        logTask = Task { [weak self] in
            guard let self, !Task.isCancelled, target == requested, generation == expected else { return }
            defer { if generation == expected { logTask = nil } }
            while !Task.isCancelled, target == requested, generation == expected,
                  !pendingLogPaths.isEmpty || pendingLogRescan {
                let paths = Array(pendingLogPaths)
                let rescan = pendingLogRescan
                pendingLogPaths.removeAll()
                pendingLogRescan = false
                if requested == .codex {
                    await codexLoader.logsChanged(paths, rescan: rescan)
                } else {
                    await zcodeStore.logsChanged(paths)
                    if rescan { await zcodeStore.invalidateLocalDiscovery() }
                }
                guard !Task.isCancelled, target == requested, generation == expected else { return }
                if localTasks[requested] != nil { pendingLocalRefresh.insert(requested) }
                else { refreshLocal() }
            }
        }
    }

    private func refreshLocal() {
        let requestedTarget = target
        let expected = generation
        guard requestedTarget != .codex || frontmostTarget != .zcode else { return }
        guard requestedTarget != .none, localTasks[requestedTarget] == nil else { return }
        localTasks[requestedTarget] = Task { [weak self] in
            guard let self else { return }
            defer {
                localTasks[requestedTarget] = nil
                if target == requestedTarget,
                   generation != expected || pendingLocalRefresh.remove(requestedTarget) != nil { refreshLocal() }
            }
            if requestedTarget == .codex {
                let local = await codexLoader.local()
                let pending = await codexLoader.hasPendingStats()
                if !Task.isCancelled, target == requestedTarget, generation == expected, pending {
                    continueStats(for: requestedTarget, generation: expected)
                }
                guard !Task.isCancelled, target == requestedTarget, generation == expected,
                      let current = codexSnapshot else { return }
                let merged = current.mergingLocalTokenUsage(from: local)
                codexSnapshot = merged
                touchBarController.update(visibleCodexSnapshot(merged))
            } else {
                let snapshot = await zcodeStore.refreshLocal()
                guard !Task.isCancelled, target == requestedTarget, generation == expected else { return }
                zcodeLoaded = true
                zcodeSnapshot = selectedSnapshot(snapshot)
                touchBarController.update(zcodeSnapshot)
                if !snapshot.statsReady {
                    continueStats(for: requestedTarget, generation: expected)
                }
            }
        }
    }

    private func continueStats(for requested: ForegroundTarget, generation expected: Int) {
        statsContinuation?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.target == requested, self.generation == expected else { return }
            self.refreshLocal()
        }
        statsContinuation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func refreshRemote() {
        let requestedTarget = target
        let expected = generation
        guard requestedTarget != .none, remoteTasks[requestedTarget] == nil else { return }
        let officialOnly = frontmostTarget == .zcode && requestedTarget == .codex
        let needsOfficialSnapshot = officialOnly && !["app-server", "remote"].contains(codexSnapshot?.source ?? "")
        let interval: TimeInterval = requestedTarget == .codex && (resetDeadline ?? .distantPast) > Date() ? 8 : 30
        if !needsOfficialSnapshot, let last = lastRemoteSuccess[requestedTarget], Date().timeIntervalSince(last) < interval { return }
        let requestStarted = Date()
        remoteTasks[requestedTarget] = Task { [weak self] in
            guard let self else { return }
            defer {
                remoteTasks[requestedTarget] = nil
                if target == requestedTarget, generation != expected { refreshRemote() }
            }
            if requestedTarget == .zcode {
                let snapshot = await zcodeStore.refreshRemote()
                guard !Task.isCancelled, target == requestedTarget, generation == expected else { return }
                zcodeLoaded = true
                lastRemoteSuccess[requestedTarget] = requestStarted
                zcodeSnapshot = selectedSnapshot(snapshot)
                touchBarController.update(zcodeSnapshot)
                return
            }
            do {
                let snapshot = try await codexLoader.remote(officialOnly: officialOnly)
                guard !Task.isCancelled, target == requestedTarget, generation == expected else { return }
                guard ["app-server", "remote"].contains(snapshot.source) || codexSnapshot == nil else {
                    let description = snapshot.error ?? "official usage unavailable"
                    if lastFailure != description {
                        lastFailure = description
                        logger.error("Official refresh unavailable: \(description, privacy: .private)")
                    }
                    return
                }
                lastRemoteSuccess[requestedTarget] = requestStarted
                lastFailure = nil
                let previous = lastOfficialSnapshot
                let stable = previous?.stabilizingQuota(from: snapshot) ?? snapshot
                if let previous {
                    if stable.advancedPrimaryQuotaCycle(since: previous) { resetDeadline = nil }
                    else if snapshot.consumedResetCredit(since: previous) {
                        resetDeadline = Date().addingTimeInterval(180)
                    }
                }
                lastOfficialSnapshot = stable
                codexSnapshot = stable
                touchBarController.update(visibleCodexSnapshot(stable))
                configureResetTimer()
            } catch {
                if !Task.isCancelled, lastFailure != error.localizedDescription {
                    lastFailure = error.localizedDescription
                    logger.error("Remote refresh failed: \(error.localizedDescription, privacy: .private)")
                }
            }
        }
    }

    private func configureResetTimer() {
        resetTimer?.invalidate()
        resetTimer = nil
        guard target == .codex, let deadline = resetDeadline, deadline > Date() else { return }
        let expected = generation
        resetTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.target == .codex, self.generation == expected else { return }
                if (self.resetDeadline ?? .distantPast) <= Date() {
                    self.resetDeadline = nil
                    self.resetTimer?.invalidate()
                    self.resetTimer = nil
                } else { self.refreshRemote() }
            }
        }
        resetTimer?.tolerance = 1
    }

    private func targetApplicationNames() -> Set<String> {
        let raw = ProcessInfo.processInfo.environment["CODEX_TOUCHBAR_TARGET_APPS"] ?? "Codex,ChatGPT,com.openai.codex"
        return Set(raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
    }
}
