import AppKit
import CodexTouchBarCore

final class UsageTouchBarView: NSView {
    var displayTitle = "Codex" {
        didSet {
            updateAccessibility()
            needsDisplay = true
        }
    }

    var snapshot: UsageSnapshot? = .placeholder {
        didSet {
            errorMessage = nil
            if panelModel.details.isEmpty && showsDetails {
                showsDetails = false
            }
            updateAccessibility()
            needsDisplay = true
        }
    }

    var errorMessage: String? {
        didSet {
            updateAccessibility()
            needsDisplay = true
        }
    }

    private(set) var showsDetails = false
    var onToggleDetails: ((Bool) -> Void)?

    private let tapButton = NSButton(frame: .zero)

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { TouchBarMetrics.canvasSize }

    var panelModel: TouchBarPanelModel {
        (snapshot ?? .placeholder).toPanelModel(
            displayTitle: displayTitle,
            statusMessage: errorMessage
        )
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        alphaValue = 0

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
        super.init(coder: coder)
    }

    @objc func toggleDetails() {
        guard !panelModel.details.isEmpty else { return }
        showsDetails.toggle()
        needsDisplay = true
        onToggleDetails?(showsDetails)
    }

    func setDetailsExpanded(_ expanded: Bool) {
        let next = expanded && !panelModel.details.isEmpty
        guard showsDetails != next else { return }
        showsDetails = next
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        TouchBarPanelRenderer.draw(model: panelModel, in: bounds, showsDetails: showsDetails)
    }

    private func updateAccessibility() {
        tapButton.isEnabled = !panelModel.details.isEmpty
        tapButton.setAccessibilityLabel("\(displayTitle) 用量详情")
        toolTip = errorMessage ?? snapshot?.error
    }
}
