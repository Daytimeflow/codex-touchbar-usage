import Foundation

public enum MenuBarQuotaMode: String, Codable, Equatable {
    case remaining
    case used
}

public struct HarnessConfig {
    public var showMenuBarQuota: Bool
    public var menuBarQuotaMode: MenuBarQuotaMode
    private var persistedMatchers: [HarnessID: [String]]
    public let enabledHarnesses: [HarnessID]
    public let refreshIntervalSeconds: TimeInterval
    public let customAppMatchers: [HarnessID: [String]]

    public init(enabledHarnesses: [HarnessID] = HarnessID.allCases,
                refreshIntervalSeconds: TimeInterval = 30,
                customAppMatchers: [HarnessID: [String]] = [:],
                showMenuBarQuota: Bool = true, menuBarQuotaMode: MenuBarQuotaMode = .remaining) {
        self.showMenuBarQuota = showMenuBarQuota
        self.menuBarQuotaMode = menuBarQuotaMode
        self.persistedMatchers = customAppMatchers
        self.enabledHarnesses = enabledHarnesses
        self.refreshIntervalSeconds = refreshIntervalSeconds.isFinite ? min(300, max(10, refreshIntervalSeconds)) : 30
        self.customAppMatchers = customAppMatchers
    }

    private struct FileConfig: Decodable {
        let showMenuBarQuota: Bool?
        let menuBarQuotaMode: MenuBarQuotaMode?
        let enabledHarnesses: [HarnessID]?
        let refreshIntervalSeconds: TimeInterval?
        let customAppMatchers: Matchers?
    }

    private struct Matchers: Decodable {
        private struct Key: CodingKey {
            let stringValue: String
            let intValue: Int? = nil
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { return nil }
        }

        var values: [HarnessID: [String]] = [:]

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Key.self)
            for harness in HarnessID.allCases {
                values[harness] = try container.decodeIfPresent([String].self, forKey: Key(stringValue: harness.rawValue))
            }
        }
    }

    private static let saveLock = NSLock()

    public static func load(
        from url: URL = UsageStoreConfiguration.defaultCodexHome().appendingPathComponent("touchbar-usage/config.json"),
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Self {
        let file = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(FileConfig.self, from: $0) }
        var matchers = file?.customAppMatchers?.values ?? [:]
        let persistedMatchers = matchers
        let legacy = (environment["CODEX_TOUCHBAR_TARGET_APPS"] ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !legacy.isEmpty {
            matchers[.codex, default: []].append(contentsOf: legacy)
        }
        var config = Self(enabledHarnesses: file?.enabledHarnesses ?? HarnessID.allCases,
                    refreshIntervalSeconds: file?.refreshIntervalSeconds ?? 30, customAppMatchers: matchers,
                    showMenuBarQuota: file?.showMenuBarQuota ?? true, menuBarQuotaMode: file?.menuBarQuotaMode ?? .remaining)
        config.persistedMatchers = persistedMatchers
        return config
    }

    public func save(to url: URL = UsageStoreConfiguration.defaultCodexHome().appendingPathComponent("touchbar-usage/config.json")) throws {
        Self.saveLock.lock()
        defer { Self.saveLock.unlock() }
        let corruptFile = CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
        var file: JSONObject
        do {
            let data = try Data(contentsOf: url)
            guard let object = try JSONSerialization.jsonObject(with: data) as? JSONObject else { throw corruptFile }
            file = object
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile && fileMetadata(for: url) == nil {
            file = [:]
        }
        var matchers: JSONObject = [:]
        if let existing = file["customAppMatchers"], !(existing is NSNull) {
            guard let object = existing as? JSONObject else { throw corruptFile }
            matchers = object
        }
        for (harness, tokens) in persistedMatchers { matchers[harness.rawValue] = tokens }
        file["customAppMatchers"] = matchers
        file["enabledHarnesses"] = enabledHarnesses.map(\.rawValue)
        file["refreshIntervalSeconds"] = refreshIntervalSeconds
        file["showMenuBarQuota"] = showMenuBarQuota
        file["menuBarQuotaMode"] = menuBarQuotaMode.rawValue
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: file).write(to: url, options: .atomic)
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
