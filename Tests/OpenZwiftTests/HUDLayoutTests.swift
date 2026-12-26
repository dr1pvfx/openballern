import SwiftUI
import XCTest
@testable import OpenZwift

final class HUDLayoutTests: XCTestCase {
    func testEveryPanelPreservesFieldsAcrossLayoutChanges() {
        for panel in HUDPanel.allCases {
            for origin in panel.layouts {
                for destination in panel.layouts {
                    var config = panel.preset
                    config.resize(origin, panel: panel)
                    config.fields[0] = .heartChange
                    config.resize(destination, panel: panel)
                    XCTAssertEqual(config.layout, destination)
                    XCTAssertEqual(config.fields.first, .heartChange)
                    XCTAssertTrue(config.valid(for: panel))
                }
            }
        }
        var preset = HUDPanel.topLeft.preset
        preset.resize(.triple, panel: .topLeft)
        XCTAssertEqual(preset.fields, [.drivePower, .heart, .cadence])
        preset.resize(.classic, panel: .topLeft)
        XCTAssertEqual(preset, HUDPanel.topLeft.preset)
    }

    @MainActor
    func testSavingTopFieldsIsIndependentOfPageAndGraph() async throws {
        let suite = "HUDLayoutTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = RideHUDSettings(defaults: defaults)
        settings.page = .rider
        settings.dockGraph()
        let editor = ComputerSession(settings: settings, section: .topLeft, slot: 2)
        XCTAssertEqual(editor.startSlot, 2)
        editor.hud.topLeft = HUDFields(layout: .grid, fields: [.averageHeart, .power5min, .cadence, .work])
        editor.hud.topCenter = HUDFields(layout: .single, fields: [.distance])
        editor.hud.stats = HUDFields(layout: .split, fields: [.heartChange, .cda])
        editor.hud.bindings = ["clickLeft": .previousPage, "key.1": .page1]
        XCTAssertEqual(settings.hud, HUDConfiguration())
        XCTAssertTrue(editor.save())
        let restored = RideHUDSettings(defaults: defaults)
        XCTAssertEqual(restored.hud, editor.hud)
        XCTAssertEqual(restored.page, .rider)
        XCTAssertTrue(restored.compactGraph)
        XCTAssertEqual(restored.mappedButtons, [.clickLeft])
        editor.hud.topCenter = HUDPanel.topLeft.preset
        XCTAssertFalse(editor.save())
        XCTAssertEqual(settings.hud, restored.hud)
        defaults.set(try JSONEncoder().encode(editor.hud), forKey: "RideHUD.configuration.v1")
        XCTAssertEqual(RideHUDSettings(defaults: defaults).hud, HUDConfiguration())
    }

    @MainActor
    func testRenderCustomPanelsWithHistoryAndLongValues() async throws {
        _ = NSApplication.shared
        let game = Game(previewOnly: true)
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        ride.advance(seconds: 3710, sample: .init(watts: 1234, rpm: 119, bpm: 177))
        game.showPreviewRide(ride)
        let settings = game.hudSettings
        settings.showStats = true
        settings.dockGraph()
        for i in HUDPanel.topLeft.layouts.indices {
            var hud = HUDConfiguration()
            for panel in HUDPanel.allCases {
                hud[panel].resize(panel.layouts[i], panel: panel)
                hud[panel].fields[0] = .elapsed
            }
            XCTAssertTrue(settings.saveHUD(hud))
            settings.showGraph = i.isMultiple(of: 2)
            let view = RideOverlay(game: game).frame(width: 1170, height: 715)
            let pixels = NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: view).cgImage))
            XCTAssertGreaterThan(pixels.colorAt(x: 32, y: 58)?.alphaComponent ?? 0, 0.5)
            XCTAssertGreaterThan(pixels.colorAt(x: 520, y: 72)?.alphaComponent ?? 0, 0.5)
            XCTAssertEqual(pixels.colorAt(x: 585, y: 350)?.alphaComponent, 0)
        }
    }

    @MainActor
    func testNativeFieldEditorAndControllerAssignment() async throws {
        guard ProcessInfo.processInfo.environment["OPENZWIFT_WINDOW_TEST"] == "1" else { return }
        _ = NSApplication.shared
        let game = Game(previewOnly: true)
        game.start()
        game.advancePreview(seconds: 120)
        let rect = NSRect(x: 0, y: 0, width: 1170, height: 715)
        let host = NSHostingView(rootView: RideOverlay(game: game).frame(width: rect.width, height: rect.height))
        let window = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.contentView = host
        host.frame = rect
        window.setFrameOrigin(NSPoint(x: -9999, y: -9999))
        window.animationBehavior = .none
        window.alphaValue = 0.01
        window.orderFrontRegardless()
        defer {
            window.orderOut(nil)
            window.contentView = nil
        }
        func tap(_ x: CGFloat, _ y: CGFloat, in surface: NSWindow) async throws {
            surface.contentView?.layoutSubtreeIfNeeded()
            let point = NSPoint(x: x, y: try XCTUnwrap(surface.contentView?.bounds.height) - y)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                            timestamp: ProcessInfo.processInfo.systemUptime,
                                                            windowNumber: surface.windowNumber, context: nil,
                                                            eventNumber: 1, clickCount: 1, pressure: 1))
                surface.sendEvent(event)
                try await Task.sleep(for: .milliseconds(50))
            }
            try await Task.sleep(for: .milliseconds(160))
        }
        try await Task.sleep(for: .milliseconds(220))
        try await tap(72, 54, in: window)
        try await Task.sleep(for: .milliseconds(300))
        let editor = try XCTUnwrap(game.computerEditor)
        XCTAssertEqual(editor.section, .topLeft)
        XCTAssertEqual(editor.startSlot, 0)
        let sheet = try XCTUnwrap(window.attachedSheet)
        try await tap(78, 312, in: sheet) // Power category
        try await tap(263, 357, in: sheet) // Average power
        XCTAssertEqual(editor.hud.topLeft.fields.first, .averagePower)
        XCTAssertEqual(game.hudSettings.hud.topLeft, HUDPanel.topLeft.preset)
        try await tap(415, 42, in: sheet) // Controls tab
        XCTAssertEqual(editor.section, .controls)
        try await tap(390, 239, in: sheet) // Toggle extra stats
        XCTAssertEqual(editor.hud.bindings["clickPlus"], .stats)
        let size = try XCTUnwrap(sheet.contentView?.bounds.size)
        try await tap(size.width - 80, size.height - 46, in: sheet)
        try await Task.sleep(for: .milliseconds(320))
        XCTAssertNil(window.attachedSheet)
        XCTAssertEqual(game.hudSettings.hud.topLeft.fields.first, .averagePower)
        XCTAssertTrue(game.devices.onRideButton?(.clickPlus) == true)
        XCTAssertTrue(game.hudSettings.showStats)
    }
}
