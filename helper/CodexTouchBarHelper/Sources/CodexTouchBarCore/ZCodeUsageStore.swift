import Foundation

public actor ZCodeUsageStore {
    private enum RemoteOutcome {
        case go(Result<ZCodeGoUsage, ZCodeClientError>)
        case glm(Result<ZCodeGLMUsage, ZCodeClientError>)
        case commandCode(Result<ZCodeCommandCodeUsage, ZCodeClientError>)
    }

    private let credentialReader: ZCodeCredentialReader
    let databaseURL: URL
    private let cacheFile: URL
    private let statsStore: ZCodeTokenStatsStore
    private let goClient: ZCodeGoUsageClient
    private let glmClient: ZCodeGLMQuotaClient
    private let commandCodeClient: ZCodeCommandCodeClient
    private var snapshot: ZCodeUsageSnapshot
    private var remoteInFlight = false
    private var selectedProvider: ZCodeProvider?
    private var goBackoff = QuotaBackoff()
    private var glmBackoff = QuotaBackoff()
    private var commandCodeBackoff = QuotaBackoff()

    public init(
        zcodeHome: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".zcode"),
        cacheDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/touchbar-usage"),
        fallbackAuthURL: URL? = nil
    ) {
        self.databaseURL = zcodeHome.appendingPathComponent("cli/db/db.sqlite")
        self.credentialReader = ZCodeCredentialReader(zcodeHome: zcodeHome, fallbackAuthURL: fallbackAuthURL)
        self.cacheFile = cacheDirectory.appendingPathComponent("zcode-usage-cache.json")
        self.statsStore = ZCodeTokenStatsStore(
            zcodeHome: zcodeHome,
            cacheFile: cacheDirectory.appendingPathComponent("zcode-stats-cache.json")
        )
        self.goClient = ZCodeGoUsageClient(zcodeHome: zcodeHome)
        self.glmClient = ZCodeGLMQuotaClient(zcodeHome: zcodeHome)
        self.commandCodeClient = ZCodeCommandCodeClient(zcodeHome: zcodeHome)
        self.snapshot = Self.loadSnapshot(from: self.cacheFile)
    }

    public func refreshLocal() async -> ZCodeUsageSnapshot {
        guard !Task.isCancelled else { return snapshot }
        let previous = snapshot
        let now = Date()
        let result = autoreleasepool { statsStore.refresh(now: now) }
        guard !Task.isCancelled else { return snapshot }

        snapshot.todayTokens = result.todayTokens
        snapshot.cumulativeTokens = result.cumulativeTokens
        snapshot.statsReady = result.statsReady
        if let selectedProvider {
            snapshot.provider = selectedProvider
        } else if let provider = result.provider {
            snapshot.provider = provider
        } else if result.statsReady, result.todayTokens == nil, result.cumulativeTokens == nil {
            snapshot.provider = .unknown
        }
        if let error = result.error {
            snapshot.errors["stats"] = error
        } else if result.invalidRecordCount > 0 {
            snapshot.errors["stats"] = "ignored \(result.invalidRecordCount) invalid records"
        } else {
            snapshot.errors.removeValue(forKey: "stats")
        }
        if snapshot != previous {
            snapshot.fetchedAt = Int(now.timeIntervalSince1970)
            persistSnapshot()
        }
        return snapshot
    }

    public func logsChanged(_ paths: [String]) { statsStore.logsChanged(paths) }
    public func selectProvider(_ provider: ZCodeProvider) -> ZCodeUsageSnapshot {
        selectedProvider = provider
        snapshot.provider = provider
        return snapshot
    }
    public func invalidateLocalDiscovery() { statsStore.invalidateDiscovery() }
    public func flushLocalStats() { statsStore.flush() }

    public func refreshRemote(force: Bool = false, includeAllProviders: Bool = false) async -> ZCodeUsageSnapshot {
        guard !Task.isCancelled, !remoteInFlight else { return snapshot }
        let now = Date()
        let credentials = credentialReader.discover()
        let all = includeAllProviders || selectedProvider == nil || selectedProvider == .unknown
        let shouldFetchGo = (all || selectedProvider == .go) && credentials.goKey != nil
            && goBackoff.canAttempt(at: now, force: force)
        let shouldFetchGLM = (all || selectedProvider == .glm) && credentials.glmKey != nil
            && glmBackoff.canAttempt(at: now, force: force)
        let shouldFetchCommandCode = (all || selectedProvider == .commandCode) && credentials.commandCodeKey != nil
            && commandCodeBackoff.canAttempt(at: now, force: force)
        let previous = snapshot
        if all || selectedProvider == .go, credentials.goKey == nil {
            goBackoff.recordSuccess()
            snapshot.goRolling = nil
            snapshot.goWeekly = nil
            snapshot.goMonthly = nil
            snapshot.errors["go"] = selectedProvider == .go ? ZCodeClientError.missingAPIKey.safeDescription : nil
        }
        if all || selectedProvider == .glm, credentials.glmKey == nil {
            glmBackoff.recordSuccess()
            snapshot.glmPrimary = nil
            snapshot.glmWeekly = nil
            snapshot.errors["glm"] = selectedProvider == .glm ? ZCodeClientError.missingAPIKey.safeDescription : nil
        }
        if all || selectedProvider == .commandCode, credentials.commandCodeKey == nil {
            snapshot.commandCodeRolling = nil
            snapshot.commandCodeWeekly = nil
            snapshot.commandCodeMonthly = nil
            snapshot.errors["commandCode"] = selectedProvider == .commandCode
                ? ZCodeClientError.missingAPIKey.safeDescription : nil
        }
        guard shouldFetchGo || shouldFetchGLM || shouldFetchCommandCode else {
            if snapshot != previous { persistSnapshot() }
            return snapshot
        }
        remoteInFlight = true
        defer { remoteInFlight = false }

        let goClient = self.goClient
        let glmClient = self.glmClient
        let commandCodeClient = self.commandCodeClient
        let outcomes = await withTaskGroup(of: RemoteOutcome.self, returning: [RemoteOutcome].self) { group in
            if shouldFetchCommandCode {
                group.addTask { .commandCode(await commandCodeClient.fetchResult(apiKey: credentials.commandCodeKey)) }
            }
            if shouldFetchGo {
                group.addTask {
                    .go(await goClient.fetchResult(apiKey: credentials.goKey))
                }
            }
            if shouldFetchGLM {
                group.addTask {
                    .glm(await glmClient.fetchResult(apiKey: credentials.glmKey))
                }
            }

            var values: [RemoteOutcome] = []
            while let value = await group.next() {
                values.append(value)
            }
            return values
        }

        guard !Task.isCancelled else { return snapshot }
        for outcome in outcomes {
            switch outcome {
            case .go(let result):
                applyGo(result, at: now)
            case .glm(let result):
                applyGLM(result, at: now)
            case .commandCode(let result):
                switch result {
                case .success(let usage):
                    commandCodeBackoff.recordSuccess()
                    snapshot.commandCodeRolling = usage.rolling
                    snapshot.commandCodeWeekly = usage.weekly
                    snapshot.commandCodeMonthly = usage.monthly
                    snapshot.errors.removeValue(forKey: "commandCode")
                case .failure(let error):
                    commandCodeBackoff.recordFailure(at: now)
                    snapshot.commandCodeRolling = nil
                    snapshot.commandCodeWeekly = nil
                    snapshot.commandCodeMonthly = nil
                    snapshot.errors["commandCode"] = error.safeDescription
                }
            }
        }
        guard !Task.isCancelled else { return snapshot }
        snapshot.fetchedAt = Int(now.timeIntervalSince1970)
        persistSnapshot()
        return snapshot
    }

    public func cachedSnapshot() -> ZCodeUsageSnapshot {
        snapshot
    }

    private func applyGo(_ result: Result<ZCodeGoUsage, ZCodeClientError>, at date: Date) {
        switch result {
        case .success(let usage):
            goBackoff.recordSuccess()
            snapshot.goRolling = usage.rolling
            snapshot.goWeekly = usage.weekly
            snapshot.goMonthly = usage.monthly
            snapshot.errors.removeValue(forKey: "go")
        case .failure(let error):
            goBackoff.recordFailure(at: date)
            snapshot.goRolling = nil
            snapshot.goWeekly = nil
            snapshot.goMonthly = nil
            snapshot.errors["go"] = error.safeDescription
        }
    }

    private func applyGLM(_ result: Result<ZCodeGLMUsage, ZCodeClientError>, at date: Date) {
        switch result {
        case .success(let usage):
            glmBackoff.recordSuccess()
            snapshot.glmPrimary = usage.primary
            snapshot.glmWeekly = usage.weekly
            snapshot.errors.removeValue(forKey: "glm")
        case .failure(let error):
            glmBackoff.recordFailure(at: date)
            snapshot.glmPrimary = nil
            snapshot.glmWeekly = nil
            snapshot.errors["glm"] = error.safeDescription
        }
    }

    private func persistSnapshot() {
        guard let data = try? JSONEncoder.zcodeEncoder.encode(snapshot) else { return }
        try? ZCodeAtomicFile.write(data, to: cacheFile)
    }

    private static func loadSnapshot(from url: URL) -> ZCodeUsageSnapshot {
        guard
            let data = try? Data(contentsOf: url),
            let snapshot = try? JSONDecoder().decode(ZCodeUsageSnapshot.self, from: data)
        else {
            return .placeholder
        }
        return snapshot
    }
}

struct QuotaBackoff {
    var failures = 0
    var nextAttemptAt: Date?

    func canAttempt(at date: Date, force: Bool) -> Bool {
        force || nextAttemptAt.map { date >= $0 } ?? true
    }

    mutating func recordFailure(at date: Date) {
        failures = min(failures + 1, 3)
        let delays: [TimeInterval] = [60, 120, 300]
        nextAttemptAt = date.addingTimeInterval(delays[failures - 1])
    }

    mutating func recordSuccess() {
        failures = 0
        nextAttemptAt = nil
    }
}
