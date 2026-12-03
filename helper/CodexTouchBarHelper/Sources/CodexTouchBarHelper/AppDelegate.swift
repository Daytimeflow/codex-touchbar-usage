import AppKit
import CodexTouchBarCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let configuration: UsageStoreConfiguration
    private var coordinator: HarnessCoordinator?

    init(configuration: UsageStoreConfiguration) {
        self.configuration = configuration
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.set(false, forKey: "DFRSystemModalShowsCloseBox")
        let menuBarController = MenuBarController(
            onSelectLock: { [weak self] in self?.coordinator?.selectLock($0) },
            onRefreshNow: { [weak self] in self?.coordinator?.refreshNow() },
            onOpenAccessibilitySettings: { [weak self] in self?.coordinator?.openAccessibilitySettings() },
            onOpenLogsFolder: { [weak self] in self?.coordinator?.openLogsFolder() },
            onQuit: { [weak self] in self?.coordinator?.quit() },
            onToggleMenuBarQuota: { [weak self] in self?.coordinator?.setShowMenuBarQuota($0) },
            onSelectMenuBarQuotaMode: { [weak self] in self?.coordinator?.setMenuBarQuotaMode($0) }
        )
        let coordinator = HarnessCoordinator(
            config: HarnessConfig.load(), configuration: configuration,
            touchBarController: TouchBarController(), menuBarController: menuBarController
        )
        self.coordinator = coordinator
        coordinator.start()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let coordinator else { return .terminateNow }
        let flush = coordinator.stop()
        Task {
            await flush.value
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.stop()
    }
}
