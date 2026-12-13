import Foundation
import XCTest
@testable import OpenZwift

final class RealMultiplayerTests: XCTestCase {
    private func fixtureTrack() async throws -> RealTrack {
        let data = Data("""
        <gpx><trk><trkseg>
          <trkpt lat="53.55" lon="10.0"><ele>10</ele></trkpt>
          <trkpt lat="53.55" lon="10.001"><ele>10</ele></trkpt>
        </trkseg></trk></gpx>
        """.utf8)
        return try await RealTrack.parse(data, name: "Synthetic fixture", online: false)
    }

    func testGPXProtocolDefaultsAndLinearGaps() async throws {
        let track = try await fixtureTrack()
        let world = RideWorld.real(track)
        let ride = Ride(rider: Rider(), source: .demo, mode: .free, world: world)
        let server = try XCTUnwrap(OnlineServer("https://example.org"))
        let request = server.rideRequest(ride, token: "test", room: "friends", banded: false)
        let url = try XCTUnwrap(request.url)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(items?.first { $0.name == "world" }?.value, "gpx-" + track.id)
        XCTAssertFalse(url.absoluteString.contains("Synthetic"))
        for paused in [true, false] {
            let frame = try JSONEncoder().encode(OnlineTick(ride: ride, paused: paused))
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? [String: Any])
            XCTAssertNil(json["latitude"])
            XCTAssertNil(json["longitude"])
        }

