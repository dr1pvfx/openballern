import Foundation
import LiveKit
import XCTest
@testable import OpenZwift

private final class FrameProbe: NSObject, VideoRenderer, @unchecked Sendable {
    let isAdaptiveStreamEnabled = false
    let adaptiveStreamSize = CGSize(width: 128, height: 72)
    @MainActor var received = false
    func render(frame: VideoFrame) {
        if frame.dimensions.width == 640 && frame.dimensions.height == 360 {
            Task { @MainActor in received = true }
        }
    }
}

final class VoiceChatTests: XCTestCase {
    let identity = "abc_DEF-0123456789ABCD"

    func testHoldMatchingAndSafetyCutoff() {
        var hold = TalkHold()
        hold.set(.keyboard(40), down: true, now: 1)
        hold.set(.keyboard(42), down: false, now: 2)
        XCTAssertTrue(hold.held)
        hold.set(.click, down: true, now: 3)
        hold.set(.keyboard(40), down: false, now: 4)
        XCTAssertTrue(hold.held)
        hold.set(.click, down: false, now: 5)
        XCTAssertFalse(hold.held)
        hold.set(.click, down: true, now: 10)
        hold.set(.click, down: true, now: 69)
        XCTAssertFalse(hold.expire(at: 69.9))
        XCTAssertTrue(hold.expire(at: 70))
        XCTAssertFalse(hold.held)
    }

    func testDistanceAndConsent() {
        let ride = Ride(rider: Rider(), source: .demo, mode: .free)
        func gain(_ distance: Double, id: String?) -> Double? {
            let peer = OnlineRider(id: "abc", name: "Rider", distance: distance, speed: 0,
                                   watts: 0, rpm: 0, bike: "terraRace", color: 0, green: false, demo: false, voiceID: id)
            return VoicePeer.nearby([peer], ride: ride).values.first?.gain
        }
        XCTAssertEqual(gain(ride.world.length - 4, id: identity), 1)
        XCTAssertEqual(gain(30, id: identity), 0.5)
        XCTAssertNil(gain(50, id: identity))
        XCTAssertNil(gain(53, id: identity))
        XCTAssertNil(gain(1, id: nil))
        XCTAssertNil(gain(1, id: "abc"))
    }

    func testPrivateTicketValidation() throws {
        func ticket(_ url: String) throws -> VoiceTicket? {
            let data = try JSONEncoder().encode(["type": "voice", "url": url, "identity": identity, "token": "test"])
            guard case .voice(let value) = try OnlineEvent.decode(data) else { XCTFail(); return nil }
            return value
        }
        XCTAssertEqual(try ticket("wss://media.example.org")?.identity, identity)
        XCTAssertNotNil(try ticket("ws://127.0.0.1:7880"))
        XCTAssertNil(try ticket("ws://public.example.org"))
        XCTAssertNil(try ticket("wss://example.org?token=test"))
        XCTAssertNil(try ticket("wss://user@example.org"))
    }

    @MainActor
    func testVideoReplacesNameAboveRider() throws {
        guard ProcessInfo.processInfo.environment["OPENZWIFT_WINDOW_TEST"] == "1" else {
            throw XCTSkip("Set OPENZWIFT_WINDOW_TEST=1 on a Mac with a display.")
        }
        let size = CGSize(width: 1280, height: 720)
        let view = RideSceneView(frame: CGRect(origin: .zero, size: size))
        view.world = .azure
        let peer = OnlineRider(id: "peer", name: "Rider", distance: 221, speed: 8, watts: 204,
                               rpm: 89, bike: "terraRace", color: 0x1d7eff, green: false, demo: true)
        var pack = RiderPack()
        view.pack = pack.update([peer], distance: 216, world: .azure, now: 1)
        view.update(distance: 216, speed: 8, cadence: 88, grade: RideWorld.azure.grade(at: 216))
        let overlay = view.riderOverlay(in: size, workout: false, videoIDs: [peer.id])
        let tags = overlay.tags
        let target = try XCTUnwrap(overlay.targets.first)
        XCTAssertEqual(target.id, peer.id)
        // At a five-metre gap the moving peer has merged into the draft lane.
        XCTAssertEqual(try XCTUnwrap(view.pack.first).lane, Float(Drafting.lane), accuracy: 0.001)
        XCTAssertTrue(target.frame.contains(CGPoint(x: size.width / 2, y: 330)))
        XCTAssertEqual(tags.map(\.id), [peer.id])
        let point = try XCTUnwrap(tags.first?.point)
        // The helmet is at y=312 in this chase scene. The bottom of a 72 pt
        // tile must clear it, even with PackPose's four leading scenery joints.
        XCTAssertLessThan(point.y + 36, 312)
        XCTAssertEqual(point.x, size.width / 2, accuracy: 5)
        view.pack = []
        let empty = view.riderOverlay(in: size, workout: false, videoIDs: [peer.id])
        XCTAssertTrue(empty.tags.isEmpty && empty.targets.isEmpty)
    }

