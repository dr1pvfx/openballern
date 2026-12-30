import Foundation
import XCTest
#if os(macOS)
import SwiftUI
#endif
@testable import OpenZwift

final class TrainerBridgeTests: XCTestCase {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    override func tearDown() {
        try? FileManager.default.removeItem(at: path)
        super.tearDown()
    }

    private func call(_ tool: String, _ arguments: [String: String] = [:]) throws -> (String, Bool) {
        let request: [String: Any] = ["id": 13, "jsonrpc": "2.0", "method": "tools/call",
                                     "params": ["name": tool,"arguments": arguments] as [String: Any]]
        let raw = try JSONSerialization.data(withJSONObject: request)
        let data = try XCTUnwrap(TrainerBridge(directory: path).handle(raw))
        let response = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        let blocks = try XCTUnwrap(result["content"] as? [[String: String]])
        return (try XCTUnwrap(blocks.first?["text"]), try XCTUnwrap(result["isError"] as? Bool))
    }

    func testSessionAndCueIsolation() throws {
        let bridge = TrainerBridge(directory: path)
        var ride = Ride(rider: Rider(name: "never shared"), source: .demo, mode: .workout)
        ride.advance(seconds: 333, sample: SensorSample())
        let frame = CoachFrame(ride: ride, id: UUID())
        XCTAssertEqual(frame.recent.count, 10)
        XCTAssertEqual(frame.recent.first?.startSecond, 33)
        XCTAssertEqual(frame.plan.count, 7)
        XCTAssertTrue(try call("ride_stats").1)
        try bridge.publish(frame)
        let (json, error) = try call("ride_stats")
        XCTAssertFalse(error)
        XCTAssertFalse(json.contains("never shared"))
        XCTAssertTrue(json.contains(frame.id.uuidString))
        XCTAssertTrue(try call("show_hint", ["ride_id": UUID().uuidString, "message": "Stale"]).1)
        XCTAssertTrue(try call("show_hint", ["ride_id": frame.id.uuidString, "message": String(repeating: "a", count: 161)]).1)
        XCTAssertFalse(try call("show_hint", ["ride_id": frame.id.uuidString, "message": "Smooth cadence"]).1)
        XCTAssertEqual(bridge.receive(id: frame.id)?.message, "Smooth cadence")
        XCTAssertNil(bridge.receive(id: frame.id))
        XCTAssertNil(bridge.current(now: frame.time.addingTimeInterval(10)))
        bridge.clear()
        XCTAssertTrue(try call("ride_stats").1)
    }

    #if os(macOS)
    @MainActor
    func testOnlyMCPHintsEvenWithLegacyOnDevicePreference() async throws {
        let suite = "test." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        preferences.set(true, forKey: "coach.onDevice")
        let bridge = TrainerBridge(directory: path)
        let trainer = Trainer(bridge: bridge, preferences: preferences)
        var ride = Ride(rider: Rider(), source: .demo, mode: .workout)
        ride.advance(seconds: 540, sample: SensorSample())
        trainer.tick(ride: ride, now: 1)
        XCTAssertNil(bridge.current())
        trainer.enabled = true
        trainer.tick(ride: ride, now: 3)
        XCTAssertTrue(trainer.hint.isEmpty)
        let frame = try XCTUnwrap(bridge.current())
        let message = "You’re halfway through this block."
        let cue = ["ride_id": frame.id.uuidString, "message": message]
        XCTAssertFalse(try call("show_hint", cue).1)
        trainer.tick(ride: ride, now: 4)
        XCTAssertEqual(trainer.hint, message)
        trainer.tick(ride: ride, now: 24)
        XCTAssertTrue(trainer.hint.isEmpty)
        XCTAssertFalse(try call("show_hint", cue).1)
        trainer.tick(ride: ride, now: 25)
        XCTAssertEqual(trainer.hint, message)
        XCTAssertFalse(try call("clear_hint", ["ride_id": frame.id.uuidString]).1)
        trainer.tick(ride: ride, now: 26)
        XCTAssertTrue(trainer.hint.isEmpty)
        XCTAssertFalse(try call("show_hint", cue).1)
        trainer.suspend()
        XCTAssertNil(bridge.current())
        trainer.tick(ride: ride, now: 27)
        XCTAssertTrue(trainer.hint.isEmpty)
        XCTAssertNotEqual(try XCTUnwrap(bridge.current()).id, frame.id)
        XCTAssertTrue(try call("show_hint", cue).1)
        trainer.stop()
        XCTAssertNil(bridge.current())
        trainer.tick(ride: ride, now: 28)
        XCTAssertNotNil(bridge.current())
        trainer.enabled = false
        XCTAssertNil(bridge.current())
        XCTAssertTrue(try call("ride_stats").1)
    }

