import AppKit
import Metal
import XCTest
import simd
@testable import OpenZwift

final class TurnaroundTests: XCTestCase {
    private func hill() throws -> RealTrack {
        try RealTrack(name: "Hill", coordinates: [
            .init(latitude: 51, longitude: 8, elevation: 20),
            .init(latitude: 51.002, longitude: 8, elevation: 30)
        ])
    }

    @MainActor
    func testDefaultReturnOptionalOneWayAndLoopDirection() throws {
        let game = Game(previewOnly: true)
        let track = try hill()
        game.chooseRoute(track)
        XCTAssertEqual(game.world.track?.outbound, track)
        XCTAssertEqual(game.world.length, track.length * 2 + RealTrack.turnLength)
        game.scenery.mapStyle = .realistic
        game.chooseRoute(track, turnAround: false)
        XCTAssertEqual(game.scenery.mapStyle, .realistic)
        XCTAssertEqual(game.world.track, track)
        game.chooseRoute(try track.reversed())
        XCTAssertEqual(game.world.track?.outbound?.id, track.reverseID)
        XCTAssertEqual(game.world.track?.id, track.rideRoute().reverseID)
        game.forgetRoute(try track.reversed())
        XCTAssertNil(game.world.track)

        let loop = try RealTrack(name: "Loop", coordinates: [
            .init(latitude: 51, longitude: 8, elevation: 10),
            .init(latitude: 51.001, longitude: 8, elevation: 10),
            .init(latitude: 51.001, longitude: 8.002, elevation: 10),
            .init(latitude: 51, longitude: 8.002, elevation: 10),
            .init(latitude: 51, longitude: 8.00005, elevation: 10)
        ])
        XCTAssertTrue(loop.isLoop)
        game.chooseRoute(loop)
        XCTAssertEqual(game.world.track, loop)
        let reverse = try loop.reversed()
        game.chooseRoute(reverse)
        XCTAssertEqual(game.world.track, reverse)
        XCTAssertNil(game.world.track?.outbound)
        XCTAssertEqual(game.world.length, loop.length)
        XCTAssertEqual(reverse.coordinate(at: 0).longitude, loop.coordinate(at: loop.length).longitude, accuracy: 1e-8)
        XCTAssertEqual(try reverse.reversed().id, loop.id)
        let short = try RealTrack(name: "Short", coordinates: [
            .init(latitude: 51, longitude: 8, elevation: 10),
            .init(latitude: 51.00024, longitude: 8, elevation: 10)
        ])
        XCTAssertFalse(short.isLoop)
    }

    func testTurnFollowsLaneAndReturnsAlongTheSameSlope() throws {
        for track in [try hill(), try hill().reversed()] {
            let course = track.rideRoute()
            let world = RideWorld.real(course)
            XCTAssertEqual(course.ascent, 10)
            XCTAssertEqual(course.coordinate(at: 0), course.coordinate(at: course.length))
            XCTAssertEqual(course.grade(at: 50), -course.grade(at: course.length - 50), accuracy: 0.00001)
            XCTAssertEqual(course.roadProfile(at: 50).grade, -course.roadProfile(at: course.length - 50).grade, accuracy: 0.00001)
            let gate = track.sample(Float(track.length))
            var previous: V3?
            for frame in 0...100 {
                let meters = track.length + RealTrack.turnLength * Double(frame) / 100
                let turn = world.riderTurn(at: Float(meters)).road
                let rider = turn.point(Float(Drafting.lane))
                XCTAssertEqual(distance(rider, gate.p), Float(Drafting.lane), accuracy: 0.001)
                if let previous { XCTAssertLessThan(distance(previous, rider), 0.05) }
                if frame == 50 { XCTAssertGreaterThan(dot(turn.forward, -gate.right), 0.999) }
                if frame == 100 { XCTAssertLessThan(dot(turn.forward, gate.forward), -0.99) }
                previous = rider
            }
        }
    }

