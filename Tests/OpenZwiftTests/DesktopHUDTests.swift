import AppKit
import SwiftUI
import XCTest
@testable import OpenZwift

final class DesktopHUDTests: XCTestCase {
    @MainActor
    func testPresetsCustomizeIndependentlyAndRestore() async throws {
        let suite = "openballern-Tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = DesktopSettings(defaults: defaults)
        XCTAssertEqual(settings.preferences.preset, .medium)
        for preset in DesktopPreset.allCases {
            XCTAssertFalse(preset.initial.contains(.terrain))
        }
        XCTAssertEqual(DesktopPreset.minimal.initial, [.power, .heart, .cadence, .drive])
        XCTAssertTrue(DesktopPreset.full.initial.isSuperset(of: DesktopItem.graphs))
        XCTAssertTrue(DesktopPreset.full.initial.contains(.calories))
        XCTAssertTrue(DesktopItem.secondary.contains(.calories))
        settings.toggle(.calories)
        settings.toggle(.heart)
        settings.toggle(.terrain)
        settings.preferences.preset = .full
        XCTAssertTrue(settings.preferences.items.contains(.heart))
        XCTAssertFalse(settings.preferences.items.contains(.terrain))
        settings.toggle(.cadenceGraph)
        settings.preferences.corner = .bottomRight
        settings.preferences.scale = 1.25
        settings.preferences.opacity = 0.6
        XCTAssertTrue(settings.preferences.showsRideControls)
        settings.preferences.showsRideControls = false
        let restored = DesktopSettings(defaults: defaults)
        XCTAssertEqual(restored.preferences, settings.preferences)
        XCTAssertFalse(restored.preferences.showsRideControls)
        XCTAssertFalse(restored.preferences.items.contains(.cadenceGraph))
        restored.preferences.preset = .medium
        XCTAssertTrue(restored.preferences.items.contains(.calories))
        XCTAssertFalse(restored.preferences.items.contains(.heart))
        XCTAssertTrue(restored.preferences.items.contains(.terrain))
        restored.preferences.resetPreset()
        XCTAssertEqual(restored.preferences.items, DesktopPreset.medium.initial)
        XCTAssertEqual(restored.preferences.corner, .bottomRight)
        restored.preferences.preset = .full
        XCTAssertFalse(restored.preferences.items.contains(.cadenceGraph))
    }

    func testLiveMetricsCoverDriveModesAndUnavailableSensors() {
        var free = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        free.advance(seconds: 12, sample: SensorSample(watts: 185))
        XCTAssertEqual(DesktopMetric(.cadence, ride: free).value, "–")
        XCTAssertEqual(DesktopMetric(.heart, ride: free).value, "–")
        XCTAssertEqual(DesktopMetric(.drive, ride: free).value, "\(free.gear)")
        free.shift(1)
        XCTAssertEqual(DesktopMetric(.drive, ride: free).value, "\(free.gear)")
        var workout = Ride(rider: Rider(), source: .bluetooth, mode: .workout)
        workout.advance(seconds: 923, sample: SensorSample(watts: 132, rpm: 87, bpm: 142))
        XCTAssertEqual(DesktopMetric(.drive, ride: workout).value, "\(workout.target!)")
        XCTAssertEqual(DesktopMetric(.remaining, ride: workout).value, durationText(Workout.sweetSpot.duration - 923))
        XCTAssertEqual(DesktopMetric(.elapsed, ride: workout).value, "15:23")
        XCTAssertEqual(DesktopMetric(.heart, ride: workout).value, "142")
        XCTAssertEqual(DesktopMetric(.average, ride: workout).value, "132")
        XCTAssertEqual(DesktopMetric(.calories, ride: workout).value, "132")
        XCTAssertEqual(DesktopMetric(.calories, ride: workout).unit, "kcal")
        for item in DesktopItem.primary + DesktopItem.secondary {
            XCTAssertFalse(DesktopMetric(item, ride: workout).name.isEmpty)
        }
    }