    @MainActor
    func testMailboxFailureClearsHintsAndInvalidatesSession() async throws {
        let bridge = TrainerBridge(directory: path)
        let trainer = Trainer(bridge: bridge)
        let ride = Ride(rider: Rider(), source: .demo, mode: .free)
        trainer.enabled = true
        trainer.tick(ride: ride, now: 1)
        let frame = try XCTUnwrap(bridge.current())
        XCTAssertFalse(try call("show_hint", ["ride_id": frame.id.uuidString, "message": "Smooth cadence"]).1)
        trainer.tick(ride: ride, now: 2)
        XCTAssertEqual(trainer.hint, "Smooth cadence")
        try FileManager.default.removeItem(at: path)
        try Data().write(to: path)
        trainer.tick(ride: ride, now: 3)
        XCTAssertTrue(trainer.hint.isEmpty)
        XCTAssertNil(bridge.current())
        try FileManager.default.removeItem(at: path)
        trainer.tick(ride: ride, now: 4)
        XCTAssertNotEqual(try XCTUnwrap(bridge.current()).id, frame.id)
        XCTAssertTrue(trainer.hint.isEmpty)
    }

    @MainActor
    func testCoachPanels() async throws {
        _ = NSApplication.shared
        let bridge = TrainerBridge(directory: path)
        let trainer = Trainer(bridge: bridge)
        trainer.enabled = true
        try await checkPanel(TrainerPane(coach: trainer), name: "CoachSettings")
        let ride = Ride(rider: Rider(), source: .demo, mode: .workout)
        trainer.tick(ride: ride, now: 1)
        let frame = try XCTUnwrap(bridge.current())
        XCTAssertFalse(try call("show_hint", ["ride_id": frame.id.uuidString, "message": "Your cadence is steady."]).1)
        trainer.tick(ride: ride, now: 2)
        try await checkPanel(TrainerHUD(coach: trainer), name: "CoachHint")
    }

    @MainActor private func checkPanel(_ panel: some View, name: String) async throws {
        let rect = NSRect(x: 0, y: 0, width: 820, height: 410)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: panel.foregroundStyle(.white).preferredColorScheme(.dark)
            .tint(Paint.orange).frame(width: rect.width, height: rect.height).background(Paint.ink))
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.fittingSize, rect.size)
        guard let directory = ProcessInfo.processInfo.environment["OPENBALLERN_SETUP_PREVIEWS"] else { return }
        try await Task.sleep(for: .milliseconds(150))
        let pixels = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: rect))
        host.cacheDisplay(in: rect, to: pixels)
        let png = try XCTUnwrap(pixels.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }
    #endif

    func testLibraryCSVBackfill() throws {
        let input = "header\n1,203,85,130,5.75,20.7,-0.5,4,\n2,212,,,11.5,20.7,-0.45,,212"
        let points = try Library.decodeCSV(input)
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points.first?.speed ?? 0, 5.75, accuracy: 0.0001)
        XCTAssertEqual(points.last?.erg, 212)
        XCTAssertNil(points.last?.heart)
        XCTAssertThrowsError(try Library.decodeCSV("header\n2,1"))
    }
}
