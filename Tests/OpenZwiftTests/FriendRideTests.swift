import Foundation
import XCTest
@testable import OpenZwift

/// Two registered clients with separate sessions and real WebSockets. The
/// server is opt-in and disposable. The rides, streets and fixes are synthetic.
@MainActor
final class FriendRideTests: XCTestCase {
    private let host = Multiplayer(), friend = Multiplayer()
    private let leader = "lead_" + UUID().uuidString.prefix(8).lowercased()
    private let follower = "pal_" + UUID().uuidString.prefix(8).lowercased()
    private let room = String(UUID().uuidString.prefix(8))

    private func registerFriends() async throws {
        guard let address = ProcessInfo.processInfo.environment["OPENZWIFT_TEST_SERVER"],
              OnlineServer(address)?.url.host == "127.0.0.1" else {
            throw XCTSkip("Set OPENZWIFT_TEST_SERVER to an isolated loopback URL.")
        }
        for (client, username) in [(host, leader), (friend, follower)] {
            client.address = address
            await client.join(.register, email: username + "@example.com", username: username, password: UUID().uuidString)
            let account = try XCTUnwrap(client.identity, client.error ?? "Registration failed")
            XCTAssertFalse(account.guest)
        }
        await host.requestFriend(follower)
        await friend.acceptFriend(leader)
        XCTAssertEqual(friend.social?.friends.first?.status, "friend")
    }

    /// Keep both streams alive while waiting for the server to observe an
    /// update. This also respects the client's 250 ms tick throttle.
    private func pump(_ ride: Ride, _ other: Ride? = nil, paused: Bool = false,
                      file: StaticString = #filePath, line: UInt = #line,
                      until ready: () async -> Bool) async throws {
        for _ in 0..<20 {
            host.tick(ride: ride, paused: paused)
            if let other { friend.tick(ride: other, paused: false) }
            if await ready() { return }
            try await Task.sleep(for: .milliseconds(270))
        }
        XCTFail(friend.socialError ?? "Timed out waiting for friend ride state", file: file, line: line)
        throw URLError(.timedOut)
    }

    private func presence(_ ride: Ride, live: Bool, paused: Bool = false) async throws -> OnlineFriend {
        try await pump(ride, paused: paused) {
            await self.friend.refreshSocial()
            guard self.friend.socialError == nil, let row = self.friend.social?.friends.first else { return false }
            return row.live == live && (!live || row.liveDistance == ride.routeDistance)
        }
        let row = try XCTUnwrap(friend.social?.friends.first)
        XCTAssertEqual(row.username, leader)
        XCTAssertNil(row.liveEvent)
        if live {
            XCTAssertTrue(row.liveDemo)
            XCTAssertEqual(row.liveWorld, ride.world.rawValue)
            XCTAssertEqual(row.liveRoam, ride.roam != nil)
            XCTAssertEqual(row.liveBand, ride.roam == nil && host.banded)
        } else {
            XCTAssertTrue(row.liveWorld?.isEmpty ?? true)
            XCTAssertEqual(row.liveDistance ?? 0, 0)
            XCTAssertFalse(row.liveRoam == true || row.liveBand == true)
            let denied = await friend.joinFriend(leader, tracks: [])
            XCTAssertNil(denied)
            XCTAssertFalse(friend.riding)
        }
        return row
    }

