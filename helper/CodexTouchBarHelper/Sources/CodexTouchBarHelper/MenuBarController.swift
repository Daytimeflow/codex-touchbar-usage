import AppKit
import CodexTouchBarCore

struct MenuBarHarnessEntry: Equatable {
    let health: PanelHealth
    let detail: String?
    let updatedAt: Int?
}

struct MenuBarStatus: Equatable {
    let activeFrontmost: HarnessID?
    let lockedHarness: HarnessID?         // nil = Auto follow frontmost app
    let displayedModel: TouchBarPanelModel?
    let accessibilityTrusted: Bool
    let harnessHealth: [HarnessID: MenuBarHarnessEntry]
    let showMenuBarQuota: Bool
    let menuBarQuotaMode: MenuBarQuotaMode

    init(
        activeFrontmost: HarnessID?,
        lockedHarness: HarnessID?,
        displayedModel: TouchBarPanelModel?,
        accessibilityTrusted: Bool,
        harnessHealth: [HarnessID: MenuBarHarnessEntry],
        showMenuBarQuota: Bool = true,
        menuBarQuotaMode: MenuBarQuotaMode = .remaining
    ) {
        self.activeFrontmost = activeFrontmost
        self.lockedHarness = lockedHarness
        self.displayedModel = displayedModel
        self.accessibilityTrusted = accessibilityTrusted
        self.harnessHealth = harnessHealth
        self.showMenuBarQuota = showMenuBarQuota
        self.menuBarQuotaMode = menuBarQuotaMode
    }
}

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let onSelectLock: (HarnessID?) -> Void
    private let onRefreshNow: () -> Void
    private let onOpenAccessibilitySettings: () -> Void
    private let onOpenLogsFolder: () -> Void
    private let onQuit: () -> Void
    private let onToggleMenuBarQuota: (Bool) -> Void
    private let onSelectMenuBarQuotaMode: (MenuBarQuotaMode) -> Void

    private var statusItem: NSStatusItem?
    private let menu = NSMenu()
    private var currentStatus = MenuBarStatus(
        activeFrontmost: nil,
        lockedHarness: nil,
        displayedModel: nil,
        accessibilityTrusted: true,
        harnessHealth: [:]
    )

    init(
        onSelectLock: @escaping (HarnessID?) -> Void,
        onRefreshNow: @escaping () -> Void,
        onOpenAccessibilitySettings: @escaping () -> Void,
        onOpenLogsFolder: @escaping () -> Void,
        onQuit: @escaping () -> Void,
        onToggleMenuBarQuota: @escaping (Bool) -> Void = { _ in },
        onSelectMenuBarQuotaMode: @escaping (MenuBarQuotaMode) -> Void = { _ in }
    ) {
        self.onSelectLock = onSelectLock
        self.onRefreshNow = onRefreshNow
        self.onOpenAccessibilitySettings = onOpenAccessibilitySettings
        self.onOpenLogsFolder = onOpenLogsFolder
        self.onQuit = onQuit
        self.onToggleMenuBarQuota = onToggleMenuBarQuota
        self.onSelectMenuBarQuotaMode = onSelectMenuBarQuotaMode
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
        rebuildMenu()
    }

    func start() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = Self.makeStatusBarIcon()
            button.imagePosition = .imageOnly
            button.setAccessibilityLabel("Touch Bar 用量监视器")
        }
        item.menu = menu
        statusItem = item
        updateStatusButton()
        rebuildMenu()
    }

    func stop() {
        guard let item = statusItem else { return }
        NSStatusBar.system.removeStatusItem(item)
        statusItem = nil
    }

    func update(status: MenuBarStatus) {
        guard status != currentStatus else { return }
        currentStatus = status
        updateStatusButton()
        rebuildMenu()
    }

    var statusHeaderTitle: String? {
        menu.items.first?.title
    }

    var menuItems: [NSMenuItem] {
        menu.items
    }

    var statusBarAttributedTitle: NSAttributedString? {
        Self.formattedStatusBarTitle(for: currentStatus)
    }

    var statusBarToolTip: String {
        Self.formattedStatusBarToolTip(for: currentStatus)
    }

    // MARK: - NSMenuDelegate

    func menuWillOpen(_ menu: NSMenu) {
        rebuildMenu()
    }

    // MARK: - Menu Construction

    private func updateStatusButton() {
        guard let button = statusItem?.button else { return }
        if let quota = Self.formattedStatusBarTitle(for: currentStatus) {
            let padded = NSMutableAttributedString(
                string: " ",
                attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .medium)]
            )
            padded.append(quota)
            button.attributedTitle = padded
            button.imagePosition = .imageLeading
            button.setAccessibilityLabel("Touch Bar 用量监视器 \(quota.string)")
        } else {
            button.attributedTitle = NSAttributedString(string: "")
            button.title = ""
            button.imagePosition = .imageOnly
            button.setAccessibilityLabel("Touch Bar 用量监视器")
        }
        button.toolTip = Self.formattedStatusBarToolTip(for: currentStatus)
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        // 1. Active Status Header
        let (headerTitle, usesRouteHeader) = Self.formattedHeader(for: currentStatus)

        let headerItem = NSMenuItem(title: headerTitle, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        headerItem.attributedTitle = NSAttributedString(
            string: headerTitle,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                .foregroundColor: NSColor.labelColor
            ]
        )
        menu.addItem(headerItem)

        if let model = currentStatus.displayedModel {
            let summary = usesRouteHeader
                ? "\(model.summaryRow1)  ·  \(model.summaryRow2)"
                : "\(model.title)  ·  \(model.summaryRow1)  ·  \(model.summaryRow2)"
            let summaryItem = NSMenuItem(title: summary, action: nil, keyEquivalent: "")
            summaryItem.isEnabled = false
            summaryItem.attributedTitle = NSAttributedString(
                string: summary,
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular),
                    .foregroundColor: NSColor.secondaryLabelColor
                ]
            )
            menu.addItem(summaryItem)

            if let message = model.statusMessage, !message.isEmpty,
               model.health == .stale || model.health == .error {
                let statusItem = NSMenuItem(title: message, action: nil, keyEquivalent: "")
                statusItem.isEnabled = false
                statusItem.image = Self.makeHealthDot(for: model.health)
                statusItem.attributedTitle = NSAttributedString(
                    string: message,
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 11.0, weight: .medium),
                        .foregroundColor: model.health == .error ? NSColor.systemRed : NSColor.systemOrange
                    ]
                )
                menu.addItem(statusItem)
            }
        }

        menu.addItem(.separator())

        // 2. Auto-Follow & Per-Harness Switcher + Health
        let autoItem = NSMenuItem(title: "自动跟随前台应用", action: #selector(selectAutoFollow), keyEquivalent: "")
        autoItem.target = self
        autoItem.state = currentStatus.lockedHarness == nil ? .on : .off
        menu.addItem(autoItem)

        let now = Int(Date().timeIntervalSince1970)
        for harness in HarnessID.allCases {
            let entry = currentStatus.harnessHealth[harness]
            let subtitle = Self.healthSubtitle(for: entry, now: now)
            let title = "\(Self.displayName(for: harness))  ·  \(subtitle)"
            let item = NSMenuItem(title: title, action: #selector(selectLockedHarness(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = harness.rawValue
            item.state = currentStatus.lockedHarness == harness ? .on : .off
            item.image = Self.makeHealthDot(for: entry?.health)
            item.toolTip = entry?.detail
            menu.addItem(item)
        }

        menu.addItem(.separator())

        // 3. Menu Bar Live Quota Controls
        let toggleQuotaItem = NSMenuItem(
            title: "菜单栏显示额度",
            action: #selector(toggleMenuBarQuota),
            keyEquivalent: ""
        )
        toggleQuotaItem.target = self
        toggleQuotaItem.state = currentStatus.showMenuBarQuota ? .on : .off
        menu.addItem(toggleQuotaItem)

        let remainingModeItem = NSMenuItem(
            title: "额度口径：显示剩余 %",
            action: #selector(selectRemainingQuotaMode),
            keyEquivalent: ""
        )
        remainingModeItem.target = self
        remainingModeItem.state = currentStatus.menuBarQuotaMode == .remaining ? .on : .off
        menu.addItem(remainingModeItem)

        let usedModeItem = NSMenuItem(
            title: "额度口径：显示已用 %",
            action: #selector(selectUsedQuotaMode),
            keyEquivalent: ""
        )
        usedModeItem.target = self
        usedModeItem.state = currentStatus.menuBarQuotaMode == .used ? .on : .off
        menu.addItem(usedModeItem)

        menu.addItem(.separator())

        // 4. Actions & System Diagnostics
        let refreshItem = NSMenuItem(title: "立即刷新", action: #selector(triggerRefreshNow), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let axTitle = currentStatus.accessibilityTrusted
            ? "ZCode 选型秒切（辅助功能）：已授权"
            : "ZCode 选型秒切（辅助功能）：未授权（仅免发消息需要）"
        let axItem = NSMenuItem(title: axTitle, action: #selector(triggerAccessibilitySettings), keyEquivalent: "")
        axItem.target = self
        axItem.image = Self.makeDotImage(
            color: currentStatus.accessibilityTrusted ? NSColor.systemGreen : NSColor.systemOrange
        )
        menu.addItem(axItem)

        let logsItem = NSMenuItem(title: "打开日志目录…", action: #selector(triggerOpenLogs), keyEquivalent: "")
        logsItem.target = self
        menu.addItem(logsItem)

        menu.addItem(.separator())

        // 5. Quit
        let quitItem = NSMenuItem(title: "退出 Touch Bar 助手", action: #selector(triggerQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    // MARK: - Actions

    @objc private func selectAutoFollow() {
        onSelectLock(nil)
    }

    @objc private func selectLockedHarness(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let harness = HarnessID(rawValue: raw) else { return }
        onSelectLock(harness)
    }

    @objc private func toggleMenuBarQuota() {
        onToggleMenuBarQuota(!currentStatus.showMenuBarQuota)
    }

    @objc private func selectRemainingQuotaMode() {
        onSelectMenuBarQuotaMode(.remaining)
    }

    @objc private func selectUsedQuotaMode() {
        onSelectMenuBarQuotaMode(.used)
    }

    @objc private func triggerRefreshNow() {
        onRefreshNow()
    }

    @objc private func triggerAccessibilitySettings() {
        onOpenAccessibilitySettings()
    }

    @objc private func triggerOpenLogs() {
        onOpenLogsFolder()
    }

    @objc private func triggerQuit() {
        onQuit()
    }

    // MARK: - Formatting & Icons

    static func formattedStatusBarTitle(for status: MenuBarStatus) -> NSAttributedString? {
        guard status.showMenuBarQuota,
              let summary = status.displayedModel?.menuBarQuotaSummary(mode: status.menuBarQuotaMode) else {
            return nil
        }
        let color: NSColor
        if summary.isCritical {
            color = .systemRed
        } else if summary.isStale {
            color = .secondaryLabelColor
        } else {
            color = .labelColor
        }
        return NSAttributedString(
            string: summary.text,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .medium),
                .foregroundColor: color
            ]
        )
    }

    static func formattedStatusBarToolTip(for status: MenuBarStatus) -> String {
        let modeText: String
        if let locked = status.lockedHarness {
            modeText = "已锁定 \(Self.displayName(for: locked))"
        } else if let frontmost = status.activeFrontmost {
            modeText = "跟随前台 \(Self.displayName(for: frontmost))"
        } else {
            modeText = "待机（自动跟随）"
        }
        if let model = status.displayedModel {
            let routeLabel = Self.panelRouteDetailLabel(for: model)
            return "Touch Bar 用量 · \(modeText)\n\(routeLabel): \(model.summaryRow1) · \(model.summaryRow2)"
        }
        return "Touch Bar 用量 · \(modeText)"
    }

    private static func normalizedText(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    static func panelRouteLabel(for model: TouchBarPanelModel) -> String {
        if let tag = normalizedText(model.subtitleTag) {
            return "\(model.title) → \(tag)"
        }
        if model.title.contains(" · ") {
            return model.title.replacingOccurrences(of: " · ", with: " → ")
        }
        if model.harness == .zcode, model.title != "ZCode" {
            return "ZCode → \(model.title)"
        }
        return model.title
    }

    static func panelRouteDetailLabel(for model: TouchBarPanelModel) -> String {
        var label = panelRouteLabel(for: model)
        if let effort = normalizedText(model.effortBadge) {
            label += " · \(effort)"
        }
        if let evidence = normalizedText(model.evidenceLabel) {
            label += "（\(evidence)）"
        }
        return label
    }

    private static func formattedHeader(for status: MenuBarStatus) -> (title: String, usesRouteHeader: Bool) {
        if let model = status.displayedModel {
            let hasExplicitTag = normalizedText(model.subtitleTag) != nil || model.title.contains(" · ")
            let effort = normalizedText(model.effortBadge)
            let evidence = normalizedText(model.evidenceLabel)
            if hasExplicitTag || effort != nil || evidence != nil {
                var routeText = panelRouteLabel(for: model)
                if let effort {
                    routeText += " · \(effort)"
                }
                var notes: [String] = []
                if let evidence {
                    notes.append(evidence)
                }
                if let locked = status.lockedHarness {
                    notes.append("已锁定")
                    if let frontmost = status.activeFrontmost, frontmost != locked {
                        notes.append("前台: \(Self.shortName(for: frontmost))")
                    }
                }
                let header = notes.isEmpty
                    ? "当前面板：\(routeText)"
                    : "当前面板：\(routeText)（\(notes.joined(separator: " · "))）"
                return (header, true)
            }
        }

        if let locked = status.lockedHarness {
            if let frontmost = status.activeFrontmost, frontmost != locked {
                return ("当前锁定: \(Self.displayName(for: locked))（前台: \(Self.shortName(for: frontmost))）", false)
            }
            return ("当前锁定: \(Self.displayName(for: locked))", false)
        }
        if let frontmost = status.activeFrontmost {
            return ("当前跟随: \(Self.displayName(for: frontmost))", false)
        }
        return ("自动跟随 · 未检测到受支持应用", false)
    }

    private static func displayName(for harness: HarnessID) -> String {
        switch harness {
        case .codex: return "Codex / ChatGPT"
        case .zcode: return "ZCode (GLM / Go / GOAT)"
        case .dsh: return "DeepSeek Harness (DSH)"
        case .opencode: return "OpenCode"
        case .claude: return "Claude"
        case .antigravity: return "Antigravity"
        }
    }

    private static func shortName(for harness: HarnessID) -> String {
        switch harness {
        case .codex: return "Codex"
        case .zcode: return "ZCode"
        case .dsh: return "DSH"
        case .opencode: return "OpenCode"
        case .claude: return "Claude"
        case .antigravity: return "Antigravity"
        }
    }

    private static func healthSubtitle(for entry: MenuBarHarnessEntry?, now: Int) -> String {
        guard let entry else { return "待机" }
        let age = entry.updatedAt.map { relativeAge(from: $0, now: now) }
        switch entry.health {
        case .live:
            return age ?? "正常"
        case .loading:
            return "加载中…"
        case .stale:
            return age.map { "陈旧 (\($0))" } ?? "数据陈旧"
        case .error:
            return "异常"
        }
    }

    private static func relativeAge(from timestamp: Int, now: Int) -> String {
        let delta = max(0, now - timestamp)
        if delta < 15 { return "刚刚" }
        if delta < 60 { return "\(delta)秒前" }
        if delta < 3_600 { return "\(delta / 60)分钟前" }
        if delta < 86_400 { return "\(delta / 3_600)小时前" }
        return "\(delta / 86_400)天前"
    }

    private static func makeStatusBarIcon() -> NSImage {
        let symbolNames = ["gauge.with.dots.needle.67percent", "gauge.medium", "gauge"]
        for name in symbolNames {
            if let symbol = NSImage(systemSymbolName: name, accessibilityDescription: "Touch Bar 用量") {
                symbol.isTemplate = true
                return symbol
            }
        }
        // Crisp 18x18 template fallback vector icon (miniature Touch Bar instrument strip)
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setStroke()
            NSColor.black.setFill()
            let frame = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 4.0, width: 15.0, height: 10.0), xRadius: 2.6, yRadius: 2.6)
            frame.lineWidth = 1.3
            frame.stroke()
            NSBezierPath(roundedRect: NSRect(x: 3.6, y: 9.8, width: 8.6, height: 1.9), xRadius: 0.95, yRadius: 0.95).fill()
            NSBezierPath(roundedRect: NSRect(x: 3.6, y: 6.3, width: 5.4, height: 1.9), xRadius: 0.95, yRadius: 0.95).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func makeHealthDot(for health: PanelHealth?) -> NSImage {
        switch health {
        case .live:
            return makeDotImage(color: NSColor(srgbRed: 0.28, green: 0.84, blue: 0.42, alpha: 1.0))
        case .loading:
            return makeDotImage(color: NSColor(srgbRed: 0.56, green: 0.62, blue: 0.68, alpha: 0.85))
        case .stale:
            return makeDotImage(color: TouchBarPalette.staleDot)
        case .error:
            return makeDotImage(color: TouchBarPalette.errorDot)
        case nil:
            return makeDotImage(color: NSColor(white: 0.52, alpha: 0.45))
        }
    }

    private static func makeDotImage(color: NSColor) -> NSImage {
        let size = NSSize(width: 8, height: 8)
        let image = NSImage(size: size, flipped: false) { _ in
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: 1.0, y: 1.0, width: 6.0, height: 6.0)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}
