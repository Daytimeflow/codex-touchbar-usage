import AppKit
import CodexTouchBarCore
import QuartzCore

private final class TouchBarContentView: NSView {
    override var intrinsicContentSize: NSSize { TouchBarMetrics.canvasSize }
}

@MainActor
final class TouchBarController: NSObject, NSTouchBarDelegate {
    private let usesSystemTouchBar: Bool
    private let itemIdentifier = NSTouchBarItem.Identifier("codex.touchbar.usage.item")
    private let trayIdentifier = "codex.touchbar.usage.tray" as NSString
    private let fadeInDuration: TimeInterval = 0.28
    private let fadeOutDuration: TimeInterval = 0.22

    private lazy var unifiedView: UnifiedTouchBarView = {
        let view = UnifiedTouchBarView(
            frame: NSRect(origin: .zero, size: TouchBarMetrics.canvasSize),
            model: codexPanelModel()
        )
        view.onToggleDetails = { [weak self] expanded in
            self?.onToggleDetails?(expanded)
        }
        return view
    }()

    private lazy var hostView: NSView = {
        let view = TouchBarContentView(frame: NSRect(origin: .zero, size: TouchBarMetrics.canvasSize))
        view.wantsLayer = true
        unifiedView.alphaValue = 1
        view.addSubview(unifiedView)
        view.alphaValue = 0
        return view
    }()

    private lazy var touchBar: NSTouchBar = {
        let touchBar = NSTouchBar()
        touchBar.delegate = self
        touchBar.defaultItemIdentifiers = [itemIdentifier]
        touchBar.customizationIdentifier = NSTouchBar.CustomizationIdentifier("codex.touchbar.usage")
        return touchBar
    }()

    private(set) var target: ForegroundTarget = .codex
    private(set) var activeHarness: HarnessID?
    private(set) var isPresented = false
    var onToggleDetails: ((Bool) -> Void)?

    // Legacy state kept for backward-compatible AppDelegate & test callers
    private var codexSnapshot: UsageSnapshot = .placeholder
    private var codexTitle = "Codex"
    private var codexError: String?
    private var zcodeSnapshot: ZCodeUsageSnapshot = .placeholder
    private var zcodeLastKnownProvider: ZCodeProvider = .glm

    private var animationGeneration = 0
    private var showWorkItem: DispatchWorkItem?
    private var hideWorkItem: DispatchWorkItem?

    init(usesSystemTouchBar: Bool = true) {
        self.usesSystemTouchBar = usesSystemTouchBar
        super.init()
    }

    // MARK: - Primary Unified v0.4.0 API

    func show(model: TouchBarPanelModel, target next: ForegroundTarget? = nil) {
        let previousHarness = activeHarness
        activeHarness = model.harness
        target = next ?? ForegroundTarget(harness: model.harness)

        _ = hostView
        if previousHarness != nil && previousHarness != model.harness {
            unifiedView.setDetailsExpanded(false)
        }
        unifiedView.model = model
        presentAndFadeIn()
    }

    func update(model: TouchBarPanelModel) {
        activeHarness = model.harness
        guard unifiedView.model != model else { return }
        unifiedView.model = model
        if isPresented {
            unifiedView.needsDisplay = true
        }
    }

    func setDetailsExpanded(_ expanded: Bool) {
        unifiedView.setDetailsExpanded(expanded)
    }

    // MARK: - Lifecycle

    func show(for next: ForegroundTarget = .codex) {
        let previousTarget = target
        target = next
        _ = hostView

        if next == .codex {
            if previousTarget != .codex { unifiedView.setDetailsExpanded(false) }
            activeHarness = .codex
            unifiedView.model = codexPanelModel()
        } else if next == .zcode {
            if previousTarget != .zcode { unifiedView.setDetailsExpanded(false) }
            activeHarness = .zcode
            unifiedView.model = zcodePanelModel()
        } else if next == .none {
            hideAnimated()
            return
        }

        presentAndFadeIn()
    }

