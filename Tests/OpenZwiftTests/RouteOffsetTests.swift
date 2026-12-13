import XCTest
@testable import OpenZwift

final class RouteOffsetTests: XCTestCase {
    private let sample = SensorSample(watts:224,rpm:85,bpm:134)

    private func start(_ meters: Double, world: RideWorld = .dunes, rider: Rider = Rider()) -> Ride {
        Ride(rider:rider,source:.bluetooth,mode:.free,world:world,routeOffset:meters)
    }

    func testJumpChangesCoursePhysicsButDoesNotCreditPriorEffort() throws {
        for world in RideWorld.allCases {
            let at = world.length * 0.61
            var joined = start(at,world:world)
            var reference = start(0,world:world)
            reference.distance = at
            XCTAssertEqual(joined.distance,0)
            XCTAssertEqual(joined.routeDistance,at)
            XCTAssertEqual(joined.ascent,0)
            XCTAssertEqual(joined.grade,reference.grade)
            joined.advance(seconds:12,sample:sample)
            reference.advance(seconds:12,sample:sample)
            XCTAssertEqual(joined.speed,reference.speed,accuracy:1e-8)
            XCTAssertEqual(joined.ascent,reference.ascent,accuracy:1e-8)
            XCTAssertEqual(joined.routeDistance,reference.distance,accuracy:1e-8)
            XCTAssertEqual(joined.points.last?.distance,joined.distance)
            XCTAssertEqual(joined.points.last?.grade,joined.grade)
            XCTAssertEqual(joined.summary.distance,joined.distance)
            let progress = Progression(rider:joined.rider,history:[joined.summary])
            XCTAssertEqual(progress.distance,joined.distance)
            XCTAssertEqual(progress.rideXP,0)
        }
    }

    func testJoiningMidSprintDoesNotStartAttemptOrDisableNextSprint() {
        var ride = start(325)
        ride.advance(seconds:85,sample:sample)
        XCTAssertGreaterThan(ride.distance,450)
        XCTAssertEqual(ride.sprint.attempts,0)
        XCTAssertNil(ride.sprint.best)
        XCTAssertNil(ride.sprint.startedAt)
        var valid = start(240)
        valid.advance(seconds:45,sample:sample)
        XCTAssertEqual(valid.sprint.attempts,1)
        XCTAssertNotNil(valid.sprint.last)
        XCTAssertFalse(valid.assisted)
    }

    func testFirstCrossingStartsLapClockAndSecondFinishesIt() throws {
        let length = RideWorld.dunes.length
        var ride = start(3 * length - 10)
        XCTAssertEqual(ride.routeOffset,length - 10)
        XCTAssertTrue(ride.partialLap)
        XCTAssertEqual(ride.lap,0)
        ride.advance(seconds:6,sample:sample)
        XCTAssertFalse(ride.partialLap)
        XCTAssertEqual(ride.routeLap,1)
        XCTAssertEqual(ride.lap,0)
        XCTAssertNil(ride.previousLap)
        XCTAssertLessThan(ride.lapElapsed,6)
        while ride.lap == 0 && ride.elapsed < 1000 { ride.advance(seconds:1,sample:sample) }
        XCTAssertEqual(ride.routeLap,2)
        XCTAssertEqual(ride.lap,1)
        XCTAssertEqual(ride.sprint.attempts,1)
        XCTAssertEqual(ride.summary.analytics?.laps,1)
        XCTAssertEqual(try XCTUnwrap(ride.previousLap),try XCTUnwrap(ride.summary.analytics?.bestLap),accuracy:0.03)
        XCTAssertEqual(start(length).routeOffset,0)
        XCTAssertEqual(start(-1).routeOffset,0)
        XCTAssertEqual(start(.nan).routeOffset,0)
        XCTAssertEqual(start(.infinity).routeOffset,0)
    }

    func testLibraryDoesNotStitchTwoPartialsIntoAPersonalBest() throws {
        var library = Library()
        var ride = start(500.5,rider:library.rider)
        func points(_ count: Int) -> [RidePoint] {
            (1...count).map {
                RidePoint(second:$0,watts:224,cadence:85,heart:nil,distance:Double($0*10),speed:10,
                          grade:0,gear:12,erg:nil)
            }
        }
        ride.elapsed = 400
        ride.distance = 4000
        ride.points = points(400)
        XCTAssertEqual(ride.summary.analytics?.laps,0)
        XCTAssertNil(ride.summary.analytics?.bestLap)
        library.appendRide(ride.summary,points:ride.points)
        XCTAssertNil(library.ghost(for:.dunes))
        ride.distance = 7500
        ride.elapsed = 750
        ride.points = points(750)
        let summary = ride.summary
        XCTAssertEqual(summary.analytics?.laps,1)
        XCTAssertEqual(try XCTUnwrap(summary.analytics?.bestLap),400,accuracy:1e-8)
        library.appendRide(summary,points:ride.points)
        let decoded = try JSONDecoder().decode(Library.self,from:JSONEncoder().encode(library))
        let ghost = try XCTUnwrap(decoded.ghost(for:.dunes))
        XCTAssertEqual(ghost.time,400,accuracy:1e-8)
        XCTAssertEqual(try XCTUnwrap(ghost.pose(lap:1,elapsed:20)).distance,4200,accuracy:0.001)
        XCTAssertEqual(RiderStats(history:decoded.history,riderID:decoded.active,period:.all).totals.laps,1)
        var recovered = decoded
        recovered.history[0].analytics = nil
        recovered.restoreRecords { _ in ride.points }
        XCTAssertEqual(recovered.history[0].analytics,summary.analytics)
    }

    func testPointToPointStopsAtTrueEndAndUsesLocalHeading() throws {
        // North for 100 m, then east up a slope. Join with 25 m remaining.
        let samples = (0...50).map { i -> SIMD3<Double> in
            let east = Double(max(0,i-25))
            return SIMD3(3.95*east,10+0.4*east,Double(-4*min(i,25)))
        }
        let track = try RealTrack(name:"Corner",note:"Synthetic",map:TrackMap(latitude:53,longitude:10),
                                  ids:("forward","reverse"),length:200,samples:samples)
        var ride = start(175,world:.real(track))
        ride.speed = 10
        XCTAssertEqual(ride.heading,.pi/2,accuracy:0.001)
        XCTAssertEqual(ride.grade,track.roadProfile(at:175).grade)
        XCTAssertEqual(ride.simulationGrade,track.grade(at:175))
        ride.advance(seconds:100,sample:sample)
        XCTAssertTrue(ride.finished)
        XCTAssertEqual(ride.routeDistance,200)
        XCTAssertEqual(ride.distance,25)
        XCTAssertEqual(ride.summary.distance,25)
        XCTAssertEqual(ride.ascent,2.5,accuracy:0.0001)
        XCTAssertLessThan(ride.elapsed,5)
        XCTAssertEqual(ride.lap,0)
        XCTAssertNil(ride.previousLap)
        XCTAssertEqual(ride.summary.analytics?.laps,0)
        XCTAssertEqual(ride.sprint.attempts,0)
        let past = start(300,world:.real(track))
        XCTAssertTrue(past.finished)
        XCTAssertEqual(past.routeDistance,track.length)
        XCTAssertEqual(past.distance,0)
    }
}
