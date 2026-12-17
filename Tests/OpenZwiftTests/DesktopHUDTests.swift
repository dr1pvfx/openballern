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
        let restored = DesktopSettings(defaults: defaults)
        XCTAssertEqual(restored.preferences, settings.preferences)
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
        try await Task.sleep(nanoseconds: 80_000_000)
        let before = NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0)
        XCTAssertEqual(before, target.windowNumber)
        overlay.orderFrontRegardless()
        overlay.displayIfNeeded()
        try await Task.sleep(nanoseconds: 80_000_000)
        let hit = NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0)
        XCTAssertTrue(overlay.isVisible)
        XCTAssertTrue(overlay.ignoresMouseEvents)
        XCTAssertNotEqual(hit, overlay.windowNumber)
        XCTAssertEqual(hit, before)
        XCTAssertTrue(app.keyWindow === key)
    }

    @MainActor
    func testNativeMenuAndFinishWithoutActivatingGame() async throws {
        guard ProcessInfo.processInfo.environment["OPENZWIFT_WINDOW_TEST"] == "1" else { return }
        _ = NSApplication.shared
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
        try await Task.sleep(nanoseconds: 100_000_000)
        let button = try XCTUnwrap(controller.status?.button)
        button.performClick(nil)
        try await Task.sleep(nanoseconds: 100_000_000)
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
        XCTAssertFalse(game.desktopActive)
        XCTAssertTrue(game.library.history.isEmpty)
    }
}
