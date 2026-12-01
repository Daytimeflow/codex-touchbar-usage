import AppKit
import CodexTouchBarCore

@main
struct TouchBarUIHarness {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let tokens: Set<String> = ["Codex", "ChatGPT", "com.openai.codex"]
        precondition(ForegroundTarget.resolve(bundleIdentifier: "dev.zcode.app", candidates: ["ChatGPT"], codexTokens: tokens) == .zcode)
        precondition(ForegroundTarget.resolve(bundleIdentifier: "com.openai.codex", candidates: ["ZCode"], codexTokens: tokens) == .codex)
        precondition(ForegroundTarget.resolve(bundleIdentifier: "com.apple.Terminal", candidates: ["Terminal"], codexTokens: tokens) == .none)
        precondition(ForegroundTarget.resolve(bundleIdentifier: nil, candidates: ["ChatGPT"], codexTokens: tokens) == .codex)
        precondition(ForegroundTarget.quotaTarget(frontmost: .zcode, selection: .codex) == .codex)
        precondition(ForegroundTarget.quotaTarget(frontmost: .zcode, selection: .zcode(.go)) == .zcode)
        precondition(ForegroundTarget.quotaTarget(frontmost: .zcode, selection: nil) == .zcode)
        precondition(ForegroundTarget.quotaTarget(frontmost: .none, selection: .codex) == .none)
        precondition(ForegroundTarget.quotaTarget(frontmost: .codex, selection: .zcode(.go)) == .codex)
        let controller = TouchBarController(usesSystemTouchBar: false)
        var timings: [Double] = []
        for _ in 0..<100 {
            let start = CFAbsoluteTimeGetCurrent()
            controller.show(for: .codex)
            controller.show(for: .zcode)
            controller.hideAnimated()
            controller.show(for: .codex)
            timings.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
        precondition(controller.isPresented && controller.target == .codex, "late hide must not dismiss current panel")
        controller.hideAnimated()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        precondition(!controller.isPresented)
        timings.sort()
        print("100 rapid synthetic target cycles: PASS; p95 dispatch ms=\(timings[94]) (system presentation disabled)")

        let directory = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "/tmp/codex-touchbar-preview")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let codex = UsageTouchBarView(frame: NSRect(x: 0, y: 0, width: 720, height: 30))
        precondition(codex.intrinsicContentSize == NSSize(width: 720, height: 30))
        codex.alphaValue = 1
        var original = UsageSnapshot.placeholder
        original.primary = LimitWindow(name: "codex", usedPercent: 39, windowMinutes: 10080, resetsAt: 1785258135)
        original.resetCreditsAvailable = 3
        original.resetCreditsExpiresAt = 1785109710
        original.yesterdayTokens = 791733914
        original.cumulativeTokens = 15439107907
        original.source = "app-server"
        codex.snapshot = original
        try render(codex, to: directory.appendingPathComponent("codex.png"))
        codex.displayTitle = "GPT"
        try render(codex, to: directory.appendingPathComponent("zcode-gpt.png"))
        codex.displayTitle = "Codex"

        var maxCodex = original
        maxCodex.yesterdayTokens = Int.max
        maxCodex.cumulativeTokens = Int.max
        let codexRows = UsageFormatting.tokenRows(maxCodex)
        assertFits(codexRows.0, font: NSFont.systemFont(ofSize: 11.4, weight: .semibold))
        assertFits(codexRows.1, font: NSFont.systemFont(ofSize: 11.4, weight: .semibold))

