import Foundation
import SQLite3

public enum SubscriptionPool: String, Codable, CaseIterable, Equatable, Hashable {
    case codexOfficial
    case claudeOfficial
    case antigravityGemini
    case antigravityThirdParty
    case opencodeGo
    case glmCodingPlan
    case commandCodeGOAT
    case payAsYouGo
    case unknown
}

public enum SignalEvidence: String, Codable, Equatable {
    case liveUI
    case configured
    case recentRequest
    case sessionHistory

    var label: String {
        switch self {
        case .liveUI: return "实时选择"
        case .configured: return "配置"
        case .recentRequest: return "最近请求"
        case .sessionHistory: return "会话历史"
        }
    }
}

public struct ActiveModelSignal: Codable, Equatable {
    public let harness: HarnessID
    public let providerID: String?
    public let modelID: String?
    public let baseURLHost: String?
    public let source: String
    public let observedAt: Int?
    public let evidence: SignalEvidence
    public let effort: String?
    public let speedMode: String?

    public init(harness: HarnessID, providerID: String? = nil, modelID: String? = nil,
                baseURLHost: String? = nil, source: String, observedAt: Int? = nil,
                evidence: SignalEvidence = .recentRequest, effort: String? = nil, speedMode: String? = nil) {
        self.harness = harness
        self.providerID = providerID
        self.modelID = modelID
        self.baseURLHost = baseURLHost
        self.source = source
        self.observedAt = observedAt
        self.evidence = source == "opencode-state" ? .configured : evidence
        self.effort = Self.normalizedEffort(effort)
        self.speedMode = speedMode?.lowercased() == "fast" ? "fast" : nil
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(harness: try values.decode(HarnessID.self, forKey: .harness),
                  providerID: try values.decodeIfPresent(String.self, forKey: .providerID),
                  modelID: try values.decodeIfPresent(String.self, forKey: .modelID),
                  baseURLHost: try values.decodeIfPresent(String.self, forKey: .baseURLHost),
                  source: try values.decode(String.self, forKey: .source),
                  observedAt: try values.decodeIfPresent(Int.self, forKey: .observedAt),
                  evidence: try values.decodeIfPresent(SignalEvidence.self, forKey: .evidence) ?? .recentRequest,
                  effort: try values.decodeIfPresent(String.self, forKey: .effort),
                  speedMode: try values.decodeIfPresent(String.self, forKey: .speedMode))
    }

    static func normalizedEffort(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              ["low", "medium", "high", "xhigh", "max", "ultra"].contains(value) else { return nil }
        return value
    }

    // Logs and settings can contain arbitrary strings. Surface identifiers only.
    static func identifier(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.utf8.count <= 160,
              value.utf8.allSatisfy({ identifierBytes.contains($0) }),
              !value.contains("://") else { return nil }
        return value
    }


