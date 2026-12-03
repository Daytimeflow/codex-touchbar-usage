import Foundation

public enum HarnessID: String, Codable, CaseIterable, Hashable {
    case codex
    case zcode
    case dsh
    case opencode
    case claude
    case antigravity
}

public enum HarnessAccent: String, Codable, Equatable {
    case codexLime
    case gptEmerald
    case zcodeCyan
    case goTeal
    case goatViolet
    case dshCobalt
    case opencodeAmber
    case claudeTerracotta
    case antigravityIndigo
}

public enum PanelHealth: String, Codable, Equatable {
    case loading
    case live
    case stale
    case error
}

public enum PanelRowContent: Equatable {
    case quotaBar(label: String, usedPercent: Double?, resetsAt: Int?, valueOverride: String? = nil)
    case tickets(label: String, availableCount: Int?, expiresAt: Int?)
    case metricBar(label: String, fillRatio: Double?, primaryText: String, secondaryText: String)

    static func quota(_ label: String, _ quota: ZCodeQuota?) -> Self {
        .quotaBar(label: label, usedPercent: quota?.usedPercent, resetsAt: quota?.resetsAt)
    }
}

public struct PanelDetailEntry: Equatable {
    public let title: String
    public let value: String
    public let subtitle: String
    public let usedPercent: Double?

    public init(title: String, value: String, subtitle: String = "", usedPercent: Double? = nil) {
        self.title = title
        self.value = value
        self.subtitle = subtitle
        self.usedPercent = usedPercent
    }

    static func quota(_ title: String, _ quota: ZCodeQuota?) -> Self {
        Self(title: title, value: UsageFormatting.balanceLabel(usedPercent: quota?.usedPercent),
             subtitle: quota?.resetsAt.map(UsageFormatting.resetLabel) ?? "", usedPercent: quota?.usedPercent)
    }
}

public struct TouchBarPanelModel: Equatable {
    public let harness: HarnessID
    public let title: String
    public let subtitleTag: String?
    public let accent: HarnessAccent
    public let row1: PanelRowContent
    public let row2: PanelRowContent
    public let summaryRow1: String
    public let summaryRow2: String
    public let details: [PanelDetailEntry]
    public let detailSummary1: String
    public let detailSummary2: String
    public let health: PanelHealth
    public let statusMessage: String?
    public let updatedAt: Int?
    public let effortBadge: String?
    public let evidenceLabel: String?

    public init(
        harness: HarnessID, title: String, subtitleTag: String? = nil, accent: HarnessAccent,
        row1: PanelRowContent, row2: PanelRowContent, summaryRow1: String, summaryRow2: String,
        details: [PanelDetailEntry] = [], detailSummary1: String, detailSummary2: String,
        health: PanelHealth, statusMessage: String? = nil, updatedAt: Int? = nil,
        effortBadge: String? = nil, evidenceLabel: String? = nil
    ) {
        self.harness = harness
        self.title = title
        self.subtitleTag = subtitleTag
        self.accent = accent
        self.row1 = row1
        self.row2 = row2
        self.summaryRow1 = summaryRow1
        self.summaryRow2 = summaryRow2
        self.details = details
        self.detailSummary1 = detailSummary1
        self.detailSummary2 = detailSummary2
        self.health = health
        self.statusMessage = statusMessage
        self.updatedAt = updatedAt
        self.effortBadge = effortBadge
        self.evidenceLabel = evidenceLabel
    }

    public func menuBarQuotaSummary(mode: MenuBarQuotaMode) -> (text: String, isCritical: Bool, isStale: Bool)? {
        let windows = [row1, row2].compactMap { row -> Double? in
            guard case .quotaBar(_, let percent?, _, _) = row, percent.isFinite else { return nil }
            return min(100, max(0, percent))
        }
        guard !windows.isEmpty else { return nil }
        let percentages = windows.map { UsageFormatting.percentLabel(mode == .remaining ? 100 - $0 : $0) }
        let stale = health == .stale || health == .error
            || updatedAt.map { Date().timeIntervalSince1970 - Double($0) > 3600 } == true
        return (title + " " + percentages.joined(separator: "·"), windows.contains { $0 >= 95 }, stale)
    }
}

