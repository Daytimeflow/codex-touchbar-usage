import ApplicationServices
import AppKit
import CodexTouchBarCore
import Foundation

private enum HarnessFailure: Error, CustomStringConvertible {
    case assertion(String)

    var description: String {
        switch self {
        case .assertion(let message): return message
        }
    }
}

@main
@MainActor
private enum ZCodeSelectionHarness {
    static func main() throws {
        try runSelectionChecks()
        print("PASS: ZCode model selection and quota routing")
        if CommandLine.arguments.contains("--live-probe") {
            runLiveProbe()
        }
    }

    private static func runSelectionChecks() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zcode-selection-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent(".zcode", isDirectory: true)
        let v2 = home.appendingPathComponent("v2", isDirectory: true)
        try FileManager.default.createDirectory(at: v2, withIntermediateDirectories: true)

        try writeJSON([
            "provider": [
                "dynamic-go": ["name": "Legacy OpenCode Go", "options": [
                    "baseURL": "https://opencode.ai/zen/go/v1"
                ]],
                "builtin:bigmodel-coding-plan": ["name": "Configured GLM", "options": [:]],
                "legacy-model-hub": ["name": "Legacy Model Hub", "options": [:]]
            ]
        ], to: v2.appendingPathComponent("config.json"))

        let rules: [[String: Any]] = [
            ["providerId": "opencode-go-responses", "providerName": "OpenCode Go (Responses)",
             "config": ["access": [:]]],
            ["providerId": "cc-goat", "providerName": "CommandCode GOAT", "config": [
                "api": ["baseUrl": "https://api.commandcode.ai/provider/v1"]
            ]],
            ["providerId": "openai", "providerName": "OpenAI", "config": [:]]
        ]
        try writeJSON(["config": ["providerConfigRules": ["providerRules": rules]]],
                      to: v2.appendingPathComponent("provider_config.json"))

        try expect(ZCodeModelSelection.parseControlLabel("OpenAI/gpt-6.1-sol 最高") ==
                   ZCodeModelSelection(providerName: "OpenAI", modelID: "gpt-6.1-sol"),
                   "picker label should keep provider/model and strip reasoning suffix")
        for invalid in ["", "GPT-6.1 mentioned in chat", "OpenAI/", "/gpt-6.1-sol", "OpenAI /   "] {
            try expect(ZCodeModelSelection.parseControlLabel(invalid) == nil,
                       "invalid picker label accepted: \(invalid)")
        }

        try expect(route("OpenCode Go (Responses)/gpt-6.1-sol High", home) == .zcode(.go),
                   "configured Go must win before GPT routing")
        try expect(route("opencode-go-responses/chatgpt-4o High", home) == .zcode(.go),
                   "provider IDs must resolve through the current Go config")
        try expect(route("Legacy OpenCode Go/claude-3", home) == .zcode(.go),
                   "legacy provider names must resolve through the existing Go resolver")
        try expect(route("Configured GLM/gpt-6.1-sol", home) == .zcode(.glm),
                   "configured GLM must win before GPT routing")
        try expect(route("CommandCode GOAT/gpt-6.1-sol", home) == .zcode(.commandCode),
                   "configured GOAT must win before GPT routing")
        try expect(route("OpenAI/gpt-6.1-sol 最高", home) == .codex,
                   "configured non-Go provider with GPT model must use official Codex quota")
        try expect(route("Legacy Model Hub/chatgpt-next", home) == .codex,
                   "legacy provider names must be considered for GPT routing")
        try expect(route("legacy-model-hub/chatgpt-next", home) == .codex,
                   "legacy provider IDs must be considered for GPT routing")
        try expect(route("OpenAI/claude-sonnet", home) == .zcode(.unknown),
                   "unsupported model must remain unknown")
        try expect(route("Unconfigured/gpt-6.1-sol", home) == .zcode(.unknown),
                   "unconfigured provider must not be inferred as Codex")
    }

    private static func selection(_ label: String) -> ZCodeModelSelection {
        guard let selection = ZCodeModelSelection.parseControlLabel(label) else {
            fatalError("fixture label did not parse: \(label)")
        }
        return selection
    }

    private static func route(_ label: String, _ home: URL) -> ZCodeQuotaRoute {
        selection(label).quotaRoute(zcodeHome: home)
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw HarnessFailure.assertion(message) }
    }

    private static func writeJSON(_ object: Any, to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    private static func runLiveProbe() {
        guard AXIsProcessTrusted() else {
            print("LIVE_PROBE=NOT_RUN accessibility is not enabled")
            return
        }
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "dev.zcode.app" else {
            print("LIVE_PROBE=NOT_RUN ZCode is not foreground")
            return
        }

        let monitor = ZCodeModelMonitor { selection in
            guard let selection else {
                print("LIVE_MODEL=unavailable-or-ambiguous")
                return
            }
            print("LIVE_MODEL=\(selection.providerName)/\(selection.modelID)")
        }
        monitor.start()
        RunLoop.main.run(until: Date().addingTimeInterval(1.8))
        monitor.stop()
        print("LIVE_PROBE=STOPPED")
    }
}