    @MainActor
    func testDirectStartAndRideContinuity() async {
        let game = Game(previewOnly: true)
        var requests = 0
        game.requestDesktop = {
            requests += 1
        }
        game.startOnDesktop = true
        game.mode = .workout
        game.start()
        XCTAssertEqual(requests, 1)
        game.desktopActive = true
        game.advancePreview(seconds: 725)
        XCTAssertTrue(game.active)
        XCTAssertEqual(game.ride.points.count, 725)
        game.desktopSettings.toggle(.workout)
        game.desktopSettings.preferences.preset = .minimal
        game.desktopActive = false
        XCTAssertEqual(game.ride.elapsed, 725)
        XCTAssertTrue(game.active)
        game.pause()
        game.desktopActive = true
        XCTAssertTrue(game.paused)
        game.pause()
        game.finish()
        XCTAssertNotNil(game.result)
        XCTAssertTrue(game.library.history.isEmpty)
    }

    @MainActor
    func testOutputHasClearCenterAndOnlySelectedEdge() async throws {
        _ = NSApplication.shared
        let game = Game(previewOnly: true)
        game.advancePreview(seconds: 10)
        let settings = game.desktopSettings
        settings.preferences.preset = .minimal
        let hud = DesktopHUD(game: game, settings: settings).frame(width: 940, height: 600)
        for corner in DesktopCorner.allCases {
            settings.preferences.corner = corner
            let rendered = try XCTUnwrap(ImageRenderer(content: hud).cgImage)
            let bitmap = NSBitmapImageRep(cgImage: rendered)
            func alpha(_ x: Int, _ y: Int) -> CGFloat { bitmap.colorAt(x: x, y: y)?.alphaComponent ?? -1 }
            let x = corner.left ? 100 : 840
            let y = corner.top ? 53 : 518
            XCTAssertGreaterThan(alpha(x, y), 0.5)
            XCTAssertEqual(alpha(940 - x, y), 0)
            XCTAssertEqual(alpha(x, 600 - y), 0)
            XCTAssertEqual(alpha(470, 300), 0)
        }
    }

