import AppKit
import Sparkle

@MainActor
final class AppUpdates: NSObject, NSMenuItemValidation {
    private let canInterrupt: () -> Bool
    private let controller: SPUStandardUpdaterController
    var isInProgress: Bool { controller.updater.sessionInProgress }

    init?(canInterrupt: @escaping () -> Bool) {
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") is String else { return nil }
        self.canInterrupt = canInterrupt
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        super.init()
        controller.startUpdater()
    }

    func addMenuItem(to menu: NSMenu) {
        let item = menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        item.target = self
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        canInterrupt() && controller.updater.canCheckForUpdates
    }

    @objc private func checkForUpdates(_ sender: Any?) {
        guard canInterrupt(), controller.updater.canCheckForUpdates else { return }
        controller.checkForUpdates(sender)
    }
}
