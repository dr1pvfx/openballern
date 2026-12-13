import XCTest
@testable import OpenZwift

final class RealMapCameraTests: XCTestCase {
    private func ride(_ track: RealTrack, offset: Double = 0) -> Ride {
        Ride(rider: Rider(), source: .demo, mode: .free, world: .real(track), routeOffset: offset)
    }

    private func riderHeading(_ frame: RealMapCamera.Frame) -> Double {
        let heading = frame.heading + Double(frame.riderYaw) * 180 / .pi
        return (heading + 360).truncatingRemainder(dividingBy: 360)
    }

    func testChaseEyeIsBehindTheRiderAndAlignedWithTheMap() throws {
        let track = try RealTrack(name: "South", coordinates: [
            .init(latitude: 53.57, longitude: 10, elevation: 8),
            .init(latitude: 53.55, longitude: 10, elevation: 5)
        ])
        var camera = RealMapCamera()
        let rider = ride(track, offset: 140)
        let here = try XCTUnwrap(rider.location)
        let local = TrackMap(latitude: here.latitude, longitude: here.longitude)
        let frame = try XCTUnwrap(camera.update(ride: rider, now: 1))
        let yaw = frame.heading * .pi / 180
        let axis = SIMD2(sin(yaw), cos(yaw))
        let aim = local.project(frame.center.latitude, frame.center.longitude)
        typealias Shot = RealMapCamera.Frame
        let horizontal = Shot.distance * sin(Shot.pitch * .pi / 180)
        let eye = aim - axis * horizontal
        XCTAssertEqual(eye.x, -axis.x * Double(Shot.setback), accuracy: 0.01)
        XCTAssertEqual(eye.y, -axis.y * Double(Shot.setback), accuracy: 0.01)
        XCTAssertEqual(Double(Shot.height), Shot.distance * cos(Shot.pitch * .pi / 180), accuracy: 0.01)
        XCTAssertTrue((4...10).contains(Shot.setback))
        XCTAssertTrue((2...5).contains(Shot.height))
        XCTAssertEqual(riderHeading(frame), 180, accuracy: 0.01)
    }

    func testFollowingAcrossDateLineAndReversingAtFinish() throws {
        let track = try RealTrack(name: "East", coordinates: [
            .init(latitude: 0, longitude: 179.999, elevation: 8),
            .init(latitude: 0, longitude: -179.999, elevation: 8)
        ])
        var camera = RealMapCamera()
        let joined = ride(track, offset: 110)
        let frame = try XCTUnwrap(camera.update(ride: joined, now: 1))
        XCTAssertEqual(riderHeading(frame), 90, accuracy: 0.01)
        XCTAssertLessThan(frame.center.longitude, -179.99)
        let target = track.project(latitude: frame.center.latitude, longitude: frame.center.longitude)
        XCTAssertEqual(target.x, 110 + RealMapCamera.Frame.lead * sin(frame.heading * .pi / 180), accuracy: 0.02)
        XCTAssertEqual(frame, camera.update(ride: joined, now: 1.03))

        let reverse = ride(try track.reversed(), offset: track.length)
        let atEnd = try XCTUnwrap(camera.update(ride: reverse, now: 1.06))
        XCTAssertEqual(riderHeading(atEnd), 270, accuracy: 0.01)
        XCTAssertLessThan(atEnd.center.longitude, 179.999)
    }

    func testTurnTakesShortPathThroughNorth() throws {
        let track = try RealTrack(name: "Bend", coordinates: [
            .init(latitude: 0, longitude: 0, elevation: 0),
            .init(latitude: 0.001, longitude: -0.0002, elevation: 0),
            .init(latitude: 0.002, longitude: 0, elevation: 0)
        ])
        var camera = RealMapCamera()
        var course = ride(track, offset: 91)
        let before = try XCTUnwrap(camera.update(ride: course, now: 0))
        course.distance = 42
        let turning = try XCTUnwrap(camera.update(ride: course, now: 0.1))
        let after = try XCTUnwrap(camera.update(ride: course, now: 0.2))
        XCTAssertGreaterThan(before.heading, 345)
        XCTAssertGreaterThan((turning.heading - before.heading).remainder(dividingBy: 360), 0)
        XCTAssertTrue((0..<10).contains(after.heading))
        let settled = try XCTUnwrap(camera.update(ride: course, now: 1.5))
        XCTAssertEqual(riderHeading(settled), 11.31, accuracy: 0.1)
        XCTAssertEqual(settled.riderYaw, before.riderYaw, accuracy: 0.001)
        XCTAssertGreaterThan(abs(turning.riderYaw - before.riderYaw), 0.1)
    }

    func testRequiresMappedPositionAndFollowsSnappedRoamStreet() throws {
        var camera = RealMapCamera()
        let world = Ride(rider: Rider(), source: .demo, mode: .free)
        XCTAssertNil(camera.update(ride: world, now: 0))
        let track = try RealTrack(roam: RoamStart(name: "Start", latitude: 0, longitude: 0, bearing: 250))
        var roaming = ride(track)
        XCTAssertNil(camera.update(ride: roaming, now: 0))
        let street = RealMapFeature(layer: "transportation", kind: 2, tags: ["class": "minor"],
                                    paths: [[.init(-100, 25), .init(100, 25)]])
        roaming.installScenery(RealSceneryMesh.build(track: track, distance: 0, features: [street],
            tiles: [:], mapped: true, partial: true, revision: 1, roam: roaming.roam?.pose))
        let frame = try XCTUnwrap(camera.update(ride: roaming, now: 1))
        XCTAssertEqual(riderHeading(frame), 270, accuracy: 0.01)
        let projected = track.project(latitude: frame.center.latitude, longitude: frame.center.longitude)
        XCTAssertEqual(projected.y, 25 + RealMapCamera.Frame.lead * cos(frame.heading * .pi / 180), accuracy: 0.02)
        XCTAssertLessThan(projected.x, 0)
    }
}
