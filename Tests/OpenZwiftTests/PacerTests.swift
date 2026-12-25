import XCTest
@testable import OpenZwift

final class PacerTests: XCTestCase {
    private let id = "bot-12345678-0001"

    private func snapshot(joined: Bool = true, gap: Double = 17, leader: Bool = true) throws -> OnlineState {
        let frame = """
        {"type":"state","count":1,"green":false,"pace":10.2,"leader":"","best":0,"last":0,
         "pacer":{"id":"\(id)","name":"Bot · Inês Reis","speed":8.4,"gap":\(gap),"size":5,"joined":\(joined)},
         "riders":[{"id":"\(id)","name":"Bot · Inês Reis","bot":true,"pacer":\(leader),
                    "distance":17,"speed":8.4,"watts":165,"rpm":86,"bike":"brff",
                    "color":54321,"green":false,"demo":true}]}
        """
        guard case .state(let state) = try OnlineEvent.decode(Data(frame.utf8)) else { throw OnlineError.badResponse }
        return state
    }

    func testPaceRequiresFreshMatchingSelection() throws {
        let state = try snapshot()
        XCTAssertEqual(state.pacer?.hudName, "Inês Reis")
        XCTAssertEqual(state.groupPace(banded: false, pacerID: id, active: true, age: 0.25), 10.2)
        XCTAssertEqual(state.groupPace(banded: false, pacerID: nil, active: true, age: 0.25), 0)
        XCTAssertEqual(state.groupPace(banded: false, pacerID: "other", active: true, age: 0.25), 0)
        XCTAssertEqual(state.groupPace(banded: false, pacerID: id, active: false, age: 0.25), 0)
        XCTAssertEqual(state.groupPace(banded: false, pacerID: id, active: true, age: 2), 0)
        XCTAssertEqual(state.groupPace(banded: true, pacerID: id, active: true, age: 0.25), 0)
        let pending = try snapshot(joined: false)
        XCTAssertEqual(pending.groupPace(banded: false, pacerID: id, active: true, age: 0.25), 0)
        var noOffer = state
        noOffer.pacer = nil
        XCTAssertEqual(noOffer.groupPace(banded: false, pacerID: id, active: true, age: 0.25), 0)
        XCTAssertEqual(noOffer.groupPace(banded: true, pacerID: nil, active: true, age: 0.25), 10.2)
    }

    func testInvalidAndBlockedLeadersDisappear() throws {
        XCTAssertNil(try snapshot(gap: 1000).pacer)
        XCTAssertNil(try snapshot(leader: false).pacer)
        var state = try snapshot()
        var blocks = RiderBlocks()
        blocks.connect(to: OnlineServer("https://example.org"))
        blocks.block(BlockTarget(id: id, name: "Bot · Inês Reis", session: UUID()))
        blocks.filter(&state)
        XCTAssertNil(state.pacer)
        XCTAssertEqual(state.groupPace(banded: false, pacerID: id, active: true, age: 0.25), 0)
    }

    func testGroupPaceUsesPedallingPhysicsAndRespectsSprintAndTestExclusions() {
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free, world: .glenmore)
        let pedalling = SensorSample(watts: 185, rpm: 82)
        ride.advance(seconds: 0.5, sample: SensorSample(watts: 0, rpm: 0), groupPace: 10)
        XCTAssertEqual(ride.distance, 0)
        ride.advance(seconds: 0.5, sample: pedalling, groupPace: 10)
        XCTAssertEqual(ride.assistance, .band)
        XCTAssertGreaterThan(ride.speed, 0)
        XCTAssertLessThan(ride.speed, 10)
        XCTAssertLessThan(ride.distance, 2)
        ride.distance = 201
        ride.advance(seconds: 0.5, sample: pedalling, groupPace: 10)
        XCTAssertEqual(ride.assistance, .none)
        ride.mode = .twenty
        ride.distance = 10
        ride.advance(seconds: 0.5, sample: pedalling, groupPace: 10)
        XCTAssertEqual(ride.assistance, .none)
    }

    @MainActor
    func testLoopbackJoinLeaveAndBlockPacer() async throws {
        guard let address = ProcessInfo.processInfo.environment["OPENZWIFT_TEST_SERVER"],
              OnlineServer(address)?.url.host == "127.0.0.1" else {
            throw XCTSkip("Set OPENZWIFT_TEST_SERVER to an isolated loopback URL.")
        }
        let client = Multiplayer()
        defer { client.reset() }
        client.address = address
        await client.join(.guest)
        XCTAssertTrue(client.enabled, client.error ?? "Could not join")
        var ride = Ride(rider: Rider(), source: .demo, mode: .free, world: .glenmore)
        client.start(ride: ride)
        func pump(file: StaticString = #filePath, line: UInt = #line, until ready: () -> Bool) async throws {
            for _ in 0..<50 {
                client.tick(ride: ride, paused: false)
                if ready() { return }
                try await Task.sleep(for: .milliseconds(100))
                ride.distance += ride.speed * 0.1
            }
            XCTFail("Timed out waiting for a pacer snapshot", file: file, line: line)
            throw URLError(.timedOut)
        }
        try await pump { client.pacerOffer != nil }
        let pacer = try XCTUnwrap(client.pacerOffer)
        XCTAssertFalse(pacer.joined)
        XCTAssertEqual(client.pace, 0)
        client.togglePacer("other")
        XCTAssertNil(client.pacerID)
        client.togglePacer(pacer.id)
        XCTAssertEqual(client.pace, 0)
        ride.speed = 8
        ride.rpm = 85
        ride.watts = 165
        try await pump { client.pace > 0 }
        XCTAssertEqual(client.pacerOffer?.id, pacer.id)
        XCTAssertTrue(client.pacerOffer?.joined == true)
        XCTAssertFalse(client.banded)
        client.togglePacer(pacer.id)
        XCTAssertEqual(client.pace, 0)
        try await pump { client.pacerOffer?.joined == false }
        client.togglePacer(pacer.id)
        try await pump { client.pace > 0 }
        client.tick(ride: ride, paused: true)
        XCTAssertNil(client.pacerID)
        XCTAssertEqual(client.pace, 0)
        try await pump { client.pacerOffer?.joined == false }
        client.togglePacer(pacer.id)
        try await pump { client.pace > 0 }
        client.requestBlock(pacer.id)
        XCTAssertTrue(client.block(try XCTUnwrap(client.blockCandidate)))
        XCTAssertNil(client.pacerOffer)
        XCTAssertNil(client.pacerID)
        XCTAssertEqual(client.pace, 0)
    }
}
