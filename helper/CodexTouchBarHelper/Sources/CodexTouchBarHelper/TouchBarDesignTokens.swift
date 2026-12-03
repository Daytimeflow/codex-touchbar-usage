import AppKit
import CodexTouchBarCore

enum TouchBarMetrics {
    static let canvasSize = NSSize(width: 720, height: 30)
    static let row1Y: CGFloat = 0
    static let row2Y: CGFloat = 15
    static let rowHeight: CGFloat = 15

    // Left identity zone (x: 4.5...74)
    static let accentPillRect = NSRect(x: 4.5, y: 5.5, width: 3.0, height: 19.0)
    static let accentPillRadius: CGFloat = 1.5
    static let titleRect = NSRect(x: 11.0, y: 6.2, width: 58.0, height: 17.6)
    static let stackedTitleX: CGFloat = 11.0
    static let stackedTitleMaxWidth: CGFloat = 58.5
    static let stackedTitleY: CGFloat = 1.4
    static let stackedCompactTitleY: CGFloat = 1.8
    static let stackedTitleHeight: CGFloat = 13.8
    static let subtitlePillY: CGFloat = 16.0
    static let subtitlePillHeight: CGFloat = 11.6
    static let subtitlePillRadius: CGFloat = 3.2
    static let subtitlePillHorizontalPadding: CGFloat = 4.5
    static let subtitlePillMinWidth: CGFloat = 22.0
    static let identityDividerMinClearance: CGFloat = 4.0
    static let leftDividerX: CGFloat = 74.0

    // Center instrument zone (x: 78...542)
    static let labelX: CGFloat = 78.5
    static let labelWidth: CGFloat = 42

    // Quota bar geometry (10 precision capsules)
    static let barX: CGFloat = 124
    static let segmentCount: Int = 10
    static let segmentWidth: CGFloat = 22.6
    static let segmentHeight: CGFloat = 7.4
    static let segmentGap: CGFloat = 4.8
    static let barVerticalOffset: CGFloat = 3.8

    static let valueX: CGFloat = 398
    static let valueWidth: CGFloat = 42
    static let dateX: CGFloat = 446
    static let dateWidth: CGFloat = 90

    // Reset-credit tickets
    static let ticketWidth: CGFloat = 28.0
    static let ticketHeight: CGFloat = 7.6
    static let ticketGap: CGFloat = 5.4
    static let maxVisibleTickets: Int = 7

    // Continuous metric bar (Claude / DSH non-quota)
    static let metricTrackWidth: CGFloat = 250.0
    static let metricTrackHeight: CGFloat = 6.2
    static let metricTrackVerticalOffset: CGFloat = 4.4
    static let metricPrimaryX: CGFloat = 380
    static let metricPrimaryWidth: CGFloat = 82
    static let metricSecondaryX: CGFloat = 468
    static let metricSecondaryWidth: CGFloat = 70

    // Right summary zone (x: 548...699) + health indicator (x: 702...716)
    static let rightDividerX: CGFloat = 542.5
    static let summaryX: CGFloat = 549
    static let summaryWidth: CGFloat = 150

    // Detail expanded zone (x: 14...538)
    static let detailZoneX: CGFloat = 14
    static let detailZoneWidth: CGFloat = 524
    static let detailColumnGap: CGFloat = 8
    static let detailCellHorizontalPadding: CGFloat = 4.0
    static let maxDetailColumns: Int = 5

    // Static Effort micro-pill (detail view right summary bay, x <= 699)
    static let effortPillHeight: CGFloat = 11.6
    static let effortPillRadius: CGFloat = 3.2
    static let effortPillHorizontalPadding: CGFloat = 4.5
    static let effortPillMinWidth: CGFloat = 24.0
    static let effortPillMaxWidth: CGFloat = 54.0
    static let effortPillSummaryGap: CGFloat = 6.0

    // Dividers
    static let dividerY: CGFloat = 4.0
    static let dividerHeight: CGFloat = 22.0
    static let dividerWidth: CGFloat = 0.8
}

enum TouchBarTypography {
    static let title: NSFont = NSFontManager.shared.convert(
        NSFont.systemFont(ofSize: 14.0, weight: .bold),
        toHaveTrait: .italicFontMask
    )
    static let compactTitle: NSFont = NSFontManager.shared.convert(
        NSFont.systemFont(ofSize: 13.1, weight: .bold),
        toHaveTrait: .italicFontMask
    )
    static let stackedTitle: NSFont = NSFontManager.shared.convert(
        NSFont.systemFont(ofSize: 11.5, weight: .bold),
        toHaveTrait: .italicFontMask
    )
    static let stackedCompactTitle: NSFont = NSFontManager.shared.convert(
        NSFont.systemFont(ofSize: 10.8, weight: .bold),
        toHaveTrait: .italicFontMask
    )
    static let subtitleTag: NSFont = NSFont.monospacedSystemFont(ofSize: 8.5, weight: .semibold)
    static let label: NSFont = NSFont.systemFont(ofSize: 12.2, weight: .semibold)
    static let value: NSFont = NSFont.monospacedDigitSystemFont(ofSize: 12.2, weight: .semibold)
    static let date: NSFont = NSFont.monospacedDigitSystemFont(ofSize: 10.8, weight: .medium)
    static let metricPrimary: NSFont = NSFont.monospacedDigitSystemFont(ofSize: 11.6, weight: .semibold)
    static let metricSecondary: NSFont = NSFont.monospacedDigitSystemFont(ofSize: 10.6, weight: .medium)
    static let summary: NSFont = NSFont.monospacedDigitSystemFont(ofSize: 11.4, weight: .semibold)
    static let detailTitle: NSFont = NSFont.systemFont(ofSize: 10.0, weight: .medium)
    static let detailValue: NSFont = NSFont.monospacedDigitSystemFont(ofSize: 10.8, weight: .semibold)
    static let detailSubtitle: NSFont = NSFont.monospacedDigitSystemFont(ofSize: 9.9, weight: .medium)
    static let effortBadge: NSFont = NSFont.monospacedSystemFont(ofSize: 8.2, weight: .semibold)
}