public extension UsageSnapshot {
    func toPanelModel(displayTitle: String = "Codex", health: PanelHealth? = nil,
                      statusMessage: String? = nil, signal: ActiveModelSignal? = nil) -> TouchBarPanelModel {
        let rows = UsageFormatting.tokenRows(self)
        let message = statusMessage ?? error
        let hasCredits = resetCreditsAvailable != nil || resetCreditsExpiresAt != nil
        var details: [PanelDetailEntry] = []
        if source != "placeholder", primary != nil || secondary != nil || hasCredits {
            details = [primary, secondary].compactMap { window in
                guard let window else { return nil }
                return .quota(UsageFormatting.windowLabel(window),
                              ZCodeQuota(usedPercent: window.usedPercent, resetsAt: window.resetsAt))
            }
            details.append(PanelDetailEntry(title: "重置卡", value: UsageFormatting.resetCreditCountLabel(resetCreditsAvailable),
                                           subtitle: UsageFormatting.resetLabel(resetCreditsExpiresAt)))
            details.append(PanelDetailEntry(title: "上下文", value: UsageFormatting.tokenCount(contextWindow),
                                           subtitle: planType ?? ""))
        }

        return TouchBarPanelModel(
            harness: displayTitle == "GPT" ? .zcode : .codex, title: displayTitle,
            accent: displayTitle == "GPT" ? .gptEmerald : .codexLime,
            row1: .quotaBar(label: UsageFormatting.windowLabel(primary), usedPercent: primary?.usedPercent, resetsAt: primary?.resetsAt),
            row2: .tickets(label: "重置卡", availableCount: resetCreditsAvailable, expiresAt: resetCreditsExpiresAt),
            summaryRow1: rows.0, summaryRow2: rows.1, details: details, detailSummary1: rows.0, detailSummary2: rows.1,
            health: health ?? (message != nil ? (source == "placeholder" ? .error : .stale)
                               : (source == "placeholder" ? .loading : .live)),
            statusMessage: message, updatedAt: source == "placeholder" ? nil : fetchedAt,
            effortBadge: signal?.effort ?? signal?.speedMode, evidenceLabel: signal?.evidence.label)
    }
}

public extension ZCodeUsageSnapshot {
    func toPanelModel(lastKnownProvider: ZCodeProvider? = nil, health: PanelHealth? = nil,
                      signal: ActiveModelSignal? = nil) -> TouchBarPanelModel {
        let title: String
        let accent: HarnessAccent
        let rolling: ZCodeQuota?
        let secondary: ZCodeQuota?
        let weekly: ZCodeQuota?
        switch provider {
        case .go:
            (title, accent, rolling, secondary, weekly) = ("Go", .goTeal, goRolling, goMonthly, goWeekly)
        case .commandCode:
            (title, accent, rolling, secondary, weekly) = ("GOAT", .goatViolet, commandCodeRolling, commandCodeMonthly, commandCodeWeekly)
        case .glm:
            (title, accent, rolling, secondary, weekly) = ("GLM", .zcodeCyan, glmPrimary, glmWeekly, nil)
        case .unknown:
            (title, accent, rolling, secondary, weekly) = ("ZCode", .zcodeCyan, nil, nil, nil)
        }
        let layoutProvider = provider == .unknown ? lastKnownProvider : provider
        let today = "今日 " + (statsReady ? UsageFormatting.tokenCount(todayTokens) : "…")
        let cumulative = "累计 " + (statsReady ? UsageFormatting.tokenCount(cumulativeTokens) : "…")
        let usesWeeklySummary = provider == .go || provider == .commandCode
        let windows: [(String, ZCodeQuota?)] = layoutProvider == .commandCode
            ? [("GOAT 5h", commandCodeRolling), ("GOAT 周", commandCodeWeekly), ("GOAT 月", commandCodeMonthly)]
            : [("Go 5h", goRolling), ("Go 周", goWeekly), ("Go 月", goMonthly), ("GLM 5h", glmPrimary), ("GLM 周", glmWeekly)]
        let message = errors[provider.rawValue] ?? errors["stats"]
        let hasData = statsReady || rolling != nil || secondary != nil
        return TouchBarPanelModel(
            harness: .zcode, title: title, accent: accent, row1: .quota("5小时", rolling),
            row2: .quota(layoutProvider == .go || layoutProvider == .commandCode ? "1月" : "1周", secondary),
            summaryRow1: today,
            summaryRow2: usesWeeklySummary ? "周余 " + UsageFormatting.balanceLabel(usedPercent: weekly?.usedPercent) : cumulative,
            details: windows.map(PanelDetailEntry.quota), detailSummary1: today, detailSummary2: cumulative,
            health: health ?? (message != nil ? (hasData ? .stale : .error) : (hasData ? .live : .loading)),
            statusMessage: message, updatedAt: hasData || message != nil ? fetchedAt : nil,
            effortBadge: signal?.effort ?? signal?.speedMode, evidenceLabel: signal?.evidence.label)
    }
}
