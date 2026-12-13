import Foundation
import XCTest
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

    @MainActor
    func testOptInPauseAndFallback() async throws {
        let bridge = TrainerBridge(directory: path)
        let trainer = Trainer(bridge: bridge, executable: nil)
        var ride = Ride(rider: Rider(), source: .demo, mode: .free)
        ride.advance(seconds: 33, sample: SensorSample())
        trainer.tick(ride: ride, now: 1)
        XCTAssertNil(bridge.current())
        trainer.enabled = true
        trainer.tick(ride: ride, now: 3)
        XCTAssertEqual(trainer.author, "Local coach")
        XCTAssertNotNil(bridge.current())
        trainer.suspend()
        XCTAssertNil(bridge.current())
        XCTAssertTrue(trainer.hint.isEmpty)
        trainer.tick(ride: ride, now: 4)
        XCTAssertNotNil(bridge.current())
        trainer.enabled = false
        XCTAssertNil(bridge.current())
    }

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