    func testLoopbackMovingFriendOnFixedCoursesJoinsTheSamePack() async throws {
        defer { host.reset(); friend.reset() }
        try await registerFriends()
        let track = try RealTrack(name: "Fixed course", coordinates: [
            GeoPoint(latitude: 0, longitude: 0, elevation: 5),
            GeoPoint(latitude: 0, longitude: 0.005, elevation: 5)
        ])
        for world in [RideWorld.azure, .real(track)] {
            var ride = Ride(rider: Rider(), source: .demo, mode: .free, world: world)
            ride.speed = 8
            ride.watts = 160
            ride.distance = 42
            host.room = room
            host.banded = true
            host.start(ride: ride)
            let visible = try await presence(ride, live: true)
            XCTAssertFalse(friend.riding)
            XCTAssertFalse(host.suggestMapImprovements)
            let observer = Ride(rider: Rider(), source: .demo, mode: .workout, world: world)
            friend.start(ride: observer)
            // A code groups the pack but signed-in positions stay on the public map.
            try await pump(ride, observer, paused: true) {
                if world.track == nil {
                    return self.friend.courseLocations.first?.id == self.host.identity?.id
                }
                return self.friend.locations.first?.id == self.host.identity?.id
            }
            XCTAssertTrue(friend.riders.allSatisfy { world.track == nil && $0.isBot })
            friend.finish()
            if world.track != nil {
                let missing = await friend.joinFriend(visible.username, tracks: [])
                XCTAssertNil(missing)
                XCTAssertTrue(friend.socialError?.contains("GPX") == true)
                let paused = try await presence(ride, live: true, paused: true)
                XCTAssertEqual(paused.liveRoutePosition, true)
                let fallback = await friend.joinFriend(visible.username, tracks: [], routeFallback: true)
                let jump = try XCTUnwrap(fallback)
                let start = try XCTUnwrap(jump.world.track?.roamStart)
                XCTAssertEqual(start.longitude, track.coordinate(at: ride.routeDistance).longitude, accuracy: 1e-7)
                XCTAssertEqual(start.bearing, 90, accuracy: 0.1)
                XCTAssertFalse(jump.band)
                XCTAssertEqual(jump.distance, 0)
                XCTAssertTrue(SocialTarget.friend(paused).matches(jump, routeFallback: true))
                XCTAssertFalse(SocialTarget.friend(paused).matches(jump))
            }

            // The friend moves between the list refresh and the Join click.
            // Resolve against the live socket, never the older list distance.
            ride.distance += 2
            var answer: RideJoin?
            try await pump(ride) {
                answer = await self.friend.joinFriend(visible.username, tracks: [track])
                return answer?.distance == ride.distance
            }
            let join = try XCTUnwrap(answer)
            XCTAssertEqual(join.originWorldID, world.rawValue)
            XCTAssertEqual(join.world, world)
            XCTAssertEqual(join.room, room)
            XCTAssertTrue(join.band)
            XCTAssertTrue(friend.apply(join))
            XCTAssertFalse(friend.shareLocation)
            var other = Ride(rider: Rider(), source: .demo, mode: .free, world: join.world, routeOffset: join.distance)
            other.speed = 7
            other.watts = 140
            friend.start(ride: other)
            try await pump(ride, other) {
                self.host.riders.first?.id == self.friend.identity?.id &&
                self.friend.riders.first?.id == self.host.identity?.id && self.friend.pace > 0
            }
            XCTAssertEqual(friend.riders.first?.distance, ride.distance)
            XCTAssertEqual(host.riders.first?.distance, join.distance)
            XCTAssertEqual(other.summary.distance, 0)
            if world.track == nil { XCTAssertTrue(friend.locations.isEmpty) }
            host.finish()
            friend.finish()
            XCTAssertTrue(friend.room.isEmpty)
            XCTAssertFalse(host.shareLocation)
        }
    }

    private func riding(_ track: RealTrack, roadX: Double = 0) throws -> Ride {
        var ride = Ride(rider: Rider(), source: .demo, mode: .free, world: .real(track))
        let street = RealMapFeature(layer: "transportation", kind: 2, tags: ["class": "minor"],
                                    paths: [[SIMD2(roadX, -100), SIMD2(roadX, 100)]])
        ride.installScenery(RealSceneryMesh.build(track: track, distance: 0, features: [street],
                                                  tiles: [:], mapped: true, partial: false, revision: 1,
                                                  roam: ride.roam?.pose))
        XCTAssertEqual(ride.roam?.ready, true)
        return ride
    }