    func testSingleContinuousActivityBrakesAtGateAndFinishesAtHome() throws {
        let leg = try hill().reversed()
        let trip = leg.rideRoute()
        let sample = SensorSample(watts: 260, rpm: 90)
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free, world: .real(trip))
        var peak = 0.0
        while ride.distance < leg.length && ride.elapsed < 120 {
            ride.advance(seconds: 0.1, sample: sample)
            peak = max(peak, ride.speed)
        }
        XCTAssertFalse(ride.finished)
        XCTAssertGreaterThan(peak, 7)
        XCTAssertLessThan(ride.speed, 3.2)
        XCTAssertGreaterThanOrEqual(ride.distance, leg.length)
        ride.advance(seconds: 6, sample: sample)
        XCTAssertGreaterThan(ride.grade, 0)
        XCTAssertLessThan(try XCTUnwrap(ride.location).latitude, leg.coordinate(at: 0).latitude)
        let state = RideRecovery(id: UUID(), header: try ride.recoveryHeader(startedAt: Date()), state: ride.recoveryState,
                                 points: ride.points, fixes: [], revision: 1)
        var restored = try state.restore().ride
        XCTAssertEqual(restored.world.track?.outbound, leg)
        XCTAssertEqual(restored.location, ride.location)
        restored.advance(seconds: 200, sample: sample)
        XCTAssertTrue(restored.finished)
        XCTAssertEqual(restored.distance, trip.length)
        XCTAssertEqual(restored.location, leg.coordinate(at: 0))
        XCTAssertEqual(restored.ascent, 10, accuracy: 0.02)
        XCTAssertTrue(zip(restored.points, restored.points.dropFirst()).allSatisfy { $0.distance <= $1.distance })
        let fit = ActivityFIT.encode(summary: restored.summary, points: restored.points, track: trip)
        XCTAssertTrue(ActivityFIT.complete(fit))
        var oneWay = Ride(rider: Rider(), source: .bluetooth, mode: .free, world: .real(leg))
        oneWay.advance(seconds: 120, sample: sample)
        XCTAssertTrue(oneWay.finished)
        XCTAssertEqual(oneWay.distance, leg.length)
    }

    func testStoredTripSharesFileAndMatchesInvitation() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = RealTrackStore(directory: folder)
        let track = try hill()
        let trip = track.rideRoute()
        try store.save(trip)
        XCTAssertEqual(store.saved(), [track])
        XCTAssertEqual(store.load(id: trip.id)?.outbound, track)
        let id = RideWorld.real(trip).rawValue
        XCTAssertEqual(try RideJoin.resolve(id, tracks: [track]).track, trip)
        XCTAssertEqual(try SocialRoute.matching(track.reversed(), id: id), trip)
        XCTAssertNotEqual(trip.id, track.id)
        try store.delete(id: track.id)
        XCTAssertNil(store.load(id: trip.id))
    }

    @MainActor
    func testRenderApproachTurnAndReturn() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Requires Metal") }
        _ = NSApplication.shared
        let track = try hill()
        let trip = track.rideRoute()
        let view = RideSceneView(frame: NSRect(x: 0, y: 0, width: 800, height: 450))
        view.world = .real(trip)
        for (name, at) in [("approach", track.length - 16), ("gate", track.length),
                           ("turn", trip.length / 2), ("exit", track.length + RealTrack.turnLength),
                           ("return", track.length + 20), ("finish", trip.length - 16)] {
            view.update(distance: at, speed: 2.5, cadence: 80, grade: trip.grade(at: at))
            let tiff = try XCTUnwrap(view.snapshot().tiffRepresentation)
            if let path = ProcessInfo.processInfo.environment["OPENBALLERN_MAP_PREVIEWS"] {
                let folder = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let png = try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
                try png.write(to: folder.appendingPathComponent(name + ".png"))
            }
        }
    }

    func testCheckeredGatesAtBothEndsAndTurnSignOnlyAtFarEnd() throws {
        let leg = try hill()
        let trip = leg.rideRoute()
        for index in [0, Int(leg.length / 100)] {
            let (mesh, offset) = RealScenerySnapshot.fallback(index, track: trip)
            let gate = mesh.vertices.dropFirst(offset)
            XCTAssertTrue(gate.contains { $0.rgb == 0x25ec7c })
            XCTAssertTrue(gate.contains { $0.rgb == 0xf6ffe8 })
            XCTAssertEqual(gate.contains { $0.rgb == 0xff6328 }, index != 0)
            XCTAssertTrue(mesh.vertices.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        }
        let (road, offset) = RealScenerySnapshot.fallback(0, track: leg)
        XCTAssertEqual(road.vertices.count, offset)
    }
}
