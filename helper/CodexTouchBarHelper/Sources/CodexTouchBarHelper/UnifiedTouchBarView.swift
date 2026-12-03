import AppKit
import CodexTouchBarCore
import QuartzCore

enum TouchBarPanelRenderer {
    static func draw(model: TouchBarPanelModel, in bounds: NSRect, showsDetails: Bool) {
        NSColor.clear.setFill()
        bounds.fill()

        if showsDetails && !model.details.isEmpty {
            drawDetailMode(model: model)
        } else {
            drawCompactMode(model: model)
        }
        drawHealthIndicator(model.health)
    }

    // MARK: - Compact Primary Mode

    private static func drawCompactMode(model: TouchBarPanelModel) {
        drawAccentPill(for: model.accent)
        drawIdentityTitle(title: model.title, subtitleTag: model.subtitleTag, accent: model.accent)
        drawHairlineDivider(x: TouchBarMetrics.leftDividerX, color: TouchBarPalette.hairlineDivider)

        drawRow(model.row1, y: TouchBarMetrics.row1Y, accent: model.accent)
        drawRow(model.row2, y: TouchBarMetrics.row2Y, accent: model.accent)

        drawHairlineDivider(x: TouchBarMetrics.rightDividerX, color: TouchBarPalette.hairlineDivider)
        drawSummaryColumn(row1: model.summaryRow1, row2: model.summaryRow2)
    }

    // MARK: - Detail Expanded Mode

    private static func drawDetailMode(model: TouchBarPanelModel) {
        drawAccentPill(for: model.accent)

        let entries = Array(model.details.prefix(TouchBarMetrics.maxDetailColumns))
        let count = entries.count
        if count > 0 {
            let gap = TouchBarMetrics.detailColumnGap
            let totalGap = CGFloat(max(0, count - 1)) * gap
            let colWidth = floor((TouchBarMetrics.detailZoneWidth - totalGap) / CGFloat(count))

            for (index, entry) in entries.enumerated() {
                let colX = TouchBarMetrics.detailZoneX + CGFloat(index) * (colWidth + gap)
                drawDetailColumn(entry, x: colX, width: colWidth)
                if index < count - 1 {
                    let dividerX = colX + colWidth + gap * 0.5
                    drawHairlineDivider(x: dividerX, color: TouchBarPalette.detailDivider)
                }
            }
        }

        drawHairlineDivider(x: TouchBarMetrics.rightDividerX, color: TouchBarPalette.hairlineDivider)
        if let badge = normalizedEffortBadge(model.effortBadge) {
            let layout = detailEffortBadgeLayout(badge: badge)
            drawSummaryColumn(row1: model.detailSummary1, row2: model.detailSummary2, maxWidth: layout.summaryMaxWidth)
            drawEffortBadge(label: layout.label, layout: layout, accent: model.accent)
        } else {
            drawSummaryColumn(row1: model.detailSummary1, row2: model.detailSummary2)
        }
    }