    func testLoopbackRoamingFriendsJoinInPublicWhilePausedAndInCodeRooms() async throws {
        defer { host.reset(); friend.reset() }
        try await registerFriends()
        let track = try RealTrack(roam: RoamStart(name: "Start", latitude: 0, longitude: 0, bearing: 0))
        var ride = try riding(track)
        ride.advance(seconds: 4, sample: SensorSample())
        host.room = room
        host.start(ride: ride)
        _ = try await presence(ride, live: true)
        let group = await friend.joinFriend(leader, tracks: [])
        XCTAssertEqual(group?.room, room)
        host.finish()

        host.room = ""
        host.banded = true
        host.start(ride: ride)
        _ = try await presence(ride, live: true, paused: true)
        let pausedJoin = await friend.joinFriend(leader, tracks: [])
        XCTAssertTrue(pausedJoin?.world.track?.isRoaming == true)
        XCTAssertEqual(pausedJoin?.room, "")

        ride.steer(-1, brake: 0)
        ride.advance(seconds: 1.5, sample: SensorSample())
        let point = try XCTUnwrap(ride.location)
        XCTAssertLessThan(point.longitude, 0)
        let visible = try await presence(ride, live: true)
        let pending = await friend.joinFriend(visible.username, tracks: [])
        XCTAssertTrue(friend.apply(try XCTUnwrap(pending)))
        friend.discardPendingJoin()
        XCTAssertTrue(friend.room.isEmpty)
        let answer = await friend.joinFriend(visible.username, tracks: [])
        let join = try XCTUnwrap(answer, friend.socialError ?? "Missing free-roam destination")
        let local = try XCTUnwrap(join.world.track)
        let start = try XCTUnwrap(local.roamStart)
        XCTAssertEqual(join.originWorldID, ride.world.rawValue)
        XCTAssertNotEqual(local.id, track.id)
        XCTAssertTrue(start.atFriend)
        XCTAssertEqual(join.distance, 0)
        XCTAssertFalse(join.band)
        XCTAssertTrue(join.room.isEmpty)
        XCTAssertEqual(start.latitude, point.latitude, accuracy: 1e-8)
        XCTAssertEqual(start.longitude, point.longitude, accuracy: 1e-8)
        let heading = try XCTUnwrap(ride.roam?.pose.bearing) * 180 / .pi
        XCTAssertEqual((start.bearing - heading).remainder(dividingBy: 360), 0, accuracy: 1e-6)
        XCTAssertFalse(friend.riding)
        XCTAssertTrue(friend.apply(join))
        XCTAssertFalse(friend.shareLocation)
        // Even when the nearest street runs north 12 m away, start at
        // the friend's shared position and heading if the spot is clear.
        let other = try riding(local, roadX: 12)
        let actual = try XCTUnwrap(other.location)
        // TrackMap stores its local origin in integer 1e-7 degrees.
        XCTAssertEqual(actual.latitude, (point.latitude * 1e7).rounded() / 1e7)
        XCTAssertEqual(actual.longitude, (point.longitude * 1e7).rounded() / 1e7)
        let bearing = try XCTUnwrap(other.roam?.pose.bearing)
        XCTAssertEqual((bearing * 180 / .pi - heading).remainder(dividingBy: 360), 0, accuracy: 1e-6)
        friend.start(ride: other)
        try await pump(ride, other) {
            self.friend.locations.first?.trackID == track.id && self.host.locations.first?.trackID == local.id
        }
        let marker = try XCTUnwrap(friend.locations.first)
        XCTAssertEqual(marker.id, host.identity?.id)
        XCTAssertEqual(marker.latitude, point.latitude, accuracy: 1e-8)
        XCTAssertEqual(marker.longitude, point.longitude, accuracy: 1e-8)
        XCTAssertTrue(host.riders.isEmpty && friend.riders.isEmpty)
        XCTAssertEqual(friend.pace, 0)
        host.finish()
        XCTAssertTrue(host.locations.isEmpty)
        try await pump(ride, other) { self.friend.locations.isEmpty }
    }
}
