import Foundation
import simd
import XCTest
@testable import OpenZwift

final class RiderBlockTests: XCTestCase {
    private let target = BlockTarget(id: "blocked", name: "Rider", session: UUID())

    func testPersistentAcrossRestartsScopedByProfileAndServer() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let profile = UUID()
        let server = try XCTUnwrap(OnlineServer("https://example.org"))
        var original = RiderBlocks(profile: profile, defaults: defaults)
        original.connect(to: server)
        original.block(target)
        original.block(target)
        XCTAssertEqual(original.names, ["blocked": "Rider"])

        var other = RiderBlocks(profile: UUID(), defaults: defaults)
        other.connect(to: server)
        XCTAssertTrue(other.names.isEmpty)

        var next = RiderBlocks(profile: profile, defaults: defaults)
        next.connect(to: OnlineServer("https://example.org:8443"))
        XCTAssertTrue(next.names.isEmpty)
        next.connect(to: OnlineServer("https://EXAMPLE.org:443/"))
        XCTAssertFalse(next.allows(target.id))
        next.connect(to: nil)
        XCTAssertTrue(next.names.isEmpty)
        next.connect(to: server)
        XCTAssertFalse(next.allows(target.id))
        next.unblock(target.id)
        original.connect(to: server)
        XCTAssertTrue(original.allows(target.id))
        XCTAssertTrue(original.names.isEmpty)
    }

    func testLiveStateUsesStableIDsDespiteRenamesAndRotatingMedia() throws {
        var blocks = RiderBlocks()
        blocks.connect(to: OnlineServer("https://example.org"))
        blocks.block(target)
        let ride = Ride(rider: Rider(), source: .demo, mode: .free)
        for media in ["abc_DEF-0123456789ABCD", "xyz_DEF-0123456789ABCD"] {
            let frame = """
            {"type":"state","count":3,"green":false,"pace":0,"leader":"New name",
             "leaderID":"blocked","best":15,"last":18,"voiceAvailable":true,
             "riders":[
               {"id":"blocked","name":"New name","distance":1,"speed":5,"watts":80,"rpm":80,
                "bike":"terraRace","color":0,"green":true,"demo":false,"voiceID":"\(media)"},
               {"id":"other","name":"Rider","distance":2,"speed":5,"watts":80,"rpm":80,
                "bike":"terraRace","color":0,"green":false,"demo":false,"voiceID":"abc_DEF-0123456789ABCE"}],
             "locations":[
               {"id":"blocked","name":"New name","latitude":1,"longitude":2,"trackID":"1"},
               {"id":"other","name":"Rider","latitude":1,"longitude":2,"trackID":"1"}]}
            """
            guard case .state(var state) = try OnlineEvent.decode(Data(frame.utf8)) else { return XCTFail() }
            blocks.filter(&state)
            XCTAssertEqual(state.riders?.map(\.id), ["other"])
            XCTAssertEqual(state.locations?.map(\.id), ["other"])
            XCTAssertEqual(state.leader, "")
            XCTAssertEqual(state.best, 0)
            XCTAssertEqual(state.last, 18)
            XCTAssertTrue(state.voiceAvailable == true)
            let riders = try XCTUnwrap(state.riders)
            let peers = VoicePeer.nearby(riders, ride: ride)
            XCTAssertNil(peers[media])
            XCTAssertEqual(peers.values.map(\.riderID), ["other"])
            var pack = RiderPack()
            XCTAssertEqual(pack.update(riders, distance: 0, world: ride.world, now: 1).map(\.id), ["other"])
        }
    }

    func testClickTargetsSurviveCrowdedLabelsAndExcludeHiddenRiders() {
        let peers = ["one", "two"].enumerated().map { index, id in
            OnlineRider(id: id, name: "Rider", distance: Double(index + 1), speed: 8, watts: 80,
                        rpm: 80, bike: "terraRace", color: 0, green: false, demo: false)
        }
        var pack = RiderPack()
        let poses = pack.update(peers, distance: 0, world: .azure, now: 1)
        let riders = poses.map { RenderedRider($0, world: .azure, meters: 0, time: 0) }
        func overlay(w: Float) -> RiderOverlay {
            // Superimpose all joints at the same pixel to force label collision.
            RiderOverlay(riders: riders,
                         projection: simd_float4x4(diagonal: SIMD4<Float>(0, 0, 0, w)),
                         size: CGSize(width: 1280, height: 720), workout: false,
                         showNames: true, videoIDs: ["two"])
        }
        let visible = overlay(w: 1)
        XCTAssertEqual(visible.tags.map(\.id), ["two"])
        XCTAssertEqual(Set(visible.targets.map(\.id)), ["one", "two"])
        for target in visible.targets {
            XCTAssertTrue(target.frame.contains(CGPoint(x: 640, y: 360)))
            XCTAssertGreaterThanOrEqual(target.frame.width, 24)
            XCTAssertGreaterThanOrEqual(target.frame.height, 24)
        }
        let behind = overlay(w: -1)
        XCTAssertTrue(behind.tags.isEmpty && behind.targets.isEmpty)
    }

    func testCheerAttributionAndLegacyServers() throws {
        var blocks = RiderBlocks()
        blocks.connect(to: OnlineServer("https://example.org"))
        XCTAssertTrue(blocks.allows(nil))
        blocks.block(target)
        XCTAssertFalse(blocks.allows(nil))
        for id in ["blocked", "other"] {
            let data = Data(#"{"type":"cheer","id":"\#(id)","name":"Rider"}"#.utf8)
            guard case .cheer(let name, let sender) = try OnlineEvent.decode(data) else { return XCTFail() }
            XCTAssertEqual(name, "Rider")
            XCTAssertEqual(blocks.allows(sender), id == "other")
        }
        blocks.unblock(target.id)
        XCTAssertTrue(blocks.allows(nil))
    }

    @MainActor
    func testLoopbackBlockWithoutVoicePersistsAcrossLogins() async throws {
        guard let address = ProcessInfo.processInfo.environment["OPENZWIFT_TEST_SERVER"],
              OnlineServer(address)?.url.host == "127.0.0.1" else {
            throw XCTSkip("Set OPENZWIFT_TEST_SERVER to an isolated loopback game server.")
        }
        let profile = UUID(), suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let listener = Multiplayer(), peer = Multiplayer(), other = Multiplayer()
        defer { listener.reset(); peer.reset(); other.reset() }
        let code = String(UUID().uuidString.prefix(8))
        let ride = Ride(rider: Rider(), source: .demo, mode: .free)
        let clients = [listener, peer, other]
        func join(_ client: Multiplayer) async {
            client.address = address
            await client.join(.guest)
            client.room = code
            client.start(ride: ride)
        }
        func pump(until done: () -> Bool) async throws {
            for _ in 0..<90 {
                for client in clients { client.tick(ride: ride, paused: false) }
                if done() { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTFail("Timed out waiting for a ride snapshot")
        }
        listener.selectProfile(profile, defaults: defaults)
        for client in clients { await join(client) }
        try await pump { clients.allSatisfy { $0.riders.count == 2 } }
        let ownID = try XCTUnwrap(listener.identity?.id)
        let peerID = try XCTUnwrap(peer.identity?.id)
        let otherID = try XCTUnwrap(other.identity?.id)
        XCTAssertFalse(listener.voice.preferences.enabled)
        listener.requestBlock(ownID)
        XCTAssertNil(listener.blockCandidate)
        listener.requestBlock(peerID)
        let candidate = try XCTUnwrap(listener.blockCandidate)
        XCTAssertTrue(listener.block(candidate))
        XCTAssertEqual(listener.riders.map(\.id), [otherID])
        XCTAssertEqual(listener.state?.riders?.map(\.id), [otherID])
        listener.reset()
        await join(listener)
        try await pump { listener.state?.count == 3 && !listener.riders.isEmpty }
        XCTAssertEqual(listener.riders.map(\.id), [otherID])
        XCTAssertEqual(listener.blocks.names[peerID], candidate.name)
        listener.unblock(peerID)
        try await pump { listener.riders.count == 2 }
        XCTAssertFalse(listener.block(candidate), "Stale confirmation after a session change")
        XCTAssertTrue(listener.blocks.names.isEmpty)
    }
}
