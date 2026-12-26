import SwiftUI
import XCTest
@testable import OpenZwift

final class RideComputerTests: XCTestCase {
    func testRollingWindowsIncludeCoastingAndIgnoreMissingSensors() {
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        XCTAssertNil(ride.recentPower(seconds: 300))
        XCTAssertNil(ride.metrics.averageHeart)
        XCTAssertNil(ride.metrics.averageCadence)
        ride.advance(seconds: 1, sample: .init(watts: 600, rpm: 120, bpm: 180))
        XCTAssertNil(ride.recentPower(seconds: 300))
        XCTAssertEqual(ride.recentPower(seconds: 300, allowPartial: true), 600)
        ride.advance(seconds: 150, sample: .init(watts: 0, rpm: 0, bpm: nil))
        ride.advance(seconds: 148, sample: .init(watts: 200, rpm: nil, bpm: 0))
        XCTAssertEqual(ride.points.count, 299)
        XCTAssertNil(ride.recentPower(seconds: 300))
        XCTAssertEqual(ride.lastFiveMinutes.averageHeart, 180)
        ride.advance(seconds: 1, sample: .init(watts: 200, rpm: 80, bpm: 130))
        XCTAssertEqual(ride.recentPower(seconds: 300), 101)
        XCTAssertEqual(ride.lastFiveMinutes.averageHeart, 155)
        ride.advance(seconds: 1, sample: .init(watts: 200, rpm: 80, bpm: 132))
        XCTAssertEqual(ride.recentPower(seconds: 300), 100)
        XCTAssertEqual(ride.recentPower(seconds: 60), 200)
        XCTAssertEqual(ride.lastFiveMinutes.averageHeart, 131)
        XCTAssertEqual(ride.metrics.averageHeart, 147)
        XCTAssertEqual(ride.metrics.peakHeart, 180)
        XCTAssertEqual(ride.lastFiveMinutes.averageCadence, 1)
        XCTAssertEqual(ride.metrics.averageCadence, 2)
        XCTAssertEqual(ride.meanPower, 102)
    }

    func testHeartChangeNeedsContinuousReadingsOneMinuteApart() {
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        ride.advance(seconds: 60, sample: .init(watts: 200, bpm: 155))
        XCTAssertNil(ride.heartChangePerMinute)
        ride.advance(seconds: 1, sample: .init(watts: 80, bpm: 138))
        XCTAssertEqual(ride.heartChangePerMinute, -17)
        ride.advance(seconds: 60, sample: .init(watts: 260, bpm: 149))
        XCTAssertEqual(ride.heartChangePerMinute, 11)
        ride.advance(seconds: 1, sample: .init(watts: 200, bpm: nil))
        XCTAssertNil(ride.heartChangePerMinute)
        ride.advance(seconds: 60, sample: .init(watts: 200, bpm: 160))
        XCTAssertNil(ride.heartChangePerMinute)
        ride.advance(seconds: 1, sample: .init(watts: 200, bpm: 160))
        XCTAssertEqual(ride.heartChangePerMinute, 0)
    }

    func testRestoredRideIncludesEarlierReadingsAndContinuesRecording() throws {
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        ride.advance(seconds: 300, sample: .init(watts: 260, rpm: 90, bpm: 154))
        ride.advance(seconds: 60, sample: .init(watts: 110, rpm: 78, bpm: 130))
        let recovery = RideRecovery(id: UUID(), header: try ride.recoveryHeader(startedAt: Date()),
                                    state: ride.recoveryState, points: ride.points, fixes: [], revision: 1)
        var restored = try Ride(recovery: recovery)
        XCTAssertEqual(restored.metrics.averageHeart, 150)
        XCTAssertEqual(restored.heartChangePerMinute, -24)
        XCTAssertEqual(restored.recentPower(seconds: 300), 230)
        XCTAssertEqual(restored.metrics.averageCadence, 88)
        restored.advance(seconds: 120, sample: .init(watts: 90, rpm: 60, bpm: 110))
        XCTAssertEqual(restored.metrics.averageHeart, 140)
        XCTAssertEqual(restored.lastFiveMinutes.averageCadence, 76)
        XCTAssertEqual(ride.metrics.averageHeart, 150)
    }

