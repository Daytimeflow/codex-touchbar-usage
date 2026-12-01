import AppKit
import CodexTouchBarCore

final class ZCodeTouchBarView: NSView {
    var snapshot = ZCodeUsageSnapshot.placeholder {
        didSet {
            if snapshot.provider != .unknown { lastKnownProvider = snapshot.provider }
            toolTip = panelModel.statusMessage
            needsDisplay = true
        }
    }

    private var lastKnownProvider: ZCodeProvider = .glm
    private(set) var showsDetails = false
    var onToggleDetails: ((Bool) -> Void)?

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { TouchBarMetrics.canvasSize }

    var panelModel: TouchBarPanelModel {
        snapshot.toPanelModel(lastKnownProvider: lastKnownProvider)
    }

    var summaryRows: (today: String, second: String) {
        let model = panelModel
        return (model.summaryRow1, model.summaryRow2)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        let button = NSButton(frame: bounds)
        button.title = ""
        button.isTransparent = true
        button.isBordered = false
        button.autoresizingMask = [.width, .height]
        button.target = self
        button.action = #selector(toggleDetails)
        button.setAccessibilityLabel("ZCode 用量详情")
        addSubview(button)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc func toggleDetails() {
        showsDetails.toggle()
        needsDisplay = true
        onToggleDetails?(showsDetails)
    }

    func setDetailsExpanded(_ expanded: Bool) {
        guard showsDetails != expanded else { return }
        showsDetails = expanded
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        TouchBarPanelRenderer.draw(model: panelModel, in: bounds, showsDetails: showsDetails)
    }
}