    /// Read Codex's most recently updated session log without reading its auth configuration.
    public static func latestCodexSession(codexHome: URL, changedPaths: [String] = []) -> ActiveModelSignal? {
        let root = codexHome.appendingPathComponent("sessions").standardizedFileURL
        let changed = changedPaths.map { URL(fileURLWithPath: $0).standardizedFileURL }
            .filter { $0.path.hasPrefix(root.path + "/") && $0.pathExtension == "jsonl" }
        let candidates = changedPaths.isEmpty ? jsonlFiles(under: root) : changed
        guard let url = candidates.max(by: { modificationDate(for: $0) < modificationDate(for: $1) }),
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 262_144)) ?? Data()
        let first = head.firstIndex(of: 10).flatMap { end in
            try? JSONSerialization.jsonObject(with: Data(head.prefix(upTo: end))) as? JSONObject
        }
        let metadata = first?["payload"] as? JSONObject
        let provider = identifier(stringValue(metadata?["model_provider"]))
        let limit: UInt64 = 2 * 1_024 * 1_024
        var recent: CodexSelection?
        if let size = try? handle.seekToEnd(), (try? handle.seek(toOffset: size > limit ? size - limit : 0)) != nil,
           let tail = try? handle.read(upToCount: Int(limit)) {
            recent = recentCodexSelection(in: tail)
        }
        let headSelection = recentCodexSelection(in: head)
        let model = recent?.model ?? headSelection?.model ?? identifier(stringValue(metadata?["model"]))
        guard model != nil || provider != nil else { return nil }
        return ActiveModelSignal(harness: .codex, providerID: provider, modelID: model, source: "codex-session",
                                 observedAt: Int(modificationDate(for: url).timeIntervalSince1970),
                                 evidence: .sessionHistory, effort: recent?.effort ?? headSelection?.effort,
                                 speedMode: recent?.tier ?? headSelection?.tier)
    }

    private struct CodexSelection {
        var model: String?
        var effort: String?
        var tier: String?
        var hasTurn = false
    }

    private static func recentCodexSelection(in data: Data) -> CodexSelection? {
        let markers = ["turn_context", "thread_settings_applied"].map { Data($0.utf8) }
        var selection = CodexSelection()
        for line in data.split(separator: 10).reversed() where markers.contains(where: { line.range(of: $0) != nil }) {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line)) as? JSONObject,
                  let payload = event["payload"] as? JSONObject else { continue }
            let isTurn = event["type"] as? String == "turn_context"
            if isTurn && selection.hasTurn { break }
            guard isTurn || event["type"] as? String == "thread_settings_applied"
                    || (event["type"] as? String == "event_msg" && payload["type"] as? String == "thread_settings_applied")
            else { continue }
            let context = payload["settings"] as? JSONObject ?? payload
            let collaboration = context["collaboration_mode"] as? JSONObject
            let settings = collaboration?["settings"] as? JSONObject
            selection.model = selection.model ?? identifier(stringValue(context["model"]))
            selection.effort = selection.effort ?? normalizedEffort(stringValue(context["effort"])
                ?? stringValue(context["reasoning_effort"]) ?? stringValue(settings?["reasoning_effort"]))
            selection.tier = selection.tier ?? stringValue(context["service_tier"])
            selection.hasTurn = selection.hasTurn || isTurn
        }
        return selection
    }

    private static let identifierBytes = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:/+".utf8)

    static func newest(_ signals: ActiveModelSignal?...) -> ActiveModelSignal? {
        signals.compactMap { $0 }.max { ($0.observedAt ?? 0) < ($1.observedAt ?? 0) }
    }
}

public struct SubscriptionRoute: Codable, Equatable {
    public let pool: SubscriptionPool
    public let accent: HarnessAccent
    public let subscriptionTag: String?
    public let subscriptionLabel: String
    public let modelDisplay: String?
}

public enum SubscriptionRouter {
    public static func resolve(_ signal: ActiveModelSignal?) -> SubscriptionRoute {
        resolve(signal, harness: signal?.harness)
    }