        let zcode = ZCodeTouchBarView(frame: codex.frame)
        precondition(zcode.intrinsicContentSize == NSSize(width: 720, height: 30))
        var z = ZCodeUsageSnapshot.placeholder
        z.provider = .go
        z.goRolling = ZCodeQuota(usedPercent: 23, resetsAt: 1788939447)
        z.goWeekly = ZCodeQuota(usedPercent: 81, resetsAt: 1789344000)
        z.goMonthly = ZCodeQuota(usedPercent: 94, resetsAt: 1789004067)
        z.glmPrimary = ZCodeQuota(usedPercent: 27, resetsAt: 1788929097)
        z.glmWeekly = ZCodeQuota(usedPercent: 72, resetsAt: 1789106366)
        z.todayTokens = 12345678
        z.cumulativeTokens = 1234567890
        z.statsReady = true
        zcode.snapshot = z
        precondition(zcode.summaryRows.second == "周余 19%")
        try render(zcode, to: directory.appendingPathComponent("go.png"))
        var goWithoutWeekly = z
        goWithoutWeekly.goWeekly = nil
        zcode.snapshot = goWithoutWeekly
        precondition(zcode.summaryRows.second == "周余 --%")
        zcode.snapshot = z
        (zcode.subviews.first as? NSButton)?.performClick(nil)
        precondition(zcode.showsDetails)
        try render(zcode, to: directory.appendingPathComponent("go-details.png"))
        (zcode.subviews.first as? NSButton)?.performClick(nil)
        precondition(!zcode.showsDetails)

        z.provider = .glm
        zcode.snapshot = z
        precondition(zcode.summaryRows.second == "累计 \(UsageFormatting.tokenCount(z.cumulativeTokens))")
        try render(zcode, to: directory.appendingPathComponent("glm.png"))
        (zcode.subviews.first as? NSButton)?.performClick(nil)
        precondition(zcode.showsDetails)
        try render(zcode, to: directory.appendingPathComponent("glm-details.png"))
        (zcode.subviews.first as? NSButton)?.performClick(nil)

        var unknown = ZCodeUsageSnapshot.placeholder
        unknown.todayTokens = 1000000
        unknown.cumulativeTokens = Int.max
        unknown.statsReady = true
        zcode.snapshot = unknown
        precondition(zcode.summaryRows.second == "累计 \(UsageFormatting.tokenCount(Int.max))")
        try render(zcode, to: directory.appendingPathComponent("unknown.png"))

        z.provider = .commandCode
        z.commandCodeRolling = ZCodeQuota(usedPercent: 27, resetsAt: 1790000000)
        z.commandCodeWeekly = ZCodeQuota(usedPercent: 45, resetsAt: 1790200000)
        z.commandCodeMonthly = ZCodeQuota(usedPercent: 60, resetsAt: 1791000000)
        zcode.snapshot = z
        precondition(zcode.summaryRows.second == "周余 55%")
        var goatWithoutWeekly = z
        goatWithoutWeekly.commandCodeWeekly = nil
        zcode.snapshot = goatWithoutWeekly
        precondition(zcode.summaryRows.second == "周余 --%")
        zcode.snapshot = z
        try render(zcode, to: directory.appendingPathComponent("goat.png"))
        (zcode.subviews.first as? NSButton)?.performClick(nil)
        precondition(zcode.showsDetails)
        try render(zcode, to: directory.appendingPathComponent("goat-details.png"))
        (zcode.subviews.first as? NSButton)?.performClick(nil)
        precondition(!zcode.showsDetails)

        var maxGo = z
        maxGo.provider = .go
        maxGo.todayTokens = Int.max
        maxGo.goWeekly = ZCodeQuota(usedPercent: 0)
        zcode.snapshot = maxGo
        let goRows = zcode.summaryRows
        assertFits(goRows.today, font: NSFont.systemFont(ofSize: 11.4, weight: .semibold))
        assertFits(goRows.second, font: NSFont.monospacedDigitSystemFont(ofSize: 11.2, weight: .medium))

        maxGo.provider = .glm
        maxGo.cumulativeTokens = Int.max
        zcode.snapshot = maxGo
        assertFits(zcode.summaryRows.second, font: NSFont.systemFont(ofSize: 11.4, weight: .semibold))
        print("Native AppKit rendering: PASS")
    }

    @MainActor static func assertFits(_ value: String, font: NSFont) {
        let size = (value as NSString).size(withAttributes: [.font: font])
        precondition(size.width <= 150 && size.height <= 15, "replacement row must fit: \(value) is \(size)")
    }

    @MainActor static func render(_ view: NSView, to url: URL) throws {
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.backgroundColor = .black
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("bitmap unavailable") }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { fatalError("PNG unavailable") }
        try data.write(to: url)
    }
}
