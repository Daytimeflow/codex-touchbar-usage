import Foundation

public enum ZCodeQuotaRoute: Equatable {
    case codex
    case zcode(ZCodeProvider)
}

public struct ZCodeModelSelection: Equatable {
    public let providerName: String
    public let modelID: String

    public init(providerName: String, modelID: String) {
        self.providerName = providerName
        self.modelID = modelID
    }

    public static func parseControlLabel(_ label: String) -> Self? {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let separator = label.firstIndex(of: "/") else { return nil }

        let provider = String(label[..<separator]).trimmingCharacters(in: .whitespacesAndNewlines)
        let modelAndReasoning = String(label[label.index(after: separator)...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !provider.isEmpty, !modelAndReasoning.isEmpty,
              let model = modelAndReasoning.split(whereSeparator: \.isWhitespace).first else { return nil }
        return Self(providerName: provider, modelID: String(model))
    }

    public func quotaRoute(
        zcodeHome: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".zcode")
    ) -> ZCodeQuotaRoute {
        let providers = configuredProviders(in: zcodeHome)
        let providerKey = normalized(providerName)
        let idMatches = Set(providers.filter { normalized($0.id) == providerKey }.map(\.id))
        let matches = idMatches.isEmpty
            ? Set(providers.filter { $0.names.contains(where: { normalized($0) == providerKey }) }.map(\.id))
            : idMatches
        guard !matches.isEmpty else { return .zcode(.unknown) }

        // Resolve known quota providers before interpreting a GPT-prefixed model.
        let resolver = ZCodeCredentialReader(zcodeHome: zcodeHome).resolver()
        let routes = Set(matches.map { resolver.provider(for: $0) })
        guard routes.count == 1, let route = routes.first else { return .zcode(.unknown) }
        switch route {
        case .go, .glm, .commandCode:
            return .zcode(route)
        case .unknown:
            return isCodexModel ? .codex : .zcode(.unknown)
        }
    }

    private var isCodexModel: Bool {
        let model = modelID.lowercased()
        return model.hasPrefix("gpt-") || model.hasPrefix("chatgpt-")
    }

    private struct ConfiguredProvider {
        let id: String
        let names: [String]
    }

    private func configuredProviders(in zcodeHome: URL) -> [ConfiguredProvider] {
        var providers: [ConfiguredProvider] = []

        let legacy = readObject(from: zcodeHome.appendingPathComponent("v2/config.json")) ?? [:]
        for (id, rawProvider) in providerMap(from: legacy) {
            guard let provider = rawProvider as? [String: Any] else { continue }
            let options = provider["options"] as? [String: Any] ?? [:]
            let names = [provider["name"], options["name"]].compactMap(Self.configString)
            providers.append(ConfiguredProvider(id: id, names: names))
        }

        let current = readObject(from: zcodeHome.appendingPathComponent("v2/provider_config.json")) ?? [:]
        let config = current["config"] as? [String: Any] ?? [:]
        let providerConfigRules = config["providerConfigRules"] as? [String: Any] ?? [:]
        let rules = providerConfigRules["providerRules"] as? [[String: Any]] ?? []
        for rule in rules {
            guard let id = Self.configString(rule["providerId"]) else { continue }
            let names = [rule["providerName"], rule["name"]].compactMap(Self.configString)
            providers.append(ConfiguredProvider(id: id, names: names))
        }
        return providers
    }

    private static func configString(_ value: Any?) -> String? {
        guard let value = value as? String else { return nil }
        let result = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

    private func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