    fileprivate static func resolve(_ signal: ActiveModelSignal?, harness: HarnessID?) -> SubscriptionRoute {
        let model = signal?.modelID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerModel = model?.lowercased() ?? ""
        let provider = normalizedProviderName(signal?.providerID ?? "")
        let host = signal?.baseURLHost?.lowercased()
        let apiHost = host.map {
            ["api.deepseek.com", "openrouter.ai", "api.siliconflow.cn", "api.anthropic.com"].contains($0)
        } ?? false
        let isGemini = lowerModel.contains("gemini")

        func route(_ pool: SubscriptionPool, _ accent: HarnessAccent, _ tag: String?, _ label: String) -> SubscriptionRoute {
            SubscriptionRoute(pool: pool, accent: accent, subscriptionTag: tag, subscriptionLabel: label,
                              modelDisplay: lowerModel.isEmpty ? nil : UsageFormatting.shortModelName(model))
        }

        if harness == .claude, host == nil || host == "api.anthropic.com" || host == "claude.ai" {
            return route(.claudeOfficial, .claudeTerracotta, nil, "Claude 官方")
        }
        if harness == .codex { return route(.codexOfficial, .codexLime, nil, "Codex 官方") }
        if harness == .antigravity {
            if isGemini || (harness == .antigravity && lowerModel.isEmpty) {
                return route(.antigravityGemini, .antigravityIndigo, lowerModel.isEmpty ? nil : "Gem", "Antigravity Gemini")
            }
            return route(.antigravityThirdParty, .goatViolet, "3P", "Antigravity 3P")
        }
        if host == "opencode.ai" || provider.contains("opencodego") || provider == "go" {
            return route(.opencodeGo, .goTeal, "Go", "OpenCode Go")
        }
        if host == "open.bigmodel.cn" || ["builtinbigmodelcodingplan", "bigmodelcodingplan", "glm", "zai"].contains(provider) {
            return route(.glmCodingPlan, .zcodeCyan, "GLM", "GLM 套餐")
        }
        if host == "api.commandcode.ai" || provider.contains("commandcode") || provider == "goat" {
            return route(.commandCodeGOAT, .goatViolet, "GOAT", "CommandCode GOAT")
        }
        if !apiHost && ["codex", "openai", "openaicodex", "chatgpt", "dshcodexsubscription"].contains(provider) {
            return route(.codexOfficial, .gptEmerald, "GPT", "Codex 官方")
        }
        if provider.contains("antigravity") {
            if isGemini {
                return route(.antigravityGemini, .antigravityIndigo, lowerModel.isEmpty ? nil : "Gem", "Antigravity Gemini")
            }
            return route(.antigravityThirdParty, .goatViolet, "3P", "Antigravity 3P")
        }
        let accent: HarnessAccent
        switch harness {
        case .dsh: accent = .dshCobalt
        case .opencode: accent = .opencodeAmber
        case .claude: accent = .claudeTerracotta
        default: accent = .zcodeCyan
        }
        if apiHost || ["deepseek", "openrouter", "siliconflow", "anthropic"].contains(provider) {
            return route(.payAsYouGo, accent, "API", "按量 API")
        }
        if ["gpt-", "chatgpt-", "codex"].contains(where: { lowerModel.hasPrefix($0) }) {
            return route(.codexOfficial, .gptEmerald, "GPT", "Codex 官方")
        }
        if !provider.isEmpty || !lowerModel.isEmpty { return route(.payAsYouGo, accent, "API", "按量 API") }
        return route(.unknown, accent, nil, "未识别")
    }
}

public extension ZCodeModelSelection {
    func activeModelSignal(zcodeHome: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".zcode"),
                           observedAt: Int? = nil) -> ActiveModelSignal {
        // Preserve configured provider IDs and display-name aliases resolved by the AX picker adapter.
        let configured = subscriptionProvider(in: zcodeHome)
        let provider: String?
        switch quotaRoute(zcodeHome: zcodeHome) {
        case .zcode(.go): provider = "go"
        case .zcode(.glm): provider = "glm"
        case .zcode(.commandCode): provider = "commandcode"
        case .codex, .zcode(.unknown):
            provider = configured.id ?? ActiveModelSignal.identifier(providerName) ?? normalizedProviderName(providerName)
        }
        return ActiveModelSignal(harness: .zcode, providerID: provider, modelID: ActiveModelSignal.identifier(modelID),
                                 baseURLHost: configured.host, source: "ax-picker", observedAt: observedAt, evidence: .liveUI)
    }

    private func subscriptionProvider(in home: URL) -> (id: String?, host: String?) {
        let selection = providerName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var matches: [(id: String, exact: Bool, host: String?)] = []
        func record(_ id: String, names: [Any?], endpoints: [Any?]) {
            let exact = id.lowercased() == selection
            guard exact || names.contains(where: { stringValue($0)?.lowercased() == selection }) else { return }
            let host = firstNonEmptyString(endpoints).flatMap { URL(string: $0)?.host?.lowercased() }
            matches.append((id, exact, host))
        }

        if let legacy = readObject(from: home.appendingPathComponent("v2/config.json")) {
            for (id, raw) in providerMap(from: legacy) {
                guard let provider = raw as? JSONObject else { continue }
                let options = provider["options"] as? JSONObject
                record(id, names: [provider["name"], options?["name"]],
                       endpoints: [options?["baseURL"], options?["baseUrl"], provider["baseURL"], provider["baseUrl"]])
            }
        }
        if let root = readObject(from: home.appendingPathComponent("v2/provider_config.json")),
           let config = root["config"] as? JSONObject,
           let providerRules = config["providerConfigRules"] as? JSONObject,
           let rules = providerRules["providerRules"] as? [JSONObject] {
            for rule in rules {
                guard let id = stringValue(rule["providerId"]) else { continue }
                let api = (rule["config"] as? JSONObject)?["api"] as? JSONObject
                record(id, names: [rule["providerName"], rule["name"]], endpoints: [api?["baseUrl"], api?["baseURL"]])
            }
        }
        let exact = matches.filter(\.exact)
        let candidates = exact.isEmpty ? matches : exact
        let ids = Set(candidates.map(\.id))
        let hosts = Set(candidates.compactMap(\.host))
        return (ids.count == 1 ? ids.first.flatMap(ActiveModelSignal.identifier) : nil,
                hosts.count == 1 ? hosts.first : nil)
    }
}