    private static func drawDetailColumn(_ entry: PanelDetailEntry, x: CGFloat, width: CGFloat) {
        let padding = TouchBarMetrics.detailCellHorizontalPadding
        let innerX = x + padding
        let innerWidth = max(20, width - padding * 2)
        let valueColor = entry.usedPercent != nil
            ? TouchBarPalette.quotaTextColor(usedPercent: entry.usedPercent)
            : TouchBarPalette.primaryText

        if entry.subtitle.isEmpty {
            drawText(
                entry.title,
                in: NSRect(x: innerX, y: 0.6, width: innerWidth, height: 14.2),
                font: TouchBarTypography.detailTitle,
                color: TouchBarPalette.secondaryText,
                alignment: .left,
                lineBreakMode: .byTruncatingTail
            )
            drawText(
                entry.value,
                in: NSRect(x: innerX, y: 15.0, width: innerWidth, height: 14.8),
                font: TouchBarTypography.detailValue,
                color: valueColor,
                alignment: .left,
                lineBreakMode: .byTruncatingTail
            )
        } else {
            let measuredValueWidth = ceil(
                (entry.value as NSString).size(withAttributes: [.font: TouchBarTypography.detailValue]).width
            )
            let valueWidth = min(innerWidth * 0.56, max(24, measuredValueWidth + 2))
            let titleWidth = max(14, innerWidth - valueWidth - 4)

            drawText(
                entry.title,
                in: NSRect(x: innerX, y: 0.8, width: titleWidth, height: 14.2),
                font: TouchBarTypography.detailTitle,
                color: TouchBarPalette.secondaryText,
                alignment: .left,
                lineBreakMode: .byTruncatingTail
            )
            drawText(
                entry.value,
                in: NSRect(x: innerX + innerWidth - valueWidth, y: 0.5, width: valueWidth, height: 14.5),
                font: TouchBarTypography.detailValue,
                color: valueColor,
                alignment: .right,
                lineBreakMode: .byClipping
            )
            drawText(
                entry.subtitle,
                in: NSRect(x: innerX, y: 15.8, width: innerWidth, height: 13.8),
                font: TouchBarTypography.detailSubtitle,
                color: TouchBarPalette.secondaryText,
                alignment: .left,
                lineBreakMode: .byTruncatingTail
            )
        }
    }

    // MARK: - Identity & Dividers

