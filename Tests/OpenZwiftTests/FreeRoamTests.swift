import XCTest
import simd
@testable import OpenZwift

final class FreeRoamTests: XCTestCase {
    typealias P = SIMD2<Double>

    private let start = RoamStart(name: "Crossroads", latitude: 52.51, longitude: 13.38, bearing: 0)
    private let sample = SensorSample(watts: 185, rpm: 87, bpm: 125)

    private func streets(_ track: RealTrack, at xy: P = .zero, revision: Int = 1,
                         obstacle: Bool = false) throws -> RealScenerySnapshot {
        var shapes = [RealMapFeature(layer: "transportation", kind: 2, tags: ["class":"minor"],
                                    paths: [[P(0,-510), P(0,800)], [P(-350,40), P(350,40)]])]
        if obstacle {
            shapes.append(RealMapFeature(layer: "building", kind: 3, tags: ["render_height":"7"],
                                         paths: [[P(-9,20), P(-9,42), P(9,42), P(9,20)]]))
        }
        let pose = RoamPose(xy: xy, elevation: 0, bearing: 0, grade: 0, curvature: 0)
        return try XCTUnwrap(RealSceneryMesh.build(track: track, distance: 0, features: shapes,
                                                   tiles: [:], mapped: true, partial: false, revision: revision, roam: pose))
    }