    @MainActor
    func testPagesWrapAndLayoutPersistsIndependently() async throws {
        let suite = "RideComputerTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = RideHUDSettings(defaults: defaults)
        XCTAssertEqual(settings.page, .rider)
        XCTAssertFalse(settings.showStats)
        for page in RideComputerPage.allCases {
            XCTAssertEqual(settings.page, page)
            let next = page.neighbor(forward: true)
            XCTAssertEqual(next.neighbor(forward: false), page)
            settings.page = next
        }
        XCTAssertEqual(settings.page, .rider)
        settings.page = .fiveMinutes
        settings.showStats = true
        settings.showGraph = true
        settings.graphHeart = false
        settings.graphCadence = true
        settings.graphRange = .thirty
        let restored = RideHUDSettings(defaults: defaults)
        XCTAssertEqual(restored.page, .fiveMinutes)
        XCTAssertTrue(restored.showStats)
        XCTAssertTrue(restored.showGraph)
        XCTAssertFalse(restored.graphHeart)
        XCTAssertTrue(restored.graphCadence)
        XCTAssertEqual(restored.graphRange, .thirty)
        let preview = Game(previewOnly: true)
        XCTAssertEqual(preview.hudSettings.page, .rider)
        XCTAssertFalse(preview.hudSettings.showStats)
        XCTAssertFalse(preview.hudSettings.showGraph)
        XCTAssertTrue(preview.hudSettings.graphHeart)
        XCTAssertEqual(preview.hudSettings.graphRange, .ride)
    }

    @MainActor
    func testComputerAndStatsUseTranslucentEdgesAndLeaveTheRoadClear() async throws {
        _ = NSApplication.shared
        let game = Game(previewOnly: true)
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        ride.advance(seconds: 45, sample: .init(watts: 185, rpm: 83, bpm: 142))
        game.showPreviewRide(ride)
        func render() throws -> NSBitmapImageRep {
            let hud = RideOverlay(game: game).frame(width: 1170, height: 715)
            return NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: hud).cgImage))
        }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        for page in RideComputerPage.allCases {
            game.hudSettings.page = page
            let pixels = try render()
            for (x, y) in [(25, 45), (300, 40), (900, 590)] {
                let alpha = try XCTUnwrap(pixels.colorAt(x: x, y: y)).alphaComponent
                XCTAssertTrue(reduced ? alpha == 1 : (0.5...0.8).contains(alpha), "\(page) at \(x), \(y) has alpha \(alpha)")
            }
            for (x, y) in [(145, 210), (585, 85), (585, 350), (1025, 530)] {
                XCTAssertEqual(pixels.colorAt(x: x, y: y)?.alphaComponent, 0, "\(page) at \(x), \(y)")
            }
        }

        game.hudSettings.showStats = true
        let expanded = try render()
        for (x, y) in [(145, 210), (585, 85)] {
            XCTAssertGreaterThan(expanded.colorAt(x: x, y: y)?.alphaComponent ?? 0, 0.5)
        }
        XCTAssertEqual(expanded.colorAt(x: 585, y: 350)?.alphaComponent, 0)
    }

    @MainActor
    func testNativePageArrowsAndStatsToggle() async throws {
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

        // Exercise the real SwiftUI buttons in an offscreen window.
        func press(_ x: CGFloat, _ y: CGFloat) async throws {
            host.layoutSubtreeIfNeeded()
            let point = NSPoint(x: x, y: rect.height - y)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                            timestamp: ProcessInfo.processInfo.systemUptime,
                                                            windowNumber: window.windowNumber, context: nil,
                                                            eventNumber: 1, clickCount: 1, pressure: 1))
                window.sendEvent(event)
                try await Task.sleep(for: .milliseconds(50))
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        try await Task.sleep(for: .milliseconds(250))
        for page in RideComputerPage.allCases.dropFirst() {
            try await press(1132, 584)
            XCTAssertEqual(game.hudSettings.page, page)
            XCTAssertNil(game.panel)
        }
        try await press(834, 40)
        XCTAssertTrue(game.hudSettings.showStats)
        XCTAssertEqual(game.hudSettings.page, .power)
        try await press(750, 40)
        XCTAssertTrue(game.hudSettings.showGraph)
        try await press(911, 581)
        XCTAssertEqual(game.hudSettings.graphRange, .fifteen)
        try await press(390, 581)
        XCTAssertTrue(game.hudSettings.graphCadence)
        try await press(1130, 581)
        XCTAssertFalse(game.hudSettings.showGraph)
        XCTAssertTrue(game.hudSettings.showStats)
        try await press(914, 584)
        XCTAssertEqual(game.hudSettings.page, .heart)
        try await press(1132, 584)
        try await press(1132, 584)
        XCTAssertEqual(game.hudSettings.page, .rider)
        try await press(1023, 650)
        XCTAssertEqual(game.panel, .career)
    }
}