    private static func drawAccentPill(for accent: HarnessAccent) {
        let rect = TouchBarMetrics.accentPillRect
        let color = TouchBarPalette.accentColor(for: accent)
        let path = NSBezierPath(
            roundedRect: rect,
            xRadius: TouchBarMetrics.accentPillRadius,
            yRadius: TouchBarMetrics.accentPillRadius
        )
        color.setFill()
        path.fill()

        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        TouchBarPalette.highlightTint(for: color, alpha: 0.45).setFill()
        NSRect(x: rect.minX, y: rect.minY, width: rect.width * 0.48, height: rect.height * 0.55).fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    struct StackedIdentityLayout {
        let titleFont: NSFont
        let titleRect: NSRect
        let measuredTitleWidth: CGFloat
        let pillRect: NSRect
        let tagTextRect: NSRect
    }

    static func stackedIdentityLayout(title: String, subtitleTag: String) -> StackedIdentityLayout {
        let isCompact = title.count >= 5
        let titleFont = isCompact ? TouchBarTypography.stackedCompactTitle : TouchBarTypography.stackedTitle
        let measuredTitleWidth = ceil(
            (title as NSString).size(withAttributes: [.font: titleFont]).width
        )
        let titleY = isCompact ? TouchBarMetrics.stackedCompactTitleY : TouchBarMetrics.stackedTitleY
        let titleRect = NSRect(
            x: TouchBarMetrics.stackedTitleX,
            y: titleY,
            width: TouchBarMetrics.stackedTitleMaxWidth,
            height: TouchBarMetrics.stackedTitleHeight
        )

        let tagFont = TouchBarTypography.subtitleTag
        let tagSize = (subtitleTag as NSString).size(withAttributes: [.font: tagFont])
        let pad = TouchBarMetrics.subtitlePillHorizontalPadding
        let rawPillWidth = ceil(tagSize.width) + pad * 2
        let pillWidth = min(
            TouchBarMetrics.stackedTitleMaxWidth,
            max(TouchBarMetrics.subtitlePillMinWidth, rawPillWidth)
        )
        let pillRect = NSRect(
            x: TouchBarMetrics.stackedTitleX,
            y: TouchBarMetrics.subtitlePillY,
            width: pillWidth,
            height: TouchBarMetrics.subtitlePillHeight
        )

        let capCenterOffset = tagFont.ascender - tagFont.capHeight * 0.5
        let tagTextHeight = ceil(tagSize.height)
        let tagTextY = pillRect.midY - capCenterOffset - 0.15
        let innerPadding = min(pad, max(2.0, (pillRect.width - ceil(tagSize.width)) * 0.5))
        let tagTextRect = NSRect(
            x: pillRect.minX + innerPadding,
            y: tagTextY,
            width: max(8.0, pillRect.width - innerPadding * 2),
            height: tagTextHeight
        )

        return StackedIdentityLayout(
            titleFont: titleFont,
            titleRect: titleRect,
            measuredTitleWidth: measuredTitleWidth,
            pillRect: pillRect,
            tagTextRect: tagTextRect
        )
    }

    private static func drawIdentityTitle(title: String, subtitleTag: String?, accent: HarnessAccent) {
        if let tag = subtitleTag?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty {
            let layout = stackedIdentityLayout(title: title, subtitleTag: tag)
            drawText(
                title,
                in: layout.titleRect,
                font: layout.titleFont,
                color: TouchBarPalette.primaryText,
                alignment: .left,
                lineBreakMode: .byTruncatingTail
            )

            let fillPath = NSBezierPath(
                roundedRect: layout.pillRect,
                xRadius: TouchBarMetrics.subtitlePillRadius,
                yRadius: TouchBarMetrics.subtitlePillRadius
            )
            TouchBarPalette.subtitleBadgeFill(for: accent).setFill()
            fillPath.fill()

            let strokeRect = layout.pillRect.insetBy(dx: 0.375, dy: 0.375)
            let strokeRadius = max(1.0, TouchBarMetrics.subtitlePillRadius - 0.375)
            let strokePath = NSBezierPath(
                roundedRect: strokeRect,
                xRadius: strokeRadius,
                yRadius: strokeRadius
            )
            TouchBarPalette.subtitleBadgeStroke(for: accent).setStroke()
            strokePath.lineWidth = 0.75
            strokePath.stroke()

            drawText(
                tag,
                in: layout.tagTextRect,
                font: TouchBarTypography.subtitleTag,
                color: TouchBarPalette.subtitleBadgeText(for: accent),
                alignment: .center,
                lineBreakMode: .byTruncatingTail
            )
        } else {
            let isCompact = title.count >= 5
            let titleFont = isCompact ? TouchBarTypography.compactTitle : TouchBarTypography.title
            var rect = TouchBarMetrics.titleRect
            if isCompact { rect.origin.y = 6.7 }
            drawText(
                title,
                in: rect,
                font: titleFont,
                color: TouchBarPalette.primaryText,
                alignment: .left,
                lineBreakMode: .byTruncatingTail
            )
        }
    }

    private static func drawHairlineDivider(x: CGFloat, color: NSColor) {
        color.setFill()
        NSRect(
            x: x,
            y: TouchBarMetrics.dividerY,
            width: TouchBarMetrics.dividerWidth,
            height: TouchBarMetrics.dividerHeight
        ).fill()
    }

    private static func drawSummaryColumn(
        row1: String,
        row2: String,
        maxWidth: CGFloat = TouchBarMetrics.summaryWidth
    ) {
        drawText(
            row1,
            in: NSRect(x: TouchBarMetrics.summaryX, y: TouchBarMetrics.row1Y + 0.4, width: maxWidth, height: TouchBarMetrics.rowHeight),
            font: TouchBarTypography.summary,
            color: TouchBarPalette.primaryText,
            alignment: .left,
            lineBreakMode: .byTruncatingTail
        )
        drawText(
            row2,
            in: NSRect(x: TouchBarMetrics.summaryX, y: TouchBarMetrics.row2Y + 0.4, width: maxWidth, height: TouchBarMetrics.rowHeight),
            font: TouchBarTypography.summary,
            color: TouchBarPalette.primaryText,
            alignment: .left,
            lineBreakMode: .byTruncatingTail
        )
    }

    struct EffortBadgeLayout {
        let label: String
        let measuredTextWidth: CGFloat
        let pillRect: NSRect
        let textRect: NSRect
        let summaryMaxWidth: CGFloat
    }

    private static func normalizedEffortBadge(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed.uppercased()
    }

    static func detailEffortBadgeLayout(badge: String) -> EffortBadgeLayout {
        let label = badge.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let font = TouchBarTypography.effortBadge
        let textSize = (label as NSString).size(withAttributes: [.font: font])
        let measuredTextWidth = ceil(textSize.width)
        let pad = TouchBarMetrics.effortPillHorizontalPadding
        let pillWidth = min(
            TouchBarMetrics.effortPillMaxWidth,
            max(TouchBarMetrics.effortPillMinWidth, measuredTextWidth + pad * 2)
        )
        let rightEdge = TouchBarMetrics.summaryX + TouchBarMetrics.summaryWidth
        let pillHeight = TouchBarMetrics.effortPillHeight
        let pillY = (TouchBarMetrics.canvasSize.height - pillHeight) * 0.5
        let pillRect = NSRect(
            x: rightEdge - pillWidth,
            y: pillY,
            width: pillWidth,
            height: pillHeight
        )

        let capCenterOffset = font.ascender - font.capHeight * 0.5
        let textHeight = ceil(textSize.height)
        let textY = pillRect.midY - capCenterOffset - 0.15
        let innerPadding = min(pad, max(2.0, (pillRect.width - measuredTextWidth) * 0.5))
        let textRect = NSRect(
            x: pillRect.minX + innerPadding,
            y: textY,
            width: max(8.0, pillRect.width - innerPadding * 2),
            height: textHeight
        )
        let summaryMaxWidth = max(
            48.0,
            pillRect.minX - TouchBarMetrics.summaryX - TouchBarMetrics.effortPillSummaryGap
        )
        return EffortBadgeLayout(
            label: label,
            measuredTextWidth: measuredTextWidth,
            pillRect: pillRect,
            textRect: textRect,
            summaryMaxWidth: summaryMaxWidth
        )
    }

    private static func drawEffortBadge(label: String, layout: EffortBadgeLayout, accent: HarnessAccent) {
        let fillPath = NSBezierPath(
            roundedRect: layout.pillRect,
            xRadius: TouchBarMetrics.effortPillRadius,
            yRadius: TouchBarMetrics.effortPillRadius
        )
        TouchBarPalette.effortBadgeFill(for: accent).setFill()
        fillPath.fill()

        let strokeRect = layout.pillRect.insetBy(dx: 0.375, dy: 0.375)
        let strokeRadius = max(1.0, TouchBarMetrics.effortPillRadius - 0.375)
        let strokePath = NSBezierPath(
            roundedRect: strokeRect,
            xRadius: strokeRadius,
            yRadius: strokeRadius
        )
        TouchBarPalette.effortBadgeStroke(for: accent).setStroke()
        strokePath.lineWidth = 0.75
        strokePath.stroke()

        drawText(
            label,
            in: layout.textRect,
            font: TouchBarTypography.effortBadge,
            color: TouchBarPalette.effortBadgeText(for: accent),
            alignment: .center,
            lineBreakMode: .byTruncatingTail
        )
    }

    // MARK: - Row Content Rendering

    private static func drawRow(_ row: PanelRowContent, y: CGFloat, accent: HarnessAccent) {
        switch row {
        case let .quotaBar(label, usedPercent, resetsAt, valueOverride):
            drawText(
                label,
                in: NSRect(x: TouchBarMetrics.labelX, y: y, width: TouchBarMetrics.labelWidth, height: TouchBarMetrics.rowHeight),
                font: TouchBarTypography.label,
                color: TouchBarPalette.primaryText,
                alignment: .left,
                lineBreakMode: .byClipping
            )
            drawSegmentedBar(
                x: TouchBarMetrics.barX,
                y: y + TouchBarMetrics.barVerticalOffset,
                usedPercent: usedPercent
            )
            let valueText = valueOverride ?? UsageFormatting.balanceLabel(usedPercent: usedPercent)
            let valueColor = valueOverride != nil
                ? TouchBarPalette.primaryText
                : TouchBarPalette.quotaTextColor(usedPercent: usedPercent)
            drawText(
                valueText,
                in: NSRect(x: TouchBarMetrics.valueX, y: y, width: TouchBarMetrics.valueWidth, height: TouchBarMetrics.rowHeight),
                font: TouchBarTypography.value,
                color: valueColor,
                alignment: .right,
                lineBreakMode: .byClipping
            )
            if let resetsAt, resetsAt > 0 {
                drawText(
                    UsageFormatting.resetLabel(resetsAt),
                    in: NSRect(x: TouchBarMetrics.dateX, y: y + 1.1, width: TouchBarMetrics.dateWidth, height: TouchBarMetrics.rowHeight),
                    font: TouchBarTypography.date,
                    color: TouchBarPalette.secondaryText,
                    alignment: .left,
                    lineBreakMode: .byClipping
                )
            } else if usedPercent == nil {
                drawText(
                    "--/-- --:--",
                    in: NSRect(x: TouchBarMetrics.dateX, y: y + 1.1, width: TouchBarMetrics.dateWidth, height: TouchBarMetrics.rowHeight),
                    font: TouchBarTypography.date,
                    color: TouchBarPalette.tertiaryText,
                    alignment: .left,
                    lineBreakMode: .byClipping
                )
            }

        case let .tickets(label, availableCount, expiresAt):
            drawText(
                label,
                in: NSRect(x: TouchBarMetrics.labelX, y: y, width: TouchBarMetrics.labelWidth, height: TouchBarMetrics.rowHeight),
                font: TouchBarTypography.label,
                color: TouchBarPalette.primaryText,
                alignment: .left,
                lineBreakMode: .byClipping
            )
            drawResetCreditTickets(
                x: TouchBarMetrics.barX,
                y: y + TouchBarMetrics.barVerticalOffset - 0.1,
                availableCount: availableCount,
                expiresAt: expiresAt,
                accent: accent
            )
            let countColor: NSColor
            if availableCount == nil {
                countColor = TouchBarPalette.tertiaryText
            } else if (availableCount ?? 0) == 0 {
                countColor = TouchBarPalette.secondaryText
            } else if isExpiringSoon(expiresAt) {
                countColor = TouchBarPalette.warningAmber
            } else {
                countColor = TouchBarPalette.primaryText
            }
            drawText(
                UsageFormatting.resetCreditCountLabel(availableCount),
                in: NSRect(x: TouchBarMetrics.valueX, y: y, width: TouchBarMetrics.valueWidth, height: TouchBarMetrics.rowHeight),
                font: TouchBarTypography.value,
                color: countColor,
                alignment: .right,
                lineBreakMode: .byClipping
            )
            drawText(
                UsageFormatting.resetLabel(expiresAt),
                in: NSRect(x: TouchBarMetrics.dateX, y: y + 1.1, width: TouchBarMetrics.dateWidth, height: TouchBarMetrics.rowHeight),
                font: TouchBarTypography.date,
                color: expiresAt == nil ? TouchBarPalette.tertiaryText : TouchBarPalette.secondaryText,
                alignment: .left,
                lineBreakMode: .byClipping
            )

        case let .metricBar(label, fillRatio, primaryText, secondaryText):
            drawText(
                label,
                in: NSRect(x: TouchBarMetrics.labelX, y: y, width: TouchBarMetrics.labelWidth, height: TouchBarMetrics.rowHeight),
                font: TouchBarTypography.label,
                color: TouchBarPalette.primaryText,
                alignment: .left,
                lineBreakMode: .byClipping
            )
            drawContinuousMetricBar(
                x: TouchBarMetrics.barX,
                y: y + TouchBarMetrics.metricTrackVerticalOffset,
                fillRatio: fillRatio,
                accent: accent
            )
            drawText(
                primaryText,
                in: NSRect(x: TouchBarMetrics.metricPrimaryX, y: y + 0.4, width: TouchBarMetrics.metricPrimaryWidth, height: TouchBarMetrics.rowHeight),
                font: TouchBarTypography.metricPrimary,
                color: primaryText == "--" ? TouchBarPalette.tertiaryText : TouchBarPalette.primaryText,
                alignment: .right,
                lineBreakMode: .byTruncatingTail
            )
            if !secondaryText.isEmpty {
                drawText(
                    secondaryText,
                    in: NSRect(x: TouchBarMetrics.metricSecondaryX, y: y + 1.2, width: TouchBarMetrics.metricSecondaryWidth, height: TouchBarMetrics.rowHeight),
                    font: TouchBarTypography.metricSecondary,
                    color: TouchBarPalette.secondaryText,
                    alignment: .left,
                    lineBreakMode: .byTruncatingTail
                )
            }
        }
    }

    // MARK: - Precision Gauges & Tickets

    private static func drawSegmentedBar(x: CGFloat, y: CGFloat, usedPercent: Double?) {
        let remaining = UsageFormatting.remainingPercent(usedPercent: usedPercent) ?? 0
        let segments = TouchBarMetrics.segmentCount
        let segW = TouchBarMetrics.segmentWidth
        let segH = TouchBarMetrics.segmentHeight
        let gap = TouchBarMetrics.segmentGap
        let segmentValue = 100.0 / Double(segments)
        let hasValue = usedPercent != nil
        let isHealthy = remaining > 30
        let fillColor = TouchBarPalette.quotaFillColor(remainingPercent: remaining)

        for index in 0..<segments {
            let left = x + CGFloat(index) * (segW + gap)
            let rect = NSRect(x: left, y: y, width: segW, height: segH)
            let path = NSBezierPath(roundedRect: rect, xRadius: segH / 2, yRadius: segH / 2)

            TouchBarPalette.trackFill.setFill()
            path.fill()
            TouchBarPalette.trackStroke.withAlphaComponent(hasValue ? 0.86 : 0.55).setStroke()
            path.lineWidth = 0.75
            path.stroke()

            guard hasValue else { continue }
            let start = Double(index) * segmentValue
            let end = Double(index + 1) * segmentValue
            let fillRatio: Double
            if remaining <= start {
                fillRatio = 0
            } else if remaining >= end {
                fillRatio = 1
            } else {
                fillRatio = (remaining - start) / segmentValue
            }
            guard fillRatio > 0 else { continue }

            let fillWidth = max(1.4, segW * CGFloat(fillRatio))
            let clippedWidth = min(segW, fillWidth)
            let fillRect = NSRect(x: left, y: y, width: clippedWidth, height: segH)

            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            fillColor.setFill()
            fillRect.fill()

            let specularWidth = max(0, clippedWidth - 2.6)
            if specularWidth > 0.5 {
                let highlightRect = NSRect(
                    x: left + 1.3,
                    y: y + 1.0,
                    width: specularWidth,
                    height: segH * 0.32
                )
                let specularColor = isHealthy
                    ? TouchBarPalette.healthySpecular
                    : TouchBarPalette.highlightTint(for: fillColor, alpha: 0.45)
                specularColor.setFill()
                NSBezierPath(
                    roundedRect: highlightRect,
                    xRadius: highlightRect.height / 2,
                    yRadius: highlightRect.height / 2
                ).fill()
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private static func drawContinuousMetricBar(x: CGFloat, y: CGFloat, fillRatio: Double?, accent: HarnessAccent) {
        let trackW = TouchBarMetrics.metricTrackWidth
        let trackH = TouchBarMetrics.metricTrackHeight
        let rect = NSRect(x: x, y: y, width: trackW, height: trackH)
        let path = NSBezierPath(roundedRect: rect, xRadius: trackH / 2, yRadius: trackH / 2)

        TouchBarPalette.trackFill.setFill()
        path.fill()
        TouchBarPalette.trackStroke.withAlphaComponent(0.82).setStroke()
        path.lineWidth = 0.75
        path.stroke()

        // Subtle quartile calibration hairlines inside track
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        TouchBarPalette.trackTick.setFill()
        for fraction in [0.25, 0.5, 0.75] as [CGFloat] {
            let tickX = x + trackW * fraction
            NSRect(x: tickX, y: y + 1.0, width: 0.7, height: trackH - 2.0).fill()
        }

        let accentColor = TouchBarPalette.accentColor(for: accent)
        if let ratio = fillRatio, ratio.isFinite {
            let clamped = max(0, min(1, ratio))
            if clamped > 0 {
                let fillWidth = max(4.0, trackW * CGFloat(clamped))
                let fillRect = NSRect(x: x, y: y, width: min(trackW, fillWidth), height: trackH)
                accentColor.setFill()
                fillRect.fill()

                let specularWidth = max(0, min(trackW, fillWidth) - 2.4)
                if specularWidth > 1 {
                    let highlightRect = NSRect(
                        x: x + 1.2,
                        y: y + 0.9,
                        width: specularWidth,
                        height: trackH * 0.34
                    )
                    TouchBarPalette.highlightTint(for: accentColor, alpha: 0.55).setFill()
                    NSBezierPath(
                        roundedRect: highlightRect,
                        xRadius: highlightRect.height / 2,
                        yRadius: highlightRect.height / 2
                    ).fill()
                }
            }
        } else {
            // Subtle accent cap indicator for metric rows without a bounded ratio (e.g. raw cost)
            accentColor.withAlphaComponent(0.75).setFill()
            NSRect(x: x, y: y, width: 5.0, height: trackH).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func drawResetCreditTickets(
        x: CGFloat,
        y: CGFloat,
        availableCount: Int?,
        expiresAt: Int?,
        accent: HarnessAccent
    ) {
        let count = max(0, availableCount ?? 0)
        let visibleCount = min(count, TouchBarMetrics.maxVisibleTickets)
        let ticketW = TouchBarMetrics.ticketWidth
        let ticketH = TouchBarMetrics.ticketHeight
        let gap = TouchBarMetrics.ticketGap

        if availableCount == nil || count == 0 {
            let rect = NSRect(x: x, y: y, width: ticketW, height: ticketH)
            let path = NSBezierPath(roundedRect: rect, xRadius: 2.4, yRadius: 2.4)
            TouchBarPalette.trackFill.setFill()
            path.fill()
            TouchBarPalette.trackStroke.withAlphaComponent(availableCount == nil ? 0.55 : 0.38).setStroke()
            path.lineWidth = 0.8
            path.stroke()
            return
        }

        let color: NSColor = isExpiringSoon(expiresAt)
            ? TouchBarPalette.warningAmber
            : TouchBarPalette.accentColor(for: accent)
        let shimmer = TouchBarPalette.highlightTint(for: color, alpha: 0.44)

        for index in 0..<visibleCount {
            let left = x + CGFloat(index) * (ticketW + gap)
            let rect = NSRect(x: left, y: y, width: ticketW, height: ticketH)
            let path = NSBezierPath(roundedRect: rect, xRadius: 2.3, yRadius: 2.3)

            color.withAlphaComponent(0.18).setFill()
            path.fill()
            color.withAlphaComponent(0.84).setStroke()
            path.lineWidth = 0.85
            path.stroke()

            // Stub perforation hairline
            color.withAlphaComponent(0.55).setStroke()
            let stubX = left + 7.0
            let divider = NSBezierPath()
            divider.move(to: NSPoint(x: stubX, y: y + 1.6))
            divider.line(to: NSPoint(x: stubX, y: y + ticketH - 1.6))
            divider.lineWidth = 0.75
            let dashPattern: [CGFloat] = [1.4, 1.1]
            divider.setLineDash(dashPattern, count: 2, phase: 0)
            divider.stroke()

            // Top specular strip on ticket body
            shimmer.setFill()
            NSBezierPath(
                roundedRect: NSRect(x: left + 9.6, y: y + 1.25, width: ticketW - 12.2, height: 1.35),
                xRadius: 0.65,
                yRadius: 0.65
            ).fill()
        }

        if count > visibleCount {
            let plusX = x + CGFloat(visibleCount) * (ticketW + gap) - gap + 4
            drawText(
                "+\(count - visibleCount)",
                in: NSRect(x: plusX, y: y - 3.6, width: 24, height: 15),
                font: TouchBarTypography.date,
                color: color,
                alignment: .left,
                lineBreakMode: .byClipping
            )
        }
    }

    private static func isExpiringSoon(_ expiresAt: Int?) -> Bool {
        guard let expiresAt, expiresAt > 0 else { return false }
        return TimeInterval(expiresAt) - Date().timeIntervalSince1970 <= 24 * 60 * 60
    }

    // MARK: - Health Indicator (Top-Right)

    private static func drawHealthIndicator(_ health: PanelHealth) {
        switch health {
        case .live:
            return
        case .loading:
            let baseX: CGFloat = 702
            for index in 0..<3 {
                let alpha = 0.26 + CGFloat(index) * 0.28
                TouchBarPalette.primaryText.withAlphaComponent(alpha).setFill()
                NSBezierPath(
                    ovalIn: NSRect(x: baseX + CGFloat(index) * 5.0, y: 13.6, width: 2.4, height: 2.4)
                ).fill()
            }
        case .stale:
            drawStatusDot(color: TouchBarPalette.staleDot)
        case .error:
            drawStatusDot(color: TouchBarPalette.errorDot)
        }
    }

    private static func drawStatusDot(color: NSColor) {
        color.withAlphaComponent(0.28).setFill()
        NSBezierPath(ovalIn: NSRect(x: 708.0, y: 3.5, width: 7.0, height: 7.0)).fill()
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: 709.0, y: 4.5, width: 5.0, height: 5.0)).fill()
    }

    // MARK: - Text Drawing

    private static func drawText(
        _ text: String,
        in rect: NSRect,
        font: NSFont,
        color: NSColor,
        alignment: NSTextAlignment,
        lineBreakMode: NSLineBreakMode
    ) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = lineBreakMode
        (text as NSString).draw(
            in: rect,
            withAttributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
        )
    }
}

final class UnifiedTouchBarView: NSView {
    var model: TouchBarPanelModel {
        didSet {
            guard model != oldValue else { return }
            let identityChanged = model.harness != oldValue.harness
                || model.title != oldValue.title
                || model.subtitleTag != oldValue.subtitleTag
            if model.details.isEmpty && showsDetails {
                showsDetails = false
            }
            updateAccessibility()
            if identityChanged {
                applySubtleCrossFade()
            }
            needsDisplay = true
        }
    }

    private(set) var showsDetails = false
    var onToggleDetails: ((Bool) -> Void)?

    private let tapButton = NSButton(frame: .zero)

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { TouchBarMetrics.canvasSize }

    init(
        frame frameRect: NSRect = NSRect(origin: .zero, size: TouchBarMetrics.canvasSize),
        model: TouchBarPanelModel = UsageSnapshot.placeholder.toPanelModel()
    ) {
        self.model = model
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        tapButton.frame = bounds
        tapButton.title = ""
        tapButton.isTransparent = true
        tapButton.isBordered = false
        tapButton.autoresizingMask = [.width, .height]
        tapButton.target = self
        tapButton.action = #selector(toggleDetails)
        addSubview(tapButton)
        updateAccessibility()
    }

    required init?(coder: NSCoder) {
        self.model = UsageSnapshot.placeholder.toPanelModel()
        super.init(coder: coder)
    }

    @objc func toggleDetails() {
        guard !model.details.isEmpty else { return }
        showsDetails.toggle()
        applySubtleCrossFade()
        needsDisplay = true
        onToggleDetails?(showsDetails)
    }

    func setDetailsExpanded(_ expanded: Bool) {
        let next = expanded && !model.details.isEmpty
        guard showsDetails != next else { return }
        showsDetails = next
        applySubtleCrossFade()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        TouchBarPanelRenderer.draw(model: model, in: bounds, showsDetails: showsDetails)
    }

    private func updateAccessibility() {
        tapButton.isEnabled = !model.details.isEmpty
        var parts = [model.title]
        if let tag = model.subtitleTag?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty {
            parts.append(tag)
        }
        if let effort = model.effortBadge?.trimmingCharacters(in: .whitespacesAndNewlines), !effort.isEmpty {
            parts.append(effort.uppercased())
        }
        tapButton.setAccessibilityLabel("\(parts.joined(separator: " ")) 用量面板")
        toolTip = model.statusMessage
    }

    private func applySubtleCrossFade() {
        guard window != nil, alphaValue > 0, let layer else { return }
        let transition = CATransition()
        transition.type = .fade
        transition.duration = 0.14
        transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(transition, forKey: "unified.touchbar.crossfade")
    }
}
