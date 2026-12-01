import AppKit
import ApplicationServices
import CodexTouchBarCore
import Foundation

let arguments = Set(CommandLine.arguments.dropFirst())
let configuration = UsageStoreConfiguration()

if arguments.contains("--zcode-selection-json") {
    _ = NSApplication.shared
    if arguments.contains("--wait-for-zcode") {
        let deadline = Date().addingTimeInterval(30)
        while NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "dev.zcode.app", Date() < deadline {
            try await Task.sleep(nanoseconds: 250_000_000)
        }
    }
    let foregroundBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
    guard AXIsProcessTrusted() else {
        let result: [String: Any] = ["available": false, "permissionRequired": true,
                                     "foregroundBundleID": foregroundBundleID]
        let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        FileHandle.standardOutput.write(data + Data([10]))
        exit(2)
    }
    var selection: ZCodeModelSelection?
    let monitor = ZCodeModelMonitor { value in selection = value }
    monitor.start()
    let deadline = Date().addingTimeInterval(4)
    while selection == nil, Date() < deadline {
        try await Task.sleep(nanoseconds: 50_000_000)
    }
    monitor.stop()
    var result: [String: Any] = ["available": selection != nil, "permissionRequired": false]
    result["foregroundBundleID"] = foregroundBundleID
    if let selection {
        result["providerName"] = selection.providerName
        result["modelID"] = selection.modelID
    }
    let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
    FileHandle.standardOutput.write(data + Data([10]))
    exit(selection == nil ? 3 : 0)
}

if arguments.contains("--zcode-once-json") {
    let store = ZCodeUsageStore()
    _ = await store.refreshLocal()
    let snapshot = arguments.contains("--no-remote")
        ? await store.cachedSnapshot()
        : await store.refreshRemote()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    FileHandle.standardOutput.write(try encoder.encode(snapshot))
    FileHandle.standardOutput.write(Data("\n".utf8))
    exit(0)
}

if arguments.contains("--rebuild-token-stats") {
    let stats = TokenStatsStore(
        codexHome: configuration.codexHome,
        cacheFile: configuration.tokenStatsCacheFile
    ).load(fullScan: true)
    let data = try JSONEncoder().encode(stats)
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data("\n".utf8))
    exit(0)
}

if arguments.contains("--once-json") {
    do {
        let store = UsageStore(configuration: configuration)
        let snapshot: UsageSnapshot
        if arguments.contains("--official-only") {
            guard !arguments.contains("--no-remote") else {
                fputs("CodexTouchBarHelper: --official-only requires a remote query\n", stderr)
                exit(2)
            }
            snapshot = try await store.resolveOfficialUsage()
        } else {
            snapshot = try await store.resolveUsage(
                allowRemote: !arguments.contains("--no-remote"),
                cacheMaxAge: arguments.contains("--no-remote") ? 60 : nil
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(snapshot)
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data("\n".utf8))
        exit(0)
    } catch {
        fputs("CodexTouchBarHelper: \(error.localizedDescription)\n", stderr)
        exit(2)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate(configuration: configuration)
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