    @MainActor
    func testProfileIsolationAndLateTickets() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = UUID()
        let voice = VoiceChat()
        let ride = Ride(rider: Rider(), source: .demo, mode: .free)
        func sample(_ now: Double, paused: Bool = false) -> OnlineTick {
            var tick = OnlineTick(ride: ride, paused: paused)
            voice.prepare(&tick, ride: ride, riders: [], now: now)
            return tick
        }
        voice.selectProfile(first, defaults: defaults)
        XCTAssertEqual(voice.preferences, VoicePreferences())
        XCTAssertNil(sample(0).voice)
        voice.preferences.enabled = true
        XCTAssertEqual(sample(1).voiceToken, true)
        XCTAssertEqual(sample(2).voice, true)
        XCTAssertNil(sample(3).voiceToken)
        XCTAssertEqual(sample(6).voiceToken, true)
        XCTAssertNil(sample(7, paused: true).voice)
        voice.accept(VoiceTicket(url: "ws://localhost", token: "test", identity: identity))
        XCTAssertEqual(voice.phase, .idle)
        voice.preferences.showVideo = true
        voice.selectProfile(UUID(), defaults: defaults)
        XCTAssertEqual(voice.preferences, VoicePreferences())
        voice.selectProfile(first, defaults: defaults)
        XCTAssertTrue(voice.preferences.enabled && voice.preferences.showVideo)
        XCTAssertFalse(voice.preferences.shareCamera)
        XCTAssertEqual(sample(8).voice, true)
        voice.preferences.enabled = false
        voice.input(.click, down: true)
        XCTAssertFalse(voice.pressed)
        XCTAssertEqual(voice.phase, .idle)
        let reopened = VoiceChat()
        reopened.selectProfile(first, defaults: defaults)
        XCTAssertFalse(reopened.preferences.enabled)
    }

    @MainActor
    func testLoopbackPushToTalk() async throws {
        guard let address = ProcessInfo.processInfo.environment["OPENZWIFT_TEST_SERVER"],
              OnlineServer(address)?.url.host == "127.0.0.1" else {
            throw XCTSkip("Set OPENZWIFT_TEST_SERVER to an isolated loopback game server with LiveKit.")
        }
        let engine = AudioManager.shared
        let previous = engine.isManualRenderingMode
        try engine.setManualRenderingMode(true)
        defer { try? engine.setManualRenderingMode(previous) }
        guard engine.isManualRenderingMode else { return XCTFail("No-device audio mode unavailable") }
        let a = Multiplayer(), b = Multiplayer()
        defer { a.reset(); b.reset() }
        let code = String(UUID().uuidString.prefix(8))
        let ride = Ride(rider: Rider(), source: .demo, mode: .free)
        for client in [a, b] {
            client.address = address
            await client.join(.guest)
            client.room = code
            client.voice.preferences.enabled = true
            client.start(ride: ride)
        }
        func pump(_ status: String, until done: () -> Bool) async throws {
            for _ in 0..<120 {
                for client in [a, b] { client.tick(ride: ride, paused: false) }
                if let state = a.state, state.voiceAvailable != true { throw XCTSkip("Voice unconfigured") }
                if done() { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTFail("Timed out waiting for \(status)")
        }
        try await pump("both listeners") { a.voice.phase == .ready && b.voice.phase == .ready }
        XCTAssertTrue(b.voice.speakers.isEmpty)
        for input in [TalkHold.Source.keyboard(40), .click] {
            a.voice.input(input, down: true)
            try await pump("audio subscription") { a.voice.broadcasting && !b.voice.speakers.isEmpty }
            a.voice.input(input, down: false)
            try await pump("mute") { !a.voice.broadcasting && b.voice.speakers.isEmpty }
        }
        let listener = try XCTUnwrap(b.identity?.id)
        a.voice.input(.click, down: true)
        try await pump("active speaker") { !b.voice.speakers.isEmpty }
        a.requestBlock(listener)
        XCTAssertFalse(a.voice.pressed)
        let target = try XCTUnwrap(a.blockCandidate)
        a.blockCandidate = nil // SwiftUI can dismiss the alert before running its action.
        XCTAssertTrue(a.block(target))
        try await pump("blocked listener") { b.voice.speakers.isEmpty }
        a.voice.input(.click, down: false)
        a.voice.input(.keyboard(40), down: true)
        try await pump("new press") { a.voice.broadcasting }
        for _ in 0..<10 {
            for client in [a, b] { client.tick(ride: ride, paused: false) }
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertTrue(b.voice.speakers.isEmpty)
        }
        a.unblock(listener)
        XCTAssertFalse(a.voice.pressed)
        try await pump("fresh connection") { a.voice.phase == .ready }
        XCTAssertFalse(a.voice.broadcasting)
        XCTAssertTrue(b.voice.speakers.isEmpty)
        a.voice.input(.keyboard(40), down: true)
        try await pump("restored listener") { !b.voice.speakers.isEmpty }
        a.tick(ride: ride, paused: true)
        XCTAssertEqual(a.voice.phase, .idle)
        XCTAssertFalse(a.voice.pressed)
        XCTAssertFalse(a.voice.broadcasting)
    }

    /// Optional loopback check against a synthetic rider at distance zero that
    /// publishes a microphone and a 640x360 camera. Never opens capture devices.
    @MainActor
    func testLoopbackMedia() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["OPENZWIFT_TEST_SERVER"], OnlineServer(address)?.url.host == "127.0.0.1",
              let code = env["OPENZWIFT_TEST_VOICE_ROOM"] else {
            throw XCTSkip("Set a loopback test server and OPENZWIFT_TEST_VOICE_ROOM with a synthetic publisher.")
        }
        var ride = Ride(rider: Rider(), source: .demo, mode: .free)
        let client = Multiplayer()
        defer { client.reset() }
        client.address = address
        await client.join(.guest)
        client.room = code
        client.voice.preferences.enabled = true
        client.start(ride: ride)
        func pump(line: UInt = #line, until done: () -> Bool) async throws {
            for _ in 0..<120 {
                client.tick(ride: ride, paused: false)
                if done() { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTFail("Timed out with media \(client.voice.phase), \(client.voice.nearby.count) nearby, \(client.voice.speakers.count) speaking", line: line)
        }
        try await pump { !client.voice.speakers.isEmpty }
        XCTAssertTrue(client.voice.videos.isEmpty)
        client.voice.preferences.showVideo = true
        try await pump { !client.voice.videos.isEmpty }
        let id = try XCTUnwrap(client.riders.first?.id)
        let video = try XCTUnwrap(client.voice.videos[id])
        let probe = FrameProbe()
        video.add(videoRenderer: probe)
        defer { video.remove(videoRenderer: probe) }
        try await pump { probe.received }
        client.requestBlock(id)
        let target = try XCTUnwrap(client.blockCandidate)
        XCTAssertTrue(client.block(target))
        XCTAssertFalse(client.voice.speakers.contains(id))
        XCTAssertNil(client.voice.videos[id])
        XCTAssertTrue(client.voice.nearby.isEmpty)
        XCTAssertTrue(client.riders.isEmpty)
        XCTAssertTrue(client.state?.riders?.isEmpty == true)
        XCTAssertTrue(client.voice.preferences.enabled)
        XCTAssertEqual(client.voice.phase, .ready)
        // Let multiple fresh snapshots and any late media callbacks arrive.
        for _ in 0..<10 {
            client.tick(ride: ride, paused: false)
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertTrue(client.riders.isEmpty && client.voice.speakers.isEmpty && client.voice.videos.isEmpty)
        }
        client.unblock(id)
        try await pump { client.voice.videos[id] != nil && client.voice.speakers.contains(id) }
        ride.distance = 100
        try await pump { client.voice.speakers.isEmpty && client.voice.videos.isEmpty }
        XCTAssertEqual(client.voice.phase, .ready)
        ride.distance = ride.world.length - 2
        try await pump { client.voice.videos[id] != nil }
        client.voice.preferences.enabled = false
        XCTAssertTrue(client.voice.videos.isEmpty && client.voice.speakers.isEmpty)
        XCTAssertEqual(client.voice.phase, .idle)
        XCTAssertTrue(client.riding)
    }
}