public struct SubscriptionPoolSnapshots {
    public var codex: UsageSnapshot?
    public var zcode: ZCodeUsageSnapshot?
    public var dsh: DSHUsageSnapshot?
    public var opencode: OpenCodeUsageSnapshot?
    public var claude: ClaudeUsageSnapshot?
    public var antigravity: AntigravityUsageSnapshot?

    public init(codex: UsageSnapshot? = nil, zcode: ZCodeUsageSnapshot? = nil, dsh: DSHUsageSnapshot? = nil,
                opencode: OpenCodeUsageSnapshot? = nil, claude: ClaudeUsageSnapshot? = nil,
                antigravity: AntigravityUsageSnapshot? = nil) {
        self.codex = codex
        self.zcode = zcode
        self.dsh = dsh
        self.opencode = opencode
        self.claude = claude
        self.antigravity = antigravity
    }
}

public enum SubscriptionPanelComposer {
    private struct Windows {
        private struct Sample {
            let quota: ZCodeQuota
            let at: Int?

            func isValid(at now: Int) -> Bool {
                guard let percent = quota.usedPercent, percent.isFinite, (0...100).contains(percent) else { return false }
                return quota.resetsAt.map { $0 > now } ?? true
            }
        }

        private var rollingSample: Sample?
        private var weeklySample: Sample?
        private var monthlySample: Sample?

        init(_ rolling: ZCodeQuota?, _ weekly: ZCodeQuota?, _ monthly: ZCodeQuota?, _ at: Int?,
             rollingAt: Int? = nil, weeklyAt: Int? = nil, monthlyAt: Int? = nil) {
            rollingSample = rolling.map { Sample(quota: $0, at: rollingAt ?? at) }
            weeklySample = weekly.map { Sample(quota: $0, at: weeklyAt ?? at) }
            monthlySample = monthly.map { Sample(quota: $0, at: monthlyAt ?? at) }
        }

        var rolling: ZCodeQuota? { rollingSample?.quota }
        var weekly: ZCodeQuota? { weeklySample?.quota }
        var monthly: ZCodeQuota? { monthlySample?.quota }
        var at: Int? { [rollingSample?.at, weeklySample?.at, monthlySample?.at].compactMap { $0 }.max() }
        var hasQuota: Bool { rolling != nil || weekly != nil || monthly != nil }

        func unless(_ excluded: Bool) -> Self { excluded ? Self(nil, nil, nil, nil) : self }

        static func freshest(at now: Int, _ sources: Windows...) -> Windows {
            func pick(_ window: KeyPath<Windows, Sample?>) -> Sample? {
                sources.compactMap { $0[keyPath: window] }.filter { $0.isValid(at: now) }
                    .max { ($0.at ?? 0) < ($1.at ?? 0) }
            }
            var result = Windows(nil, nil, nil, nil)
            result.rollingSample = pick(\.rollingSample)
            result.weeklySample = pick(\.weeklySample)
            result.monthlySample = pick(\.monthlySample)
            return result
        }
    }