        let rider = OnlineRider(id: "a", name: "A", distance: 1, speed: 0, watts: 0, rpm: 0,
                                bike: "terraRace", color: 0, green: false, demo: true)
        XCTAssertEqual(rider.gap(from: track.length, world: world), 1 - track.length)
        XCTAssertEqual(rider.gap(from: 7999, world: .azure), 2)
        XCTAssertTrue(RealLocation(id: "a", name: "A", latitude: 0, longitude: 0, trackID: track.id).valid)
        XCTAssertFalse(RealLocation(id: "a", name: "A", latitude: 91, longitude: 0, trackID: track.id).valid)
        XCTAssertFalse(RealLocation(id: "a", name: "A", latitude: 0, longitude: 0, trackID: "azure").valid)
    }

    @MainActor
    func testPermissionDoesNotCarryOver() async throws {
        let client = Multiplayer()
        XCTAssertFalse(client.shareLocation)
        client.room = "TEST"
        client.shareLocation = true
        client.room = "OTHER"
        XCTAssertFalse(client.shareLocation)
        client.shareLocation = true
        client.participate = false
        XCTAssertFalse(client.shareLocation)
        client.shareLocation = true
        client.finish()
        XCTAssertFalse(client.shareLocation)
        client.shareLocation = true
        client.reset()
        XCTAssertFalse(client.shareLocation)
        XCTAssertTrue(client.locations.isEmpty)
    }

    private func localEndpoint() throws -> String {
        guard let address = ProcessInfo.processInfo.environment["OPENZWIFT_TEST_SERVER"],
              OnlineServer(address)?.url.host == "127.0.0.1" else {
            throw XCTSkip("Set OPENZWIFT_TEST_SERVER to an isolated loopback URL.")
        }
        return address
    }

    @MainActor
    func testLoopbackPublicOrBuiltInRouteSuppressesMap() async throws {
        let address = try localEndpoint()
        let track = try await fixtureTrack()
        for (code, world) in [("", RideWorld.real(track)), ("FRIENDS", .azure)] {
            let client = Multiplayer()
            defer { client.reset() }
            client.address = address
            await client.join(.guest)
            guard client.enabled else { return XCTFail("Guest connection failed") }
            client.room = code
            client.shareLocation = true
            let ride = Ride(rider: Rider(), source: .demo, mode: .free, world: world)
            client.start(ride: ride)
            XCTAssertFalse(client.shareLocation)
            for _ in 0..<20 {
                client.tick(ride: ride, paused: false)
                if client.state != nil { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertNotNil(client.state)
            XCTAssertFalse(client.state?.mapAvailable == true)
            XCTAssertTrue(client.locations.isEmpty)
        }
    }

    @MainActor
    func testLoopbackFreeRoamSharesTheSteeredFixOnlyWithConsent() async throws {
        let address = try localEndpoint()
        let start = RoamStart(name: "Free roam", latitude: 53.55, longitude: 10, bearing: 0)
        let track = try RealTrack(roam: start)
        let street = RealMapFeature(layer: "transportation", kind: 2, tags: ["class": "minor"],
                                    paths: [[SIMD2(0,-90), SIMD2(0,90)]])
        var ride = Ride(rider: Rider(), source: .demo, mode: .free, world: .real(track))
        ride.installScenery(RealSceneryMesh.build(track: track, distance: 0, features: [street],
                                                  tiles: [:], mapped: true, partial: false, revision: 1,
                                                  roam: ride.roam?.pose))
        ride.advance(seconds: 4, sample: SensorSample())
        ride.steer(1, brake: 0)
        ride.advance(seconds: 1.5, sample: SensorSample())
        let point = try XCTUnwrap(ride.location)
        XCTAssertGreaterThan(point.longitude, start.longitude)
        let other = Ride(rider: Rider(), source: .demo, mode: .free, world: .real(try await fixtureTrack()))
        let a = Multiplayer(), b = Multiplayer()
        defer { a.reset(); b.reset() }
        let code = String(UUID().uuidString.prefix(8))
        for client in [a, b] {
            client.address = address
            await client.join(.guest)
            guard client.enabled else { return XCTFail("Guest connection failed") }
            client.room = code
            client.banded = true
            client.shareLocation = client === b
            client.start(ride: client === a ? ride : other)
        }
        func waitForState(_ ready: () -> Bool) async throws {
            for _ in 0..<50 {
                a.tick(ride: ride, paused: false)
                b.tick(ride: other, paused: false)
                if ready() { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTFail("Timed out waiting for free-roam positions")
        }
        try await waitForState { a.state != nil && b.state != nil }
        XCTAssertTrue(b.locations.isEmpty)
        a.shareLocation = true
        try await waitForState { b.locations.first?.trackID == track.id }
        let seen = try XCTUnwrap(b.locations.first)
        XCTAssertEqual(seen.latitude, point.latitude, accuracy: 1e-8)
        XCTAssertEqual(seen.longitude, point.longitude, accuracy: 1e-8)
        XCTAssertTrue(a.riders.isEmpty)
        XCTAssertEqual(a.pace, 0)
        a.shareLocation = false
        try await waitForState { b.locations.isEmpty }
    }

    @MainActor
    func testLoopbackFriendsAcrossRoutes() async throws {
        let address = try localEndpoint()
        let track = try await fixtureTrack()
        let reverse = try track.reversed()
        let a = Multiplayer(), b = Multiplayer(), c = Multiplayer()
        let room = String(UUID().uuidString.prefix(8))
        let clients = [a, b, c]
        defer { clients.forEach { $0.reset() } }
        let rides = [track, track, reverse].map { course -> Ride in
            var ride = Ride(rider: Rider(), source: .demo, mode: .free, world: .real(course))
            ride.speed = 7
            ride.distance = 6
            ride.watts = 150
            ride.rpm = 85
            return ride
        }
        for (index, client) in clients.enumerated() {
            client.address = address
            await client.join(.guest)
            guard client.enabled else { return XCTFail("Guest connection failed") }
            client.room = room
            client.banded = true
            client.shareLocation = client !== b
            client.start(ride: rides[index])
        }
        func waitForState(pauseC: Bool = false, until ready: () -> Bool) async throws {
            for _ in 0..<50 {
                for (index, client) in clients.enumerated() {
                    client.tick(ride: rides[index], paused: pauseC && client === c)
                }
                if ready() { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTFail("Timed out waiting for shared map state")
        }
        try await waitForState {
            a.locations.count == 1 && c.locations.count == 1 && b.state != nil && a.riders.count == 1
        }
        XCTAssertEqual(a.locations.first?.trackID, reverse.id)
        XCTAssertEqual(a.locations.first?.id, c.identity?.id)
        XCTAssertEqual(a.riders.first?.id, b.identity?.id)
        XCTAssertEqual(a.state?.count, 2)
        XCTAssertTrue(b.locations.isEmpty)
        XCTAssertTrue(c.riders.isEmpty)
        XCTAssertEqual(c.pace, 0)
        XCTAssertGreaterThan(a.pace, 0)
        XCTAssertNil(a.state?.locations)
        let point = reverse.coordinate(at: 6)
        XCTAssertTrue(a.locations.first?.latitude == point.latitude && a.locations.first?.longitude == point.longitude)

        b.shareLocation = true
        try await waitForState { clients.allSatisfy { $0.locations.count == 2 } }
        try await waitForState(pauseC: true) { c.locations.isEmpty && a.locations.count == 1 && b.locations.count == 1 }
        b.shareLocation = false
        XCTAssertTrue(b.locations.isEmpty)
        try await waitForState(pauseC: true) { a.locations.isEmpty }
        try await waitForState { a.locations.first?.id == c.identity?.id && c.locations.count == 1 }
        for client in clients {
            client.finish()
            XCTAssertFalse(client.shareLocation)
            XCTAssertTrue(client.locations.isEmpty)
        }
        try await Task.sleep(for: .milliseconds(300))
    }
}