    func hideAnimated() {
        showWorkItem?.cancel()
        hideWorkItem?.cancel()
        animationGeneration += 1
        let expected = animationGeneration
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.animationGeneration == expected else { return }
                self.dismissSystemModalTouchBar()
            }
        }
        hideWorkItem = work

        animateOpacity(to: 0, duration: fadeOutDuration, timing: CAMediaTimingFunction(name: .easeInEaseOut))
        // Background Touch Bar animations do not always deliver completion callbacks.
        DispatchQueue.main.asyncAfter(deadline: .now() + fadeOutDuration + 0.03, execute: work)
    }

    func hideImmediately() {
        showWorkItem?.cancel()
        hideWorkItem?.cancel()
        animationGeneration += 1
        hostView.alphaValue = 0
        dismissSystemModalTouchBar()
    }

    // MARK: - Backward-Compatible Legacy API

    func update(_ snapshot: UsageSnapshot) {
        guard codexSnapshot != snapshot || codexError != nil else { return }
        codexSnapshot = snapshot
        codexError = nil
        if target == .codex {
            activeHarness = .codex
            unifiedView.model = codexPanelModel()
            if isPresented {
                hostView.alphaValue = 1
                unifiedView.needsDisplay = true
            }
        }
    }

    func setCodexTitle(_ title: String) {
        guard codexTitle != title else { return }
        codexTitle = title
        if target == .codex {
            unifiedView.model = codexPanelModel()
        }
    }

    func update(_ snapshot: ZCodeUsageSnapshot) {
        var previous = zcodeSnapshot
        previous.fetchedAt = snapshot.fetchedAt
        guard previous != snapshot else { return }
        zcodeSnapshot = snapshot
        if snapshot.provider != .unknown {
            zcodeLastKnownProvider = snapshot.provider
        }
        if target == .zcode {
            activeHarness = .zcode
            unifiedView.model = zcodePanelModel()
            if isPresented {
                unifiedView.needsDisplay = true
            }
        }
    }

    func updateError(_ message: String) {
        codexError = message
        if target == .codex {
            unifiedView.model = codexPanelModel()
            if isPresented {
                hostView.alphaValue = 1
                unifiedView.needsDisplay = true
            }
        }
        NSLog("CodexTouchBarHelper: update error %@", message)
    }

    // MARK: - NSTouchBarDelegate

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard identifier == itemIdentifier else { return nil }
        let item = NSCustomTouchBarItem(identifier: identifier)
        item.customizationLabel = "Multi-Harness Usage"
        item.view = hostView
        return item
    }

    // MARK: - Internal Helpers

    private func codexPanelModel() -> TouchBarPanelModel {
        codexSnapshot.toPanelModel(displayTitle: codexTitle, statusMessage: codexError)
    }

    private func zcodePanelModel() -> TouchBarPanelModel {
        zcodeSnapshot.toPanelModel(lastKnownProvider: zcodeLastKnownProvider)
    }

    private func presentAndFadeIn() {
        showWorkItem?.cancel()
        hideWorkItem?.cancel()
        animationGeneration += 1
        let alreadyVisible = isPresented && hostView.alphaValue == 1

        if !isPresented {
            hostView.alphaValue = 0
            presentSystemModalTouchBar()
            isPresented = true
        }
        if alreadyVisible {
            unifiedView.needsDisplay = true
            return
        }

        let expected = animationGeneration
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.animationGeneration == expected else { return }
                self.fadeIn()
            }
        }
        showWorkItem = work
        DispatchQueue.main.async(execute: work)
    }

    private func fadeIn() {
        guard isPresented else { return }
        let expected = animationGeneration
        animateOpacity(to: 1, duration: fadeInDuration, timing: CAMediaTimingFunction(name: .easeOut)) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.animationGeneration == expected else { return }
                self.hostView.alphaValue = 1
                self.hostView.needsDisplay = true
            }
        }
    }

    private func animateOpacity(
        to alpha: CGFloat,
        duration: TimeInterval,
        timing: CAMediaTimingFunction,
        completionHandler: (() -> Void)? = nil
    ) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = timing
            context.allowsImplicitAnimation = true
            hostView.animator().alphaValue = alpha
        } completionHandler: {
            completionHandler?()
        }
    }

    private func presentSystemModalTouchBar() {
        performClassSelector("presentSystemModalTouchBar:systemTrayItemIdentifier:", first: touchBar, second: trayIdentifier)
    }

    private func dismissSystemModalTouchBar() {
        guard isPresented else { return }
        performClassSelector("dismissSystemModalTouchBar:", first: touchBar, second: nil)
        isPresented = false
    }

    private func performClassSelector(_ selectorName: String, first: AnyObject, second: AnyObject?) {
        guard usesSystemTouchBar else { return }
        let host = NSTouchBar.self as AnyObject
        let selector = NSSelectorFromString(selectorName)
        guard host.responds(to: selector) else {
            NSLog("CodexTouchBarHelper: NSTouchBar selector unavailable: \(selectorName)")
            return
        }
        if let second {
            _ = host.perform(selector, with: first, with: second)
        } else {
            _ = host.perform(selector, with: first)
        }
    }
}
