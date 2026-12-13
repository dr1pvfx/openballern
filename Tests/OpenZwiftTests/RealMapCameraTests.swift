import XCTest
@testable import OpenZwift

final class RealMapCameraTests: XCTestCase {
    private func ride(_ track: RealTrack, offset: Double = 0) -> Ride {
        Ride(rider: Rider(), source: .demo, mode: .free, world: .real(track), routeOffset: offset)
    }

    func testFollowingAcrossDateLineAndReversingAtFinish() throws {
        let track = try RealTrack(name: "East", coordinates: [
            .init(latitude: 0, longitude: 179.999, elevation: 8),
            .init(latitude: 0, longitude: -179.999, elevation: 8)
        ])
        var camera = RealMapCamera()
        let joined = ride(track, offset: 100)
        let frame = try XCTUnwrap(camera.update(ride: joined, angle: .follow, now: 1))
        XCTAssertEqual(frame.heading, 90, accuracy: 0.01)
        XCTAssertLessThan(frame.center.longitude, -179.99)
        let target = track.project(latitude: frame.center.latitude, longitude: frame.center.longitude)
        XCTAssertEqual(target.x, 100 + 0.13 * frame.distance, accuracy: 0.02)
        XCTAssertEqual(frame, camera.update(ride: joined, angle: .follow, now: 1.03))

        let reverse = ride(try track.reversed(), offset: track.length)
        let atEnd = try XCTUnwrap(camera.update(ride: reverse, angle: .follow, now: 1.06))
        XCTAssertEqual(atEnd.heading, 270, accuracy: 0.01)
        XCTAssertLessThan(atEnd.center.longitude, 179.999)
        let north = try XCTUnwrap(camera.update(ride: reverse, angle: .north, now: 1.09))
        XCTAssertEqual(north.heading, 0)
        XCTAssertEqual(north.center, reverse.location)
    }

    func testTurnTakesShortPathThroughNorth() throws {
        let track = try RealTrack(name: "Bend", coordinates: [
            .init(latitude: 0, longitude: 0, elevation: 0),
            .init(latitude: 0.001, longitude: -0.0002, elevation: 0),
            .init(latitude: 0.002, longitude: 0, elevation: 0)
        ])
        var camera = RealMapCamera()
        var course = ride(track, offset: 91)
        let before = try XCTUnwrap(camera.update(ride: course, angle: .close, now: 0))
        course.distance = 42
        let turning = try XCTUnwrap(camera.update(ride: course, angle: .close, now: 0.1))
        let after = try XCTUnwrap(camera.update(ride: course, angle: .close, now: 0.2))
        XCTAssertGreaterThan(before.heading, 345)
        XCTAssertGreaterThan(turning.heading, before.heading)
        XCTAssertTrue((0..<10).contains(after.heading))
        let settled = try XCTUnwrap(camera.update(ride: course, angle: .panorama, now: 1.5))
        XCTAssertEqual(settled.heading, 11.31, accuracy: 0.1)
        XCTAssertGreaterThan(settled.distance, after.distance)
        XCTAssertLessThan(settled.pitch, after.pitch)
    }

    func testRequiresMappedPositionAndFollowsSnappedRoamStreet() throws {
        var camera = RealMapCamera()
        let world = Ride(rider: Rider(), source: .demo, mode: .free)
        XCTAssertNil(camera.update(ride: world, angle: .follow, now: 0))
        let track = try RealTrack(roam: RoamStart(name: "Start", latitude: 0, longitude: 0, bearing: 250))
        var roaming = ride(track)
        XCTAssertNil(camera.update(ride: roaming, angle: .follow, now: 0))
        let street = RealMapFeature(layer: "transportation", kind: 2, tags: ["class": "minor"],
                                    paths: [[.init(-100, 25), .init(100, 25)]])
        roaming.installScenery(RealSceneryMesh.build(track: track, distance: 0, features: [street],
            tiles: [:], mapped: true, partial: true, revision: 1, roam: roaming.roam?.pose))
        let frame = try XCTUnwrap(camera.update(ride: roaming, angle: .follow, now: 1))
        XCTAssertEqual(frame.heading, 270, accuracy: 0.01)
        let projected = track.project(latitude: frame.center.latitude, longitude: frame.center.longitude)
        XCTAssertEqual(projected.y, 25, accuracy: 0.02)
        XCTAssertLessThan(projected.x, 0)
    }
}
