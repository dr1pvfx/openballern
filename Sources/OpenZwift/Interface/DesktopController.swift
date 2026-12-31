import AppKit
import Combine
import SwiftUI

/// The status item is separate from the display-only panel. Neither the 3D
/// window nor the desktop HUD needs to be key to control the ride.
@MainActor
final class DesktopController: NSObject, NSWindowDelegate {
    private let game: Game
    private var settings: DesktopSettings { game.desktopSettings }
    private let window: NSWindow
    private let shortcuts = DesktopShortcuts()
    private var panel: DesktopPanel?
    private(set) var ridePanel: DesktopRidePanel?
    private(set) var status: NSStatusItem?
    private(set) var popover: NSPopover?
    private var activity: NSObjectProtocol?
    private var subscriptions = Set<AnyCancellable>()
    private var restoreFullScreen = false
    private var leavingFullScreen = false
    var requestQuit: () -> Void = { NSApp.terminate(nil) }

    init(game: Game, window: NSWindow) {
        self.game = game
        self.window = window
        super.init()
        window.delegate = self
        game.requestDesktop = { [weak self] in self?.enter() }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(reposition), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(self, selector: #selector(reposition), name: NSApplication.didUnhideNotification, object: nil)
        center.addObserver(self, selector: #selector(exitedFullScreen), name: NSWindow.didExitFullScreenNotification, object: window)
        settings.$preferences.removeDuplicates { a, b in
            a.displayID == b.displayID && a.corner == b.corner && a.scale == b.scale &&
                a.showsRideControls == b.showsRideControls && a.items == b.items
        }.dropFirst()
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.reposition() }
            }.store(in: &subscriptions)
        game.$result.map { $0 != nil }.removeDuplicates().dropFirst()
            .sink { [weak self] finished in
                guard finished, let self, self.game.desktopActive else { return }
                self.endActivity()
                // Complete any in-flight Carbon hot-key callback before
                // releasing the end shortcut and keeping the return shortcut.
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.game.desktopActive, self.game.result != nil else { return }
                    self.registerShortcuts(includeEnd: false)
                }
            }.store(in: &subscriptions)
    }

    private var screen: NSScreen? {
        let displays = NSScreen.screens
        if let id = settings.preferences.displayID, let selected = displays.first(where: { $0.desktopID == id }) {
            return selected
        }
        return displays.first(where: { $0 == window.screen }) ?? displays.first
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === window else { return true }
        // Keep the window available if saving the ride cancels termination.
        if !game.desktopActive && !leavingFullScreen { requestQuit() }
        return false
    }

    func enter() {
        guard !leavingFullScreen, !game.desktopActive, game.panel == nil,
              game.result == nil, game.exportRide == nil, window.attachedSheet == nil else { return }
        guard game.saveRideCheckpoint() else { return }
        if window.styleMask.contains(.fullScreen) {
            leavingFullScreen = true
            window.toggleFullScreen(nil)
            return
        }
        guard let screen else { game.flash("No display available"); return }
        let overlay = DesktopPanel(game: game, settings: settings, screen: screen)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = item.button else {
            NSStatusBar.system.removeStatusItem(item)
            game.flash("Couldn’t open the menu bar controls")
            return
        }
        button.image = NSImage(systemSymbolName: "bicycle", accessibilityDescription: "openballern desktop HUD")
        button.toolTip = "openballern · Desktop HUD and ride controls"
        button.target = self
        button.action = #selector(toggleControls)
        status = item
        panel = overlay
        game.desktopActive = true
        registerShortcuts(includeEnd: !game.preview)
        // Keep sensor processing at normal priority with the game window hidden.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep],
                                                         reason: "Display live indoor ride data")
        reposition()
        window.orderOut(nil)
        if NSApp.isActive { NSApp.deactivate() }
    }

    @objc private func exitedFullScreen() {
        guard leavingFullScreen else { return }
        leavingFullScreen = false
        restoreFullScreen = true
        enter()
        if !game.desktopActive { restoreFullScreen = false }
    }

    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        leavingFullScreen = false
        restoreFullScreen = false
    }

    @objc private func reposition() {
        guard let panel, let screen else { return }
        panel.position(on: screen)
        guard !NSApp.isHidden else { return }
        panel.orderFrontRegardless()
        guard settings.preferences.showsRideControls else {
            ridePanel?.orderOut(nil)
            return
        }
        let bar = ridePanel ?? DesktopRidePanel(game: game) { [weak self] in self?.returnToGame() }
        ridePanel = bar
        bar.setFrame(DesktopRideBar.frame(in: panel.usableFrame, preferences: settings.preferences), display: true)
        bar.orderFrontRegardless()
    }

    private func registerShortcuts(includeEnd: Bool) {
        let end: @MainActor () -> Void = { [weak self] in
            guard let self, self.game.desktopActive, self.game.result == nil else { return }
            self.game.finish()
        }
        shortcuts.register(onReturn: { [weak self] in self?.returnToGame() }, onEnd: includeEnd ? end : nil)
        settings.returnShortcut = shortcuts.returnRegistered
        settings.endShortcut = shortcuts.endRegistered
    }

    @objc private func toggleControls() {
        if let popover, popover.isShown { popover.performClose(nil); return }
        guard let button = status?.button else { return }
        let popup = NSPopover()
        popup.behavior = .transient
        popup.animates = false
        popup.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingController(rootView:
            DesktopControls(game: game, settings: settings, running: true,
                            close: { [weak self] in self?.popover?.performClose(nil) },
                            switchMode: { [weak self] in self?.returnToGame() }))
        host.sizingOptions = [.preferredContentSize]
        popup.contentViewController = host
        popup.contentSize = host.view.fittingSize
        popover = popup
        popup.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    private func endActivity() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    func shutDown() {
        leavingFullScreen = false
        shortcuts.unregister()
        endActivity()
        popover?.close()
        popover = nil
        if let status { NSStatusBar.system.removeStatusItem(status) }
        status = nil
        ridePanel?.orderOut(nil)
        ridePanel = nil
        panel?.orderOut(nil)
        panel = nil
        game.desktopActive = false
    }

    func returnToGame() {
        guard game.desktopActive else { return }
        // Even a failed checkpoint must not strand the rider in the HUD.
        _ = game.saveRideCheckpoint()
        if NSApp.isHidden { NSApp.unhide(nil) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        shutDown()
        NSApp.activate()
        game.updateScene(moving: game.active)
        if restoreFullScreen {
            restoreFullScreen = false
            window.toggleFullScreen(nil)
        }
    }
}