enum TouchBarPalette {
    static let primaryText = NSColor(srgbRed: 0.95, green: 0.96, blue: 0.96, alpha: 1.0)
    static let secondaryText = NSColor(srgbRed: 0.70, green: 0.73, blue: 0.75, alpha: 0.96)
    static let tertiaryText = NSColor(srgbRed: 0.45, green: 0.48, blue: 0.50, alpha: 0.92)

    static let hairlineDivider = NSColor(white: 1.0, alpha: 0.10)
    static let detailDivider = NSColor(white: 1.0, alpha: 0.08)

    static let trackFill = NSColor(srgbRed: 0.12, green: 0.14, blue: 0.14, alpha: 1.0)
    static let trackStroke = NSColor(srgbRed: 0.24, green: 0.28, blue: 0.27, alpha: 0.88)
    static let trackTick = NSColor(white: 1.0, alpha: 0.11)

    static let healthyGreen = NSColor(srgbRed: 0.68, green: 0.98, blue: 0.40, alpha: 1.0)
    static let healthySpecular = NSColor(srgbRed: 0.90, green: 1.0, blue: 0.74, alpha: 0.88)
    static let warningAmber = NSColor(srgbRed: 1.0, green: 0.74, blue: 0.24, alpha: 1.0)
    static let dangerCrimson = NSColor(srgbRed: 1.0, green: 0.34, blue: 0.30, alpha: 1.0)
    static let staleDot = NSColor(srgbRed: 0.96, green: 0.68, blue: 0.20, alpha: 1.0)
    static let errorDot = NSColor(srgbRed: 1.0, green: 0.28, blue: 0.26, alpha: 1.0)

    static func accentColor(for accent: HarnessAccent) -> NSColor {
        switch accent {
        case .codexLime:
            return NSColor(srgbRed: 0.72, green: 0.98, blue: 0.36, alpha: 1.0)
        case .gptEmerald:
            return NSColor(srgbRed: 0.20, green: 0.88, blue: 0.56, alpha: 1.0)
        case .zcodeCyan:
            return NSColor(srgbRed: 0.24, green: 0.82, blue: 0.98, alpha: 1.0)
        case .goTeal:
            return NSColor(srgbRed: 0.16, green: 0.86, blue: 0.78, alpha: 1.0)
        case .goatViolet:
            return NSColor(srgbRed: 0.68, green: 0.52, blue: 1.00, alpha: 1.0)
        case .dshCobalt:
            return NSColor(srgbRed: 0.32, green: 0.64, blue: 1.00, alpha: 1.0)
        case .opencodeAmber:
            return NSColor(srgbRed: 0.98, green: 0.70, blue: 0.24, alpha: 1.0)
        case .claudeTerracotta:
            return NSColor(srgbRed: 0.93, green: 0.52, blue: 0.35, alpha: 1.0)
        case .antigravityIndigo:
            return NSColor(srgbRed: 0.47, green: 0.51, blue: 1.00, alpha: 1.0)
        }
    }

    static func quotaFillColor(remainingPercent: Double) -> NSColor {
        if remainingPercent <= 10 { return dangerCrimson }
        if remainingPercent <= 30 { return warningAmber }
        return healthyGreen
    }

    static func quotaTextColor(usedPercent: Double?) -> NSColor {
        guard let remaining = UsageFormatting.remainingPercent(usedPercent: usedPercent) else {
            return tertiaryText
        }
        if remaining <= 10 { return dangerCrimson }
        if remaining <= 30 { return warningAmber }
        return primaryText
    }

    static func highlightTint(for base: NSColor, alpha: CGFloat = 0.52) -> NSColor {
        let blended = base.blended(withFraction: 0.62, of: .white) ?? base
        return blended.withAlphaComponent(alpha)
    }

    static func subtitleBadgeFill(for accent: HarnessAccent) -> NSColor {
        accentColor(for: accent).withAlphaComponent(0.15)
    }

    static func subtitleBadgeStroke(for accent: HarnessAccent) -> NSColor {
        accentColor(for: accent).withAlphaComponent(0.40)
    }

    static func subtitleBadgeText(for accent: HarnessAccent) -> NSColor {
        let base = accentColor(for: accent)
        return base.blended(withFraction: 0.50, of: .white) ?? primaryText
    }

    static func effortBadgeFill(for accent: HarnessAccent) -> NSColor {
        accentColor(for: accent).withAlphaComponent(0.16)
    }

    static func effortBadgeStroke(for accent: HarnessAccent) -> NSColor {
        accentColor(for: accent).withAlphaComponent(0.46)
    }

    static func effortBadgeText(for accent: HarnessAccent) -> NSColor {
        let base = accentColor(for: accent)
        return base.blended(withFraction: 0.56, of: .white) ?? primaryText
    }
}
