import AppKit
import CodexTouchBarCore

enum ForegroundTarget: Hashable {
    case codex, zcode, dsh, opencode, claude, antigravity, none

    var harnessID: HarnessID? {
        switch self {
        case .codex: return .codex
        case .zcode: return .zcode
        case .dsh: return .dsh
        case .opencode: return .opencode
        case .claude: return .claude
        case .antigravity: return .antigravity
        case .none: return nil
        }
    }

    init(harness: HarnessID?) {
        switch harness {
        case .codex: self = .codex
        case .zcode: self = .zcode
        case .dsh: self = .dsh
        case .opencode: self = .opencode
        case .claude: self = .claude
        case .antigravity: self = .antigravity
        case nil: self = .none
        }
    }

    static func resolve(bundleIdentifier: String?, candidates: [String], config: HarnessConfig) -> Self {
        Self(harness: config.resolveHarness(bundleIdentifier: bundleIdentifier, candidates: candidates))
    }

    static func quotaTarget(frontmost: Self, selection: ZCodeQuotaRoute?) -> Self {
        guard frontmost == .zcode else { return frontmost }
        return selection == .codex ? .codex : .zcode
    }

    static func resolve(bundleIdentifier: String?, candidates: [String], codexTokens: Set<String>) -> Self {
        if bundleIdentifier == "dev.zcode.app" { return .zcode }
        if bundleIdentifier == "com.openai.codex" { return .codex }
        if bundleIdentifier == "com.google.antigravity" { return .antigravity }
        if candidates.contains("ZCode") { return .zcode }
        if candidates.contains("Antigravity") { return .antigravity }
        return candidates.contains(where: codexTokens.contains) ? .codex : .none
    }
}

@MainActor
final class FrontmostAppMonitor {
    private let resolve: (String?, [String]) -> ForegroundTarget
    private let onChange: (ForegroundTarget) -> Void
    private var lastValue: ForegroundTarget?

    convenience init(targetNames: Set<String>, onChange: @escaping (ForegroundTarget) -> Void) {
        self.init(resolve: { bundleIdentifier, candidates in
            ForegroundTarget.resolve(bundleIdentifier: bundleIdentifier, candidates: candidates, codexTokens: targetNames)
        }, onChange: onChange)
    }

    convenience init(config: HarnessConfig, onChange: @escaping (ForegroundTarget) -> Void) {
        self.init(resolve: { bundleIdentifier, candidates in
            ForegroundTarget.resolve(bundleIdentifier: bundleIdentifier, candidates: candidates, config: config)
        }, onChange: onChange)
    }

    private init(resolve: @escaping (String?, [String]) -> ForegroundTarget,
                 onChange: @escaping (ForegroundTarget) -> Void) {
        self.resolve = resolve
        self.onChange = onChange
    }

    func start() {
        guard lastValue == nil else { return }
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(activeApplicationChanged(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        evaluate(NSWorkspace.shared.frontmostApplication)
    }

    func stop() {
        NSWorkspace.shared.notificationCenter.removeObserver(
            self, name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
        lastValue = nil
    }

    @objc private func activeApplicationChanged(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        evaluate(app ?? NSWorkspace.shared.frontmostApplication)
    }

    private func evaluate(_ application: NSRunningApplication?) {
        let candidates = [
            application?.localizedName,
            application?.bundleIdentifier,
            application?.executableURL?.deletingPathExtension().lastPathComponent,
            application?.bundleURL?.deletingPathExtension().lastPathComponent
        ].compactMap { $0 }
        let target = resolve(application?.bundleIdentifier, candidates)
        guard target != lastValue else { return }
        lastValue = target
        if ProcessInfo.processInfo.environment["CODEX_TOUCHBAR_DEBUG"] == "1" {
            NSLog(
                "CodexTouchBarHelper: frontmost candidates=%@ visible=%@",
                candidates.joined(separator: ","),
                String(describing: target)
            )
        }
        onChange(target)
    }
}