    public static func hasCompleteGoQuota(
        rolling: ZCodeQuota?, weekly: ZCodeQuota?, monthly: ZCodeQuota?,
        now: Int = Int(Date().timeIntervalSince1970)
    ) -> Bool {
        let windows = Windows.freshest(at: now, Windows(rolling, weekly, monthly, nil))
        return windows.rolling != nil && windows.weekly != nil && windows.monthly != nil
    }

    public static func compose(
        harness: HarnessID,
        signal: ActiveModelSignal?,
        pools: SubscriptionPoolSnapshots,
        zcodeLastKnownProvider: ZCodeProvider? = nil,
        codexHealthOverride: PanelHealth? = nil,
        codexStatusOverride: String? = nil,
        now: Int = Int(Date().timeIntervalSince1970)
    ) -> (model: TouchBarPanelModel, route: SubscriptionRoute) {
        let route = SubscriptionRouter.resolve(signal, harness: harness)
        if harness == .codex {
            return ((pools.codex ?? .placeholder).toPanelModel(health: codexHealthOverride, statusMessage: codexStatusOverride, signal: signal), route)
        }
        if harness == .antigravity {
            var snapshot = pools.antigravity ?? AntigravityUsageSnapshot()
            snapshot.activeSignal = signal
            return (snapshot.toPanelModel(now: now), route)
        }

        var zcode = pools.zcode ?? .placeholder
        var claude = pools.claude ?? ClaudeUsageSnapshot()
        if harness == .claude, let model = signal?.modelID { claude.latestModel = model }
        let local: TouchBarPanelModel
        switch harness {
        case .dsh:
            var dsh = pools.dsh ?? DSHUsageSnapshot()
            dsh.plan = nil
            local = dsh.toPanelModel()
        case .opencode:
            var opencode = pools.opencode ?? OpenCodeUsageSnapshot()
            opencode.goWeekly = nil
            opencode.remoteError = nil
            opencode.latestModel = signal?.modelID ?? opencode.latestModel
            local = opencode.toPanelModel()
        case .claude: local = claude.toPanelModel()
        default:
            zcode.provider = .unknown
            local = zcode.toPanelModel(lastKnownProvider: zcodeLastKnownProvider)
        }

        let windows: Windows
        let provider: ZCodeProvider
        let z = pools.zcode
        let d = pools.dsh
        let o = pools.opencode
        switch route.pool {
        case .opencodeGo:
            windows = .freshest(at: now,
                Windows(o?.goRolling, o?.goWeekly, o?.goMonthly, o?.goSampledAt ?? o?.fetchedAt)
                    .unless(o?.remoteError != nil),
                Windows(z?.goRolling, z?.goWeekly, z?.goMonthly, z?.fetchedAt).unless(z?.errors["go"] != nil),
                Windows(d?.goRolling, d?.goWeekly, d?.goMonthly, d?.goSampledAt,
                        rollingAt: d?.goRollingSampledAt, weeklyAt: d?.goWeeklySampledAt, monthlyAt: d?.goMonthlySampledAt))
            provider = .go
            zcode.goRolling = windows.rolling
            zcode.goWeekly = windows.weekly
            zcode.goMonthly = windows.monthly
        case .commandCodeGOAT:
            windows = .freshest(at: now,
                Windows(z?.commandCodeRolling, z?.commandCodeWeekly, z?.commandCodeMonthly, z?.fetchedAt)
                    .unless(z?.errors["commandCode"] != nil),
                Windows(d?.commandCodeRolling, d?.commandCodeWeekly, d?.commandCodeMonthly, d?.commandCodeSampledAt,
                        rollingAt: d?.commandCodeRollingSampledAt, weeklyAt: d?.commandCodeWeeklySampledAt,
                        monthlyAt: d?.commandCodeMonthlySampledAt))
            provider = .commandCode
            zcode.commandCodeRolling = windows.rolling
            zcode.commandCodeWeekly = windows.weekly
            zcode.commandCodeMonthly = windows.monthly
        case .glmCodingPlan:
            windows = .freshest(at: now, Windows(z?.glmPrimary, z?.glmWeekly, nil, z?.fetchedAt))
            provider = .glm
            zcode.glmPrimary = windows.rolling
            zcode.glmWeekly = windows.weekly
        default:
            windows = Windows(nil, nil, nil, nil)
            provider = .unknown
        }

        if harness == .zcode, provider != .unknown {
            zcode.provider = provider
            if let status = codexStatusOverride { zcode.errors[provider.rawValue] = status }
            else if windows.hasQuota { zcode.errors.removeValue(forKey: provider.rawValue) }
            if let at = windows.at { zcode.fetchedAt = at }
            return (zcode.toPanelModel(lastKnownProvider: zcodeLastKnownProvider,
                                      health: codexHealthOverride, signal: signal), route)
        }

        var row1: PanelRowContent = .quota("5小时", nil)
        var row2: PanelRowContent = .quota("1周", nil)
        var details = harness == .opencode ? Array(local.details.dropFirst(3)) : local.details
        if harness == .zcode { details = [] }
        var summary2 = local.summaryRow2
        var health: PanelHealth = .loading
        var status: String?
        var updatedAt: Int?
        switch route.pool {
        case .codexOfficial:
            let official = pools.codex.flatMap { snapshot -> UsageSnapshot? in
                guard ["app-server", "remote"].contains(snapshot.source) else { return nil }
                func valid(_ window: LimitWindow?) -> LimitWindow? {
                    guard let window, let reset = window.resetsAt, reset > now,
                          let percent = window.usedPercent, percent.isFinite, (0...100).contains(percent) else { return nil }
                    return window
                }
                var current = snapshot
                current.primary = valid(snapshot.primary)
                current.secondary = valid(snapshot.secondary)
                guard current.primary != nil || current.secondary != nil else { return nil }
                if let reset = current.resetCreditsExpiresAt, reset <= now {
                    current.resetCreditsAvailable = nil
                    current.resetCreditsExpiresAt = nil
                }
                return current
            }
            let quota = (official ?? .placeholder).toPanelModel()
            row1 = quota.row1
            row2 = quota.row2
            details = quota.details + details
            health = official == nil ? (pools.codex == nil ? .loading : .stale) : .live
            status = official == nil && pools.codex != nil ? "Codex 官方配额待更新" : nil
            updatedAt = official?.fetchedAt
        case .opencodeGo, .commandCodeGOAT, .glmCodingPlan:
            let monthly = route.pool != .glmCodingPlan
            row1 = .quota("5小时", windows.rolling)
            row2 = .quota(monthly ? "1月" : "1周", monthly ? windows.monthly : windows.weekly)
            let tag = route.subscriptionTag ?? ""
            let entries: [PanelDetailEntry] = [.quota(tag + " 5h", windows.rolling), .quota(tag + " 周", windows.weekly)]
            details = entries + (monthly ? [.quota(tag + " 月", windows.monthly)] : []) + details
            if monthly, harness == .opencode || harness == .dsh, let weekly = windows.weekly?.usedPercent {
                summary2 = "周余 " + UsageFormatting.balanceLabel(usedPercent: weekly)
            }
            health = windows.hasQuota ? .live : .loading
            updatedAt = windows.at
        case .antigravityGemini, .antigravityThirdParty:
            let thirdParty = route.pool == .antigravityThirdParty
            let a = pools.antigravity
            let rolling = thirdParty ? a?.thirdParty5h : a?.gemini5h
            let weekly = thirdParty ? a?.thirdPartyWeekly : a?.geminiWeekly
            row1 = .quota(thirdParty ? "3P 5h" : "5小时", rolling)
            row2 = .quota(thirdParty ? "3P 周" : "1周", weekly)
            details = [.quota(thirdParty ? "3P 5h" : "Gem 5h", rolling),
                       .quota(thirdParty ? "3P 周" : "Gem 周", weekly)] + details
            updatedAt = a?.quotaUpdatedAt
            if rolling != nil || weekly != nil {
                health = updatedAt.map { now - $0 > 1200 } == true ? .stale : .live
            }
        case .claudeOfficial:
            if claude.fiveHour != nil || claude.sevenDay != nil {
                row1 = .quota("5小时", claude.fiveHour)
                row2 = .quota("1周", claude.sevenDay)
                var quotas: [PanelDetailEntry] = [.quota("5小时", claude.fiveHour), .quota("1周", claude.sevenDay)]
                if let opus = claude.sevenDayOpus { quotas.append(.quota("Opus 周", opus)) }
                if let sonnet = claude.sevenDaySonnet { quotas.append(.quota("Sonnet 周", sonnet)) }
                details = quotas + details
                updatedAt = claude.quotaUpdatedAt
                health = updatedAt.map { now - $0 > 3600 } == true ? .stale : .live
            } else {
                row1 = local.row1
                row2 = local.row2
                health = local.health
                status = local.statusMessage
            }
        case .payAsYouGo:
            health = local.health
            status = local.statusMessage
            updatedAt = local.updatedAt
            if harness == .claude {
                row1 = local.row1
                row2 = local.row2
            } else {
                let calls = d?.todayCalls.map { "\($0)次" } ?? ""
                let dsh = harness == .dsh
                let cost = dsh ? d?.todayCost : (harness == .opencode ? o?.todayCost : nil)
                let costText = UsageFormatting.currency(cost, symbol: dsh ? d?.currencySymbol ?? "$" : "$")
                row1 = .metricBar(label: "今日", fillRatio: nil, primaryText: String(local.summaryRow1.dropFirst(3)),
                                  secondaryText: dsh ? calls : "")
                row2 = .metricBar(label: "模型", fillRatio: nil, primaryText: route.modelDisplay ?? "--",
                                  secondaryText: cost == nil ? "" : "费 " + costText)
            }
        case .unknown:
            if harness == .zcode, zcodeLastKnownProvider == .go || zcodeLastKnownProvider == .commandCode {
                row2 = .quota("1月", nil)
            }
            health = local.health == .error ? .error : .loading
            status = local.statusMessage
        }
        let title = harness == .zcode && route.pool == .codexOfficial ? "GPT" : local.title
        return (TouchBarPanelModel(
            harness: harness, title: title, subtitleTag: title == "GPT" ? nil : route.subscriptionTag,
            accent: route.accent, row1: row1, row2: row2, summaryRow1: local.summaryRow1, summaryRow2: summary2,
            details: details, detailSummary1: local.detailSummary1, detailSummary2: local.detailSummary2,
            health: codexHealthOverride ?? health, statusMessage: codexStatusOverride ?? status,
            updatedAt: updatedAt ?? local.updatedAt, effortBadge: signal?.effort ?? signal?.speedMode,
            evidenceLabel: signal?.evidence.label
        ), route)
    }
}

