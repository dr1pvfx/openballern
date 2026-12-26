import Observation
import SwiftUI
import XCTest
@testable import OpenZwift

final class OnlineBotTests: XCTestCase {
    private func bot(at distance: Double) -> OnlineRider {
        OnlineRider(id: "bot-1", name: "Bot · Sam Park", distance: distance, speed: 10,
                    watts: 185, rpm: 84, bike: "brff", color: 12345, green: false, demo: true, bot: true)
    }

    func testBotHoldsGapAcrossLapWithAMissedBroadcast() throws {
        let world = try XCTUnwrap(RideWorld(rawValue: "gpmonza5"))
        for fps in [30, 60] {
            var pack = RiderPack()
            let start = world.length - 7
            for frame in 0...fps {
                let now = Double(frame) / Double(fps)
                // Skip every other 250 ms broadcast. The camera crosses the
                // finish line as the bot continues onto the next lap.
                let sample = floor(now * 2) / 2
                let rider = bot(at: start + 5 + sample * 10)
                let poses = pack.update([rider], distance: start + now * 10, world: world, now: now)
                let pose = try XCTUnwrap(poses.first)
                XCTAssertEqual(pose.gap, 5, accuracy: 0.02)
                XCTAssertEqual(pose.draftReduction(demo: true), 0)
            }
        }
    }

    func testBotEasesPacketJitterAndStopsPredictingStaleData() throws {
        var pack = RiderPack()
        var last: Float = 0
        for frame in 0...60 {
            let now = Double(frame) / 60
            // Alternately late and on-time packets, then a link interruption.
            let sample = frame < 20 ? 0.0 : frame < 30 ? 0.25 : frame < 50 ? 0.5 : 0.75
            let poses = pack.update([bot(at: 10 + sample * 10)], distance: 0, world: .azure, now: now)
            let gap = try XCTUnwrap(poses.first?.gap)
            if frame > 0 {
                XCTAssertEqual((gap - last) * 60, 10, accuracy: 1.21)
            }
            last = gap
        }
        let stale = bot(at: 17.5)
        for frame in 61...90 {
            let gap = try XCTUnwrap(pack.update([stale], distance: 0, world: .azure, now: Double(frame) / 60).first?.gap)
            XCTAssertGreaterThanOrEqual(gap, last)
            last = gap
        }
        XCTAssertEqual(last, 24, accuracy: 0.3)
        let stopped = try XCTUnwrap(pack.update([stale], distance: 0, world: .azure, now: 3.1).first)
        XCTAssertEqual(stopped.gap, last)
        let moved = try XCTUnwrap(pack.update([bot(at: 48)], distance: 0, world: .azure, now: 3.2).first)
        XCTAssertEqual(moved.gap, 48)
    }

    @MainActor
    func testRiderOverlayTracksEachSceneFrameWhileStopped() async throws {
        guard ProcessInfo.processInfo.environment["OPENZWIFT_WINDOW_TEST"] == "1" else {
            throw XCTSkip("Set OPENZWIFT_WINDOW_TEST=1 on a Mac with a display.")
        }
        _ = NSApplication.shared
        let size = CGSize(width: 1280, height: 720)
        let rect = CGRect(origin: .zero, size: size)
        let view = RideSceneView(frame: rect)
        view.world = try XCTUnwrap(RideWorld(rawValue: "gpmonza5"))
        let game = Game(previewOnly: true)
        game.scene = view
        // Keep one hosting view alive, just as in a ride. No Game timer or HUD
        // notifications are running, so only scene updates can move the label.
        let labels = NSHostingView(rootView: RiderTags(game: game, voice: game.online.voice)
            .frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = labels
        labels.frame = rect
        defer { window.contentView = nil }
        func opacity(at point: CGPoint) async throws -> CGFloat {
            // SwiftUI coalesces invalidations until the next display cycle.
            try await Task.sleep(for: .milliseconds(50))
            labels.layoutSubtreeIfNeeded()
            let pixels = try XCTUnwrap(labels.bitmapImageRepForCachingDisplay(in: rect))
            labels.cacheDisplay(in: rect, to: pixels)
            let scale = CGFloat(pixels.pixelsWide) / size.width
            return try XCTUnwrap(pixels.colorAt(x: Int(point.x * scale), y: Int(point.y * scale))).alphaComponent
        }
        var pack = RiderPack()
        let rider = bot(at: 105)
        let changes = expectation(description: "RiderTags observes arrival, motion and removal")
        changes.expectedFulfillmentCount = 8
        var previous: CGPoint?
        for frame in 0..<8 {
            let before = withObservationTracking {
                view.riderOverlay(in: size, workout: true, videoIDs: [])
            } onChange: {
                changes.fulfill()
            }
            XCTAssertEqual(before.tags.first?.point, previous)
            let riders = frame == 7 ? [] : [rider]
            let poses = pack.update(riders, distance: 100, world: view.world, now: Double(frame) / 60)
            view.update(distance: 100, speed: 0, cadence: 0, grade: 0, pack: poses)
            let overlay = view.riderOverlay(in: size, workout: true, videoIDs: [])
            if riders.isEmpty {
                XCTAssertTrue(overlay.tags.isEmpty && overlay.targets.isEmpty)
                let old = try XCTUnwrap(previous)
                let alpha = try await opacity(at: old)
                XCTAssertEqual(alpha, 0)
            } else {
                XCTAssertEqual(overlay.targets.map(\.id), [rider.id])
                let point = try XCTUnwrap(overlay.tags.first?.point)
                XCTAssertNotEqual(previous, point)
                if frame == 6 {
                    let alpha = try await opacity(at: point)
                    XCTAssertGreaterThan(alpha, 0.7)
                    XCTAssertNotNil(view.snapshot().tiffRepresentation)
                }
                previous = point
            }
        }
        await fulfillment(of: [changes], timeout: 0.1)
    }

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
