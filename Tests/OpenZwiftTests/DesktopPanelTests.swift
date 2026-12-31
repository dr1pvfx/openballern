import AppKit
import XCTest
@testable import OpenZwift

final class DesktopPanelTests: XCTestCase {
    @MainActor
    func testClosingTransientWindowsNeverQuitsTheGame() async {
        let app = NSApplication.shared
        let game = Game(previewOnly: true)
        let delegate = RideApp(game: game)
        let main = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        main.isReleasedWhenClosed = false
        let controller = DesktopController(game: game, window: main)
        var requests = 0
        controller.requestQuit = { requests += 1 }
        defer { controller.shutDown() }
        game.start()
        game.advancePreview(seconds: 10)
        game.desktopActive = true
        let transient = NSPanel(contentRect: .zero, styleMask: .nonactivatingPanel, backing: .buffered, defer: true)
        XCTAssertTrue(controller.windowShouldClose(transient))
        XCTAssertFalse(delegate.applicationShouldTerminateAfterLastWindowClosed(app))
        XCTAssertFalse(controller.windowShouldClose(main))
        XCTAssertEqual(requests, 0)
        game.desktopActive = false
        // A popover can finish closing after the return transition.
        XCTAssertFalse(delegate.applicationShouldTerminateAfterLastWindowClosed(app))
        game.advancePreview(seconds: 2)
        XCTAssertEqual(game.ride.points.count, 12)
        XCTAssertNil(game.result)
        XCTAssertFalse(controller.windowShouldClose(main))
        XCTAssertEqual(requests, 1)
    }

    @MainActor
    func testHUDGeometryDoesNotDoubleCountNotchOrMenuBar() async {
        let display = NSRect(x: -1728, y: 200, width: 1728, height: 1117)
        let visible = NSRect(x: -1652, y: 250, width: 1652, height: 1040)
        let safe = NSEdgeInsets(top: 38, left: 0, bottom: 0, right: 0)
        XCTAssertEqual(DesktopPanel.hudFrame(screen: display, visible: visible, safeArea: safe),
                       NSRect(x: 76, y: 50, width: 1652, height: 1029))

        let below = NSRect(x: 450, y: -1080, width: 1920, height: 1080)
        let insets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        XCTAssertEqual(DesktopPanel.hudFrame(screen: below, visible: below, safeArea: insets),
                       NSRect(origin: .zero, size: below.size))
        XCTAssertEqual(DesktopPanel.hudFrame(screen: below, visible: .zero, safeArea: safe),
                       NSRect(x: 0, y: 0, width: 1920, height: 1042))
    }

    @MainActor
    func testRideControlsStayInSelectedCornerAndAcceptFirstClickWithoutFocus() async throws {
        _ = NSApplication.shared
        let panel = DesktopRidePanel(game: Game(previewOnly: true), back: {})
        defer { panel.close() }
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        let host = try XCTUnwrap(panel.contentView)
        XCTAssertTrue(host.acceptsFirstMouse(for: nil))

        let usable = CGRect(x: -904, y: 120, width: 800, height: 550)
        var prefs = DesktopPreferences()
        prefs.preset = .full
        prefs.scale = 1.6
        let portrait = CGRect(x: 0, y: 0, width: 900, height: 1440)
        XCTAssertLessThan(DesktopRideBar.frame(in: portrait, preferences: prefs).maxX, portrait.midX)
        for corner in DesktopCorner.allCases {
            prefs.corner = corner
            for scale in [0.7, 1, 1.6] {
                prefs.scale = scale
                let frame = DesktopRideBar.frame(in: usable, preferences: prefs)
                XCTAssertTrue(usable.contains(frame))
                XCTAssertEqual(corner.left ? frame.minX - usable.minX : usable.maxX - frame.maxX, 18)
                XCTAssertEqual(corner.top ? usable.maxY - frame.maxY : frame.minY - usable.minY, 18)
                XCTAssertFalse(frame.contains(CGPoint(x: usable.midX, y: usable.midY)))
            }
        }
    }

    @MainActor
    func testHiddenPanelIsTransparentClickThroughAndNeverTakesFocus() async throws {
        let app = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("No AppKit display available") }
        let key = app.keyWindow, main = app.mainWindow
        let panel = DesktopPanel(game: Game(previewOnly: true), settings: DesktopSettings(defaults: nil), screen: screen)
        defer { panel.close() }

        XCTAssertFalse(panel.isVisible)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertFalse(panel.styleMask.contains(.titled))
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.acceptsMouseMovedEvents)
        XCTAssertFalse(panel.isOpaque)
        XCTAssertFalse(panel.hasShadow)
        XCTAssertEqual(panel.backgroundColor.alphaComponent, 0)
        XCTAssertEqual(panel.appearance?.name, .darkAqua)
        XCTAssertEqual(panel.level, .floating)
        XCTAssertTrue(panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary,
                                                         .canJoinAllApplications, .ignoresCycle]))
        for display in NSScreen.screens {
            panel.position(on: display)
            XCTAssertEqual(panel.frame, display.frame)
            let root = try XCTUnwrap(panel.contentView)
            root.layoutSubtreeIfNeeded()
            XCTAssertEqual(root.bounds, NSRect(origin: .zero, size: display.frame.size))
            let hud = try XCTUnwrap(root.subviews.first)
            XCTAssertEqual(hud.frame, DesktopPanel.hudFrame(screen: display.frame, visible: display.visibleFrame,
                                                           safeArea: display.safeAreaInsets))
        }
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(app.keyWindow === key)
        XCTAssertTrue(app.mainWindow === main)
    }
}