public extension ZCodeUsageStore {
    var dbSignal: ActiveModelSignal? {
        var db: OpaquePointer?
        let result = sqlite3_open_v2(databaseURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        defer { sqlite3_close(db) }
        guard result == SQLITE_OK, let db else { return nil }
        sqlite3_busy_timeout(db, 200)
        let sql = """
            SELECT provider_id, model_id, variant, COALESCE(completed_at, started_at)
            FROM model_usage
            WHERE COALESCE(query_source, '') NOT IN ('compact', 'session_title', 'goal_completion_verification')
            ORDER BY COALESCE(completed_at, started_at) DESC LIMIT 1
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW else { return nil }
        func identifier(_ column: Int32) -> String? {
            sqlite3_column_text(statement, column).flatMap { ActiveModelSignal.identifier(String(cString: $0)) }
        }
        let provider = identifier(0)
        let model = identifier(1)
        guard provider != nil || model != nil else { return nil }
        let date: Int?
        switch sqlite3_column_type(statement, 3) {
        case SQLITE_INTEGER, SQLITE_FLOAT:
            let timestamp = sqlite3_column_int64(statement, 3)
            date = Int(timestamp >= 1_000_000_000_000 ? timestamp / 1_000 : timestamp)
        case SQLITE_TEXT:
            date = sqlite3_column_text(statement, 3).flatMap { zcodeISOSeconds(String(cString: $0)) }
        default: date = nil
        }
        return ActiveModelSignal(harness: .zcode, providerID: provider, modelID: model,
                                 source: "zcode-db", observedAt: date, effort: identifier(2))
    }
}