    // WindowServer can commit a new panel after the next few run-loop turns.
    // Wait for that transition, leaving the hit-test assertions independent.
    @MainActor
    private func waitForWindow(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !ready() && ContinuousClock.now < deadline {
            // swift test does not run NSApplication's event loop. Deliver only
            // AppKit window events belonging to this test process.
            while let event = NSApp.nextEvent(matching: .appKitDefined, until: .distantPast,
                                              inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    // Only opt into this local integration check when a physical display is
    // available. No keyboard events, screen capture or actual clicks are used.
    @MainActor
    func testNativeClickThrough() async throws {
        guard ProcessInfo.processInfo.environment["OPENZWIFT_WINDOW_TEST"] == "1" else { return }
        let app = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let key = app.keyWindow
        let game = Game(previewOnly: true)
        let overlay = DesktopPanel(game: game, settings: game.desktopSettings, screen: screen)
        let target = NSPanel(contentRect: NSRect(x: screen.visibleFrame.minX + 46,
                                                 y: screen.visibleFrame.maxY - 61, width: 24, height: 24),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        target.level = .floating
        target.collectionBehavior = overlay.collectionBehavior
        target.hidesOnDeactivate = false
        target.isReleasedWhenClosed = false
        target.animationBehavior = .none
        target.hasShadow = false
        target.backgroundColor = NSColor(Paint.panel)
        defer { overlay.orderOut(nil); target.orderOut(nil) }
        let center = NSPoint(x: target.frame.midX, y: target.frame.midY)
        target.orderFrontRegardless()
        target.displayIfNeeded()
        try await waitForWindow {
            NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0) == target.windowNumber
        }
        let before = NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0)
        XCTAssertEqual(before, target.windowNumber)
        overlay.orderFrontRegardless()
        overlay.displayIfNeeded()
        try await waitForWindow { overlay.isVisible && overlay.occlusionState.contains(.visible) }
        let hit = NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0)
        XCTAssertTrue(overlay.isVisible)
        XCTAssertTrue(overlay.ignoresMouseEvents)
        XCTAssertNotEqual(hit, overlay.windowNumber)
        XCTAssertEqual(hit, before)
        XCTAssertTrue(app.keyWindow === key)
    }

    @MainActor
    func testNativeRideBarAdjustmentsAndReturn() async throws {
        guard ProcessInfo.processInfo.environment["OPENZWIFT_WINDOW_TEST"] == "1" else { return }
        let app = NSApplication.shared
        let key = app.keyWindow
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let game = Game(previewOnly: true)
        game.start()
        game.desktopActive = true
        var returned = false
        let bar = DesktopRidePanel(game: game) { returned = true }
        defer { bar.orderOut(nil) }
        game.desktopSettings.preferences.scale = 1.15
        bar.setFrame(DesktopRideBar.frame(in: screen.visibleFrame, preferences: game.desktopSettings.preferences),
                     display: true)
        bar.orderFrontRegardless()
        let root = try XCTUnwrap(bar.contentView)
        try await waitForWindow { bar.isVisible && bar.occlusionState.contains(.visible) }
        // Only send local AppKit events to this test window. No system clicks
        // or activation, even if a different app has keyboard focus.
        func click(_ x: CGFloat) async throws {
            root.layoutSubtreeIfNeeded()
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type,
                    location: NSPoint(x: x * root.bounds.width / 390, y: root.bounds.midY), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: bar.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                bar.sendEvent(event)
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let toggle: CGFloat = 40, minus: CGFloat = 135, plus: CGFloat = 235
        let pause: CGFloat = 282, back: CGFloat = 350
        let gear = game.ride.gear
        try await click(plus)
        XCTAssertEqual(game.ride.gear, gear + 1)
        try await click(toggle)
        let watts = try XCTUnwrap(game.ride.target)
        try await click(plus)
        XCTAssertEqual(game.ride.target, watts + 5)
        try await click(minus)
        XCTAssertEqual(game.ride.target, watts)
        try await click(pause)
        XCTAssertTrue(game.paused)
        try await click(plus)
        XCTAssertEqual(game.ride.target, watts)
        try await click(pause)
        XCTAssertFalse(game.paused)
        try await click(toggle)
        XCTAssertNil(game.ride.target)
        game.showPreviewRide(Ride(rider: Rider(), source: .demo, mode: .workout))
        try await Task.sleep(for: .milliseconds(100))
        try await click(minus)
        XCTAssertEqual(game.ride.bias, -5)
        game.showPreviewRide(Ride(rider: Rider(), source: .demo, mode: .ramp))
        try await Task.sleep(for: .milliseconds(100))
        let fixed = try XCTUnwrap(game.ride.target)
        try await click(plus)
        XCTAssertEqual(game.ride.target, fixed)
        XCTAssertFalse(returned)
        try await click(back)
        XCTAssertTrue(returned)
        XCTAssertTrue(app.keyWindow === key)
    }

    @MainActor
    func testNativeLauncherClosingAsHUDHidesMainWindowKeepsRideAlive() async throws {
        guard ProcessInfo.processInfo.environment["OPENZWIFT_WINDOW_TEST"] == "1" else { return }
        let app = NSApplication.shared
        let policy = app.activationPolicy()
        if policy == .prohibited { XCTAssertTrue(app.setActivationPolicy(.accessory)) }
        defer { if policy == .prohibited { app.setActivationPolicy(policy) } }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = RideRecovery.Store(directory: folder.appendingPathComponent("Recovery"))
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .workout)
        ride.advance(seconds: 13.25, sample: .init(watts: 150, rpm: 82))
        let backup = RideBackup(store: store, elapsed: ride.elapsed)
        let game = Game(previewOnly: true)
        game.showPreviewRide(ride, backup: backup)
        let window = NSWindow(contentRect: NSRect(x: screen.visibleFrame.minX, y: screen.visibleFrame.minY,
                                                  width: 60, height: 36),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        let controller = DesktopController(game: game, window: window)
        controller.requestQuit = { XCTFail("Hiding the main window requested Quit") }
        let launcher = NSPopover()
        launcher.behavior = .transient
        let content = NSViewController()
        content.view = NSView(frame: NSRect(x: 0, y: 0, width: 64, height: 36))
        launcher.contentViewController = content
        defer {
            launcher.close()
            controller.shutDown()
            window.orderOut(nil)
        }
        let anchor = try XCTUnwrap(window.contentView)
        window.orderFrontRegardless()
        launcher.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
        try await waitForWindow { launcher.isShown && window.isVisible }
        XCTAssertTrue(launcher.isShown)
        // Match the launcher: dismiss its popover and enter on the next turn,
        // while AppKit may still be animating the transient window out.
        launcher.performClose(nil)
        await Task.yield()
        controller.enter()
        try await waitForWindow { !launcher.isShown && !window.isVisible }
        XCTAssertFalse(launcher.isShown)
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(RideApp(game: game).applicationShouldTerminateAfterLastWindowClosed(app))
        XCTAssertTrue(game.desktopActive)
        XCTAssertTrue(game.active)
        XCTAssertNil(game.result)
        let checkpoint = try store.load(backup.journal.id)
        XCTAssertNil(checkpoint.state.finished)
        XCTAssertEqual(checkpoint.points, ride.points)
    }

    @MainActor
    func testNativeMenuAndFinishWithoutActivatingGame() async throws {
        guard ProcessInfo.processInfo.environment["OPENZWIFT_WINDOW_TEST"] == "1" else { return }
        // The command-line test runner may prohibit all menu bar UI. Run as
        // an accessory to exercise the real status button without a Dock icon.
        let app = NSApplication.shared
        let policy = app.activationPolicy()
        if policy == .prohibited { XCTAssertTrue(app.setActivationPolicy(.accessory)) }
        defer { if policy == .prohibited { app.setActivationPolicy(policy) } }
        let game = Game(previewOnly: true)
        let background = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 632),
                                  styleMask: [.titled], backing: .buffered, defer: true)
        background.isReleasedWhenClosed = false
        let controller = DesktopController(game: game, window: background)
        defer { controller.shutDown() }
        game.startOnDesktop = true
        game.start()
        XCTAssertTrue(game.desktopActive)
        XCTAssertTrue(game.active)
        XCTAssertFalse(background.isVisible)
        XCTAssertNotNil(controller.status)
        let bar = try XCTUnwrap(controller.ridePanel)
        let center = NSPoint(x: bar.frame.midX, y: bar.frame.midY)
        try await waitForWindow {
            NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0) == bar.windowNumber
        }
        XCTAssertEqual(NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0), bar.windowNumber)
        game.desktopSettings.preferences.showsRideControls = false
        try await waitForWindow { !bar.isVisible }
        XCTAssertFalse(bar.isVisible)
        game.desktopSettings.preferences.showsRideControls = true
        try await waitForWindow { bar.isVisible }
        XCTAssertTrue(bar.isVisible)
        let button = try XCTUnwrap(controller.status?.button)
        // isVisible becomes true before macOS places the menu item on screen.
        try await waitForWindow {
            guard let window = button.window, let screen = window.screen else { return false }
            return window.occlusionState.contains(.visible) && screen.frame.intersects(window.frame)
        }
        button.performClick(nil)
        try await waitForWindow { controller.popover?.isShown == true }
        let panel = try XCTUnwrap(controller.popover)
        XCTAssertTrue(panel.isShown)
        XCTAssertGreaterThan(panel.contentSize.width, 375)
        XCTAssertGreaterThan(panel.contentSize.height, 490)
        game.advancePreview(seconds: 10)
        game.finish()
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(game.desktopActive)
        XCTAssertNotNil(game.result)
        XCTAssertFalse(game.desktopSettings.endShortcut)
        XCTAssertFalse(background.isVisible)
        controller.shutDown()
        XCTAssertNil(controller.status)
        XCTAssertFalse(bar.isVisible)
        XCTAssertNil(controller.ridePanel)
        XCTAssertFalse(game.desktopActive)
        XCTAssertTrue(game.library.history.isEmpty)
    }
}
