import Foundation

public struct HarnessConfig {
    public let enabledHarnesses: [HarnessID]
    public let refreshIntervalSeconds: TimeInterval
    public let customAppMatchers: [HarnessID: [String]]

    public init(enabledHarnesses: [HarnessID] = HarnessID.allCases,
                refreshIntervalSeconds: TimeInterval = 30,
                customAppMatchers: [HarnessID: [String]] = [:]) {
        self.enabledHarnesses = enabledHarnesses
        self.refreshIntervalSeconds = refreshIntervalSeconds.isFinite ? min(300, max(10, refreshIntervalSeconds)) : 30
        self.customAppMatchers = customAppMatchers
    }

    private struct FileConfig: Decodable {
        let enabledHarnesses: [HarnessID]?
        let refreshIntervalSeconds: TimeInterval?
        let customAppMatchers: [String: [String]]?
    }

    public static func load(
        from url: URL = UsageStoreConfiguration.defaultCodexHome().appendingPathComponent("touchbar-usage/config.json"),
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Self {
        let file = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(FileConfig.self, from: $0) }
        var matchers: [HarnessID: [String]] = [:]
        for (name, tokens) in file?.customAppMatchers ?? [:] {
            if let harness = HarnessID(rawValue: name) { matchers[harness] = tokens }
        }
        let legacy = (environment["CODEX_TOUCHBAR_TARGET_APPS"] ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !legacy.isEmpty {
            matchers[.codex, default: []].append(contentsOf: legacy)
        }
        return Self(enabledHarnesses: file?.enabledHarnesses ?? HarnessID.allCases,
                    refreshIntervalSeconds: file?.refreshIntervalSeconds ?? 30, customAppMatchers: matchers)
    }

    private static let defaults: [HarnessID: (bundleIDs: [String], names: [String])] = [
        .codex: (["com.openai.codex", "dev.webcodex.desktop"], ["Codex", "ChatGPT", "WebCodex Desktop"]),
        .zcode: (["dev.zcode.app"], ["ZCode"]),
        .dsh: (["com.deepseek.dsh"], ["DeepSeek Harness", "DSH"]),
        .opencode: (["ai.opencode.desktop"], ["OpenCode"]),
        .claude: (["com.anthropic.claudefordesktop"], ["Claude"]),
        .antigravity: (["com.google.antigravity"], ["Antigravity"])
    ]

    public func resolveHarness(bundleIdentifier: String?, candidates: [String]) -> HarnessID? {
        if let bundleIdentifier {
            if let standard = enabledHarnesses.first(where: { Self.defaults[$0]?.bundleIDs.contains(bundleIdentifier) == true }) {
                return standard
            }
            if let custom = enabledHarnesses.first(where: { customAppMatchers[$0]?.contains(bundleIdentifier) == true }) {
                return custom
            }
        }
        // Built-in app names retain priority over ambiguous legacy Codex tokens.
        return enabledHarnesses.first { harness in
            let names = Self.defaults[harness]?.names ?? []
            return candidates.contains(where: names.contains)
        } ?? enabledHarnesses.first { harness in
            let matchers = customAppMatchers[harness] ?? []
            return candidates.contains(where: matchers.contains)
        }
    }
}
