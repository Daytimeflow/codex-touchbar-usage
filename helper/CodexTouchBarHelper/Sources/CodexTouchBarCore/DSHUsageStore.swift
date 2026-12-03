import Foundation

public struct DSHUsageSnapshot: Codable, Equatable {
    public var activeSignal: ActiveModelSignal?
    public var goRolling: ZCodeQuota?
    public var goWeekly: ZCodeQuota?
    public var goMonthly: ZCodeQuota?
    public var goSampledAt: Int?
    public var goRollingSampledAt: Int?
    public var goWeeklySampledAt: Int?
    public var goMonthlySampledAt: Int?
    public var commandCodeRolling: ZCodeQuota?
    public var commandCodeWeekly: ZCodeQuota?
    public var commandCodeMonthly: ZCodeQuota?
    public var commandCodeSampledAt: Int?
    public var commandCodeRollingSampledAt: Int?
    public var commandCodeWeeklySampledAt: Int?
    public var commandCodeMonthlySampledAt: Int?
    public var plan: String?
    public var rolling: ZCodeQuota?
    public var weekly: ZCodeQuota?
    public var monthly: ZCodeQuota?
    public var todayTokens: Int?
    public var cumulativeTokens: Int?
    public var todayCalls: Int?
    public var todayCost: Double?
    public var totalCost: Double?
    public var currency: String = "USD"
    public var currencySymbol: String = "$"
    public var balance: Double?
    public var balanceCurrency: String?
    public var mostActiveModel: String?
    public var fetchedAt: Int?
    public var error: String?

    public func toPanelModel() -> TouchBarPanelModel {
        let today = "今日 " + UsageFormatting.tokenCount(todayTokens)
        let cumulative = "累计 " + UsageFormatting.tokenCount(cumulativeTokens)
        let cost = UsageFormatting.currency(todayCost, symbol: currencySymbol)
        let balanceText = balance.map {
            "余 " + UsageFormatting.currency($0, symbol: balanceCurrency.map(Self.symbol(for:)) ?? currencySymbol)
        } ?? ""
        let prefix = plan == "commandcode" ? "GOAT" : "Go"
        let quotas = plan == nil ? [] : [
            PanelDetailEntry.quota(prefix + " 5h", rolling),
            PanelDetailEntry.quota(prefix + " 周", weekly),
            PanelDetailEntry.quota(prefix + " 月", monthly)
        ]
        let metrics = [
            PanelDetailEntry(title: "今日费", value: cost, subtitle: balanceText),
            PanelDetailEntry(title: "今日调用", value: todayCalls.map { "\($0)次" } ?? "--",
                             subtitle: mostActiveModel.map(UsageFormatting.shortModelName) ?? "")
        ]
        return TouchBarPanelModel(
            harness: .dsh, title: "DSH", accent: .dshCobalt,
            row1: .quota("5小时", rolling),
            row2: plan == nil ? .metricBar(label: "今日费", fillRatio: nil, primaryText: cost, secondaryText: balanceText)
                : .quota("1月", monthly),
            summaryRow1: today, summaryRow2: todayCost.map { $0 != 0 ? "费 " + cost : cumulative } ?? cumulative,
            details: quotas + (fetchedAt == nil ? [] : metrics), detailSummary1: today, detailSummary2: cumulative,
            health: error != nil ? (fetchedAt == nil ? .error : .stale) : (fetchedAt == nil ? .loading : .live),
            statusMessage: error, updatedAt: fetchedAt)
    }

    fileprivate static func symbol(for currency: String) -> String {
        switch currency.uppercased() {
        case "CNY", "RMB", "JPY", "¥", "￥": return "¥"
        case "USD", "$": return "$"
        default: return currency + " "
        }
    }
}

