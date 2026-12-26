import XCTest
@testable import OpenZwift

final class OnlineBotTests: XCTestCase {
    @MainActor
    func testDemoRidersKeepPriorityAndVoiceAroundBots() throws {
        let frame = """
        {"type":"state","count":2,"green":false,"pace":0,"leader":"","best":0,"last":0,"riders":[
          {"id":"bot-1","name":"Bot · Inês Reis","bot":true,"distance":2,"speed":7,"watts":140,"rpm":80,
           "bike":"terraRace","color":12345,"green":false,"demo":true,"voiceID":"abc_DEF-0123456789ABCD"},
          {"id":"bot-2","name":"Bot · Sam Park","bot":true,"distance":7999,"speed":8,"watts":165,"rpm":86,
           "bike":"brff","color":54321,"green":false,"demo":true},
          {"id":"bot-3","name":"Bot · Lena Klein","bot":true,"distance":8,"speed":9,"watts":210,"rpm":92,
           "bike":"retro","color":112233,"green":false,"demo":true},
          {"id":"person","name":"Bot · My nickname","distance":38,"speed":9,"watts":200,"rpm":88,
           "bike":"retro","color":223344,"green":false,"demo":true,"voiceID":"abc_DEF-0123456789ABCE"}
        ]}
        """
        guard case .state(var state) = try OnlineEvent.decode(Data(frame.utf8)) else { return XCTFail() }
        let ride = Ride(rider: Rider(), source: .demo, mode: .free, world: .azure)
        let riders = try XCTUnwrap(state.riders)
        let nearby = OnlineHUD.nearby(riders, ride: ride)
        XCTAssertEqual(nearby.map(\.id), ["person", "bot-2", "bot-1"])
        XCTAssertEqual(nearby.map(\.hudName), ["Bot · My nickname", "Sam Park", "Inês Reis"])
        XCTAssertEqual(VoicePeer.nearby(riders, ride: ride).values.map(\.riderID), ["person"])

        var blocks = RiderBlocks()
        blocks.connect(to: OnlineServer("https://example.org"))
        blocks.block(BlockTarget(id: "bot-1", name: "Bot · Inês Reis", session: UUID()))
        blocks.filter(&state)
        XCTAssertEqual(state.riders?.map(\.id), ["bot-2", "bot-3", "person"])
        XCTAssertEqual(state.count, 2)
    }

    func testBotsPassBesideRidersWithoutProvidingDraft() throws {
        let riders = ["person", "bot-1", "bot-2"].map {
            OnlineRider(id: $0, name: $0 == "person" ? "Rider" : "Bot · Sam Park", distance: 3, speed: 9,
                        watts: 185, rpm: 84, bike: "brff", color: 12345, green: false, demo: true, bot: $0 != "person")
        }
        var pack = RiderPack()
        let poses = pack.update(riders, distance: 0, world: .azure, now: 1)
        XCTAssertEqual(Set(poses.map(\.lane)).count, 3)
        XCTAssertGreaterThan(try XCTUnwrap(poses.first).draftReduction(demo: true), 0)
        for bot in poses.dropFirst() {
            XCTAssertEqual(bot.name, "Bot · Sam Park")
            XCTAssertEqual(bot.draftReduction(demo: true), 0)
            XCTAssertEqual(bot.draftReduction(demo: false), 0)
        }
    }

    @MainActor
    func testLoopbackPublicBotsMoveWhilePausedAndStayOffTheMap() async throws {
        guard let address = ProcessInfo.processInfo.environment["OPENZWIFT_TEST_SERVER"],
              OnlineServer(address)?.url.host == "127.0.0.1" else {
            throw XCTSkip("Set OPENZWIFT_TEST_SERVER to an isolated loopback URL.")
        }
        let a = Multiplayer(), b = Multiplayer()
        defer { a.reset(); b.reset() }
        let ride = Ride(rider: Rider(), source: .demo, mode: .free, world: .glenmore)
        for client in [a, b] {
            client.address = address
            await client.join(.guest)
            XCTAssertTrue(client.enabled, client.error ?? "Could not join")
            client.start(ride: ride)
        }
        func pump(file: StaticString = #filePath, line: UInt = #line, until ready: () -> Bool) async throws {
            for _ in 0..<50 {
                a.tick(ride: ride, paused: true)
                b.tick(ride: ride, paused: false)
                if ready() { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTFail("Timed out waiting for a public ride snapshot", file: file, line: line)
            throw URLError(.timedOut)
        }
        try await pump {
            a.courseLocations.first?.id == b.identity?.id && b.courseLocations.first?.id == a.identity?.id &&
                a.state?.count == 2 && b.state?.count == 2 &&
                a.riders.contains(where: \.isBot) && b.riders.contains(where: \.isBot)
        }
        XCTAssertEqual(a.courseLocations.count, 1)
        XCTAssertEqual(b.courseLocations.count, 1)
        XCTAssertEqual(a.riders.first?.id, b.identity?.id)
        let bots = a.riders.filter(\.isBot)
        XCTAssertGreaterThan(bots.count, 1)
        XCTAssertEqual(Set(bots.map(\.id)), Set(b.riders.filter(\.isBot).map(\.id)))
        XCTAssertTrue(bots.allSatisfy { $0.demo && $0.name.hasPrefix("Bot · ") && $0.voiceID == nil })

        let hidden = try XCTUnwrap(bots.first)
        a.requestBlock(hidden.id)
        XCTAssertTrue(a.block(try XCTUnwrap(a.blockCandidate)))
        let riding = try XCTUnwrap(bots.dropFirst().first)
        try await pump {
            a.riders.contains { $0.id == riding.id && $0.distance != riding.distance }
        }
        XCTAssertFalse(a.riders.contains { $0.id == hidden.id })
        XCTAssertTrue(b.riders.contains { $0.id == hidden.id })
    }
}