    private func readyRide(obstacle: Bool = false) throws -> Ride {
        let track = try RealTrack(roam: start)
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free, world: .real(track))
        ride.installScenery(try streets(track, obstacle: obstacle))
        XCTAssertTrue(ride.roam?.ready == true)
        return ride
    }

    func testTurnsChangeWindLocationAndDistanceIndependentlyOfRoomPace() throws {
        var right = try readyRide()
        right.weather = RideWeather(time: Date(), temperature: 16, pressure: 1015, precipitation: 0,
                                    clouds: 20, wind: 6, from: 90, code: 0, daylight: true)
        right.advance(seconds: 6, sample: sample)
        var left = right
        right.steer(1, brake: 0)
        left.steer(-1, brake: 0)
        right.advance(seconds: 1.4, sample: sample, groupPace: 32, drafting: true)
        left.advance(seconds: 1.4, sample: sample)
        XCTAssertLessThan(left.heading, -0.5)
        XCTAssertGreaterThan(right.heading, 0.5)
        XCTAssertLessThan(try XCTUnwrap(left.location).longitude, start.longitude)
        XCTAssertGreaterThan(try XCTUnwrap(right.location).longitude, start.longitude)
        XCTAssertLessThan(right.speed, left.speed)
        XCTAssertFalse(right.assisted)
        XCTAssertFalse(right.finished)
        XCTAssertEqual(right.points.count, 7)
        XCTAssertEqual(right.roam?.fixes.count, 7)
        XCTAssertEqual(right.summary.freeRoam, true)
        XCTAssertNil(right.summary.analytics?.bestLap)
        XCTAssertGreaterThan(try XCTUnwrap(right.roam?.trail.count), 4)
    }

    func testBrakingStopsThenTurnsInPlaceWithoutChangingERG() throws {
        var ride = try readyRide()
        ride.toggleFreeERG()
        let watts = ride.target
        ride.advance(seconds: 10, sample: sample)
        ride.steer(0, brake: 1)
        ride.advance(seconds: 0.2, sample: sample)
        XCTAssertGreaterThan(ride.brakeWatts, 0)
        ride.advance(seconds: 2.5, sample: sample)
        XCTAssertEqual(ride.speed, 0)
        let at = ride.distance
        ride.steer(1, brake: 1)
        ride.advance(seconds: 1.07, sample: sample)
        XCTAssertEqual(ride.distance, at, accuracy: 1e-6)
        XCTAssertEqual(ride.heading, Double.pi/2, accuracy: 0.06)
        ride.resetSteering()
        ride.advance(seconds: 4, sample: sample)
        XCTAssertGreaterThan(ride.distance, at)
        XCTAssertEqual(ride.target, watts)
        XCTAssertEqual(ride.watts, 185)
    }

    func testObstacleStopsProgressAndAllowsTurningAway() throws {
        var ride = try readyRide(obstacle: true)
        ride.advance(seconds: 13, sample: sample)
        XCTAssertEqual(ride.speed, 0)
        XCTAssertTrue((18...20).contains(ride.distance))
        XCTAssertEqual(ride.roam?.ready, true)
        ride.steer(1, brake: 1)
        ride.advance(seconds: 2.05, sample: sample)
        ride.resetSteering()
        ride.advance(seconds: 3, sample: sample)
        XCTAssertGreaterThan(ride.distance, 20)
        XCTAssertLessThan(try XCTUnwrap(ride.roam?.pose.xy.y), 18)
    }

    func testCoverageLossAndReloadPreserveThePath() throws {
        let track = try RealTrack(roam: start)
        var ride = Ride(rider: Rider(), source: .demo, mode: .free, world: .real(track))
        XCTAssertNil(ride.location)
        ride.installScenery(try streets(RealTrack(roam: start)))
        ride.advance(seconds: 1, sample: sample)
        XCTAssertEqual(ride.elapsed, 0)
        ride.installScenery(try streets(track))
        ride.advance(seconds: 110, sample: sample)
        XCTAssertEqual(ride.roam?.ready, false)
        XCTAssertLessThan(ride.distance, 390)
        XCTAssertGreaterThan(ride.distance, 388)
        let last = try XCTUnwrap(ride.roam?.pose)
        let before = ride.elapsed
        let first = ride.roam?.startFix
        ride.advance(seconds: 1, sample: sample)
        XCTAssertEqual(ride.elapsed, before)
        ride.installScenery(try streets(track, at: last.xy, revision: 2))
        XCTAssertEqual(ride.roam?.startFix, first)
        XCTAssertEqual(ride.roam?.pose.xy, last.xy)
        ride.advance(seconds: 8, sample: sample)
        XCTAssertGreaterThan(ride.distance, 400)
        XCTAssertFalse(ride.finished)
        XCTAssertEqual(ride.roam?.fixes.count, ride.points.count)
    }

    func testGPXIgnoresAllSteeringAndStopsAtTheOriginalFinish() throws {
        let track = try RealTrack(name: "Fixed course", coordinates: [
            GeoPoint(latitude: 0, longitude: 0, elevation: 7),
            GeoPoint(latitude: 0.001, longitude: 0.001, elevation: 7)
        ])
        var ride = Ride(rider: Rider(), source: .demo, mode: .free, world: .real(track))
        var reference = ride
        ride.steer(-1, brake: 1)
        ride.installScenery(try streets(RealTrack(roam: start)))
        ride.advance(seconds: 8, sample: sample)
        reference.advance(seconds: 8, sample: sample)
        XCTAssertEqual(ride.location, reference.location)
        XCTAssertEqual(ride.speed, reference.speed)
        XCTAssertEqual(ride.heading, reference.heading)
        XCTAssertNil(ride.roamTrace)
        ride.advance(seconds: 100, sample: sample)
        XCTAssertTrue(ride.finished)
        XCTAssertEqual(ride.distance, track.length)
        XCTAssertEqual(ride.location, track.coordinate(at: track.length))
    }

    @MainActor
    func testSetupWaitsForCoverageAndDoesNotSaveOrLeakStart() async throws {
        let game = Game(previewOnly: true)
        let previous = game.library.rider.preferredWorld
        game.chooseRoam(start)
        let track = try XCTUnwrap(game.world.track)
        XCTAssertTrue(game.liveEarth)
        XCTAssertFalse(game.canStart)
        game.start()
        XCTAssertTrue(game.preview)
        XCTAssertFalse(game.usesControl)
        XCTAssertEqual(game.library.rider.preferredWorld, previous)
        XCTAssertTrue(game.setFTP(230, for: game.library.active))
        XCTAssertEqual(game.world.track, track)
        XCTAssertThrowsError(try RealTrackStore(directory: FileManager.default.temporaryDirectory).save(track))
        game.online.shareLocation = true
        game.chooseWorld(.azure)
        XCTAssertFalse(game.liveEarth)
        XCTAssertFalse(game.online.shareLocation)
        XCTAssertTrue(game.canStart)
        XCTAssertNil(game.ride.roam)
    }
}