public actor DSHUsageStore {
    private struct Day {
        let tokens: Int
        let calls: Int
        let cost: (amount: Double, isCny: Bool)?
        let model: String?
    }

    private struct Sample {
        let time: Int64
        let quota: ZCodeQuota
    }

    private let ledgerURL: URL
    private let patchURL: URL
    private let requestsURL: URL
    private var ledgerSignal: ActiveModelSignal?
    private var snapshot = DSHUsageSnapshot()
    private var signature: (modifiedAt: Date, size: UInt64)?
    private var days: [String: Day] = [:]
    private var configuredCurrency = "USD"
    private var configuredSymbol = "$"
    private var useCny = false
    private var costTotals: [Bool: Double] = [:]

    public init(dshHome: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".dsh")) {
        patchURL = dshHome.appendingPathComponent("profiles/desktop/cordis.patch.yml")
        requestsURL = dshHome.appendingPathComponent("storages/dsh-opencode/requests.jsonl")
        self.ledgerURL = dshHome.appendingPathComponent("storages/cost-meter/ledger.json")
    }

    public func cachedSnapshot() -> DSHUsageSnapshot { snapshot }

    public func refreshLocal() -> DSHUsageSnapshot {
        let now = Date()
        let patch = patchSignal()
        let request = requestSignal()
        snapshot.activeSignal = ActiveModelSignal.newest(patch, request, ledgerSignal)
        guard let metadata = fileMetadata(for: ledgerURL) else {
            snapshot.error = "DSH ledger unavailable"
            signature = nil
            ledgerSignal = nil
            snapshot.activeSignal = ActiveModelSignal.newest(patch, request)
            return snapshot
        }
        let modifiedAt = modificationDate(from: metadata)
        let size = UInt64(max(0, metadata.st_size))
        if signature?.modifiedAt != modifiedAt || signature?.size != size {
            guard let ledger = try? readJSONObject(from: ledgerURL) else {
                snapshot.error = "DSH ledger unavailable"
                return snapshot
            }
            load(ledger, at: now)
            snapshot.activeSignal = ActiveModelSignal.newest(patch, request, ledgerSignal)
            signature = (modifiedAt, size)
        }
        snapshot.error = nil
        let today = days[dayKey(for: now)]
        snapshot.todayTokens = today?.tokens ?? 0
        snapshot.todayCalls = today?.calls ?? 0
        snapshot.todayCost = today?.cost?.amount ?? 0
        let costIsCny = today?.cost?.isCny ?? useCny
        snapshot.currency = costIsCny == useCny ? configuredCurrency : (costIsCny ? "CNY" : "USD")
        snapshot.currencySymbol = costIsCny == useCny ? configuredSymbol : (costIsCny ? "¥" : "$")
        snapshot.mostActiveModel = today?.model
        snapshot.totalCost = costTotals[costIsCny]
        return snapshot
    }

    public func invalidateDiscovery() { signature = nil }

    // This adapter holds only the derived ledger data in memory.
    public func flushLocalStats() {}

    private func load(_ ledger: JSONObject, at date: Date) {
        let config = ledger["config"] as? JSONObject ?? [:]
        let balance = ledger["balanceRef"] as? JSONObject ?? [:]
        configuredCurrency = stringValue(config["currency"]) ?? (config["symbol"] as? String == "¥" ? "CNY" : "USD")
        configuredSymbol = stringValue(config["symbol"]) ?? DSHUsageSnapshot.symbol(for: configuredCurrency)
        snapshot.balance = doubleValue(balance["total"]).flatMap { $0.isFinite ? $0 : nil }
        snapshot.balanceCurrency = stringValue(balance["currency"]) ?? configuredCurrency
        useCny = ["CNY", "RMB", "¥", "￥"].contains(configuredCurrency.uppercased())
        let ledgerDays = ledger["days"] as? JSONObject ?? [:]
        days = ledgerDays.reduce(into: [:]) { result, entry in
            guard entry.key.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil,
                  let day = entry.value as? JSONObject else { return }
            let models = day["byProviderModel"] as? JSONObject ?? [:]
            let model = models.keys.sorted().max { lhs, rhs in
                Self.activity(models[lhs]) < Self.activity(models[rhs])
            }
            let cny = doubleValue(day["costCny"]).flatMap { $0.isFinite ? ($0, true) : nil }
            let usd = doubleValue(day["cost"]).flatMap { $0.isFinite ? ($0, false) : nil }
            result[entry.key] = Day(tokens: Self.tokens(day), calls: Self.count(day["calls"]),
                                    cost: useCny ? (cny ?? usd) : (usd ?? cny), model: model)
        }
        ledgerSignal = days.keys.max().flatMap { key in
            Self.latestSessionSignal((ledgerDays[key] as? JSONObject)?["sessions"])
        }
        snapshot.cumulativeTokens = days.values.reduce(0) { addingCounts($0, $1.tokens) }
        let costs = days.keys.sorted().compactMap { days[$0]?.cost }
        // A snapshot has one currency. A mixed ledger has no single total.
        costTotals = [:]
        if let first = costs.first, costs.allSatisfy({ $0.isCny == first.isCny }) {
            costTotals[first.isCny] = costs.reduce(0) { $0 + $1.amount }
        } else if costs.isEmpty {
            costTotals[useCny] = 0
        }
        let samples = ledger["planSamples"] as? JSONObject ?? [:]
        let go = Self.windows(samples["go"])
        let goat = Self.windows(samples["commandcode"])
        snapshot.goRolling = go["fiveHour"]?.quota
        snapshot.goWeekly = go["weekly"]?.quota
        snapshot.goMonthly = go["monthly"]?.quota
        snapshot.goSampledAt = go.values.map(\.time).max().map(Self.epochSeconds)
        snapshot.goRollingSampledAt = go["fiveHour"].map { Self.epochSeconds($0.time) }
        snapshot.goWeeklySampledAt = go["weekly"].map { Self.epochSeconds($0.time) }
        snapshot.goMonthlySampledAt = go["monthly"].map { Self.epochSeconds($0.time) }
        snapshot.commandCodeRolling = goat["fiveHour"]?.quota
        snapshot.commandCodeWeekly = goat["weekly"]?.quota
        snapshot.commandCodeMonthly = goat["monthly"]?.quota
        snapshot.commandCodeSampledAt = goat.values.map(\.time).max().map(Self.epochSeconds)
        snapshot.commandCodeRollingSampledAt = goat["fiveHour"].map { Self.epochSeconds($0.time) }
        snapshot.commandCodeWeeklySampledAt = goat["weekly"].map { Self.epochSeconds($0.time) }
        snapshot.commandCodeMonthlySampledAt = goat["monthly"].map { Self.epochSeconds($0.time) }
        let useGOAT = (goat.values.map(\.time).max() ?? 0) > (go.values.map(\.time).max() ?? 0)
        let selected = useGOAT ? goat : go
        snapshot.plan = selected.isEmpty ? nil : (useGOAT ? "commandcode" : "go")
        snapshot.rolling = selected["fiveHour"]?.quota
        snapshot.weekly = selected["weekly"]?.quota
        snapshot.monthly = selected["monthly"]?.quota
        snapshot.fetchedAt = Int(date.timeIntervalSince1970)
    }

    private func patchSignal() -> ActiveModelSignal? {
        guard let metadata = fileMetadata(for: patchURL),
              let contents = try? String(contentsOf: patchURL, encoding: .utf8) else { return nil }
        var blockIndent: Int?
        var provider: String?
        var model: String?
        var effort: String?
        for line in contents.split(whereSeparator: \.isNewline) {
            let indent = line.prefix(while: \.isWhitespace).count
            let text = line.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, !text.hasPrefix("#"),
                  let colon = text.firstIndex(of: ":") else { continue }
            let key = text[..<colon].trimmingCharacters(in: .whitespaces)
            let raw = text[text.index(after: colon)...].split(separator: "#", maxSplits: 1,
                                                               omittingEmptySubsequences: false).first ?? ""
            let value = raw.trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if let start = blockIndent, indent <= start { break }
            if key == "agent-default-model" || (key == "- id" && value == "agent-default-model")
                || (key == "name" && value == "agent-default-model" && blockIndent == nil) {
                if blockIndent == nil { blockIndent = key == "name" ? indent - 1 : indent }
            } else if blockIndent != nil {
                if key == "provider" { provider = value }
                if key == "model" { model = value }
                if key == "reasoningEffort" { effort = value }
            }
        }
        return Self.signal(provider, model, source: "cordis-patch",
                           at: Int(modificationDate(from: metadata).timeIntervalSince1970), effort: effort)
    }

    private func requestSignal() -> ActiveModelSignal? {
        guard let handle = try? FileHandle(forReadingFrom: requestsURL) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        let start = size > 16_384 ? size - 16_384 : 0
        guard (try? handle.seek(toOffset: start)) != nil,
              let data = try? handle.read(upToCount: 16_384) else { return nil }
        let lines = data.split(separator: 10, omittingEmptySubsequences: false).dropFirst(start > 0 ? 1 : 0)
        for line in lines.reversed() {
            guard let request = try? JSONSerialization.jsonObject(with: Data(line)) as? JSONObject else { continue }
            if let purpose = stringValue(request["purpose"])?.lowercased(),
               !["chat", "agent", "conversation", "main"].contains(purpose) { continue }
            guard let at = zcodeNonNegativeInteger(request["at"]),
                  let signal = Self.signal(stringValue(request["provider"]), stringValue(request["model"]),
                                           source: "requests-jsonl", at: Int(at / 1_000)) else { continue }
            return signal
        }
        return nil
    }

    private static func latestSessionSignal(_ raw: Any?) -> ActiveModelSignal? {
        guard let sessions = raw as? [JSONObject],
              let session = sessions.compactMap({ session in
                  zcodeNonNegativeInteger(session["at"]).map { ($0, session) }
              }).max(by: { $0.0 < $1.0 }),
              let models = session.1["byProviderModel"] as? JSONObject,
              let key = models.keys.sorted().max(by: { sessionActivity(models[$0]) < sessionActivity(models[$1]) }),
              let separator = key.firstIndex(of: ":") else { return nil }
        return signal(String(key[..<separator]), String(key[key.index(after: separator)...]),
                      source: "ledger-session", at: Int(session.0 / 1_000))
    }

    private static func signal(_ provider: String?, _ model: String?, source: String, at: Int, effort: String? = nil) -> ActiveModelSignal? {
        guard let provider = ActiveModelSignal.identifier(provider),
              let model = ActiveModelSignal.identifier(model) else { return nil }
        return ActiveModelSignal(harness: .dsh, providerID: provider, modelID: model, source: source, observedAt: at,
                                 evidence: source == "cordis-patch" ? .configured : .recentRequest, effort: effort)
    }

    private static func epochSeconds(_ value: Int64) -> Int {
        Int(value >= 1_000_000_000_000 ? value / 1_000 : value)
    }

    private static func windows(_ value: Any?) -> [String: Sample] {
        guard let plan = value as? JSONObject else { return [:] }
        return ["fiveHour", "weekly", "monthly"].reduce(into: [:]) { result, key in
            guard let value = plan[key] else { return }
            let history = (value as? [Any]) ?? [value]
            for case let entry as JSONObject in history {
                guard let time = zcodeNonNegativeInteger(entry["t"]), time > 0,
                      let percent = zcodePercent(entry["p"]), let reset = zcodeISOSeconds(entry["r"]), reset > 0,
                      time >= (result[key]?.time ?? 0) else { continue }
                result[key] = Sample(time: time, quota: ZCodeQuota(usedPercent: percent, resetsAt: reset))
            }
        }
    }

    private static func tokens(_ day: JSONObject) -> Int {
        ["input", "output", "cacheRead", "cacheWrite", "reasoning"]
            .reduce(0) { addingCounts($0, count(day[$1])) }
    }

    private static func activity(_ value: Any?) -> Int {
        if let entry = value as? JSONObject { return max(count(entry["calls"]), tokens(entry)) }
        return count(value)
    }

    private static func sessionActivity(_ value: Any?) -> (tokens: Int, calls: Int) {
        if let entry = value as? JSONObject { return (tokens(entry), count(entry["calls"])) }
        return (0, count(value))
    }

    private static func count(_ value: Any?) -> Int { Int(zcodeNonNegativeInteger(value) ?? 0) }
}
