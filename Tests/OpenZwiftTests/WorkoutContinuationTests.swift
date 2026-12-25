import XCTest
@testable import OpenZwift

final class WorkoutContinuationTests: XCTestCase {
    @MainActor
    func testDemoContinuesUntilExplicitFinish() throws {
        let game = Game(previewOnly: true)
        game.mode = .workout
        game.selected = Workout(name: "Quick spin", blocks: [.init("Spin", 5, 50)])
        game.start()
        game.advancePreview(seconds: 4.75)
        game.tick(now: 100)
        game.tick(now: 100.5)
        XCTAssertNil(game.result)
        XCTAssertTrue(game.active)
        XCTAssertEqual(game.ride.mode, .free)
        XCTAssertTrue(game.canToggleFreeERG)
        XCTAssertNil(game.ride.workoutCallout)
        let stats = try XCTUnwrap(game.ride.workoutStats)
        XCTAssertEqual(stats.duration, 5)
        game.toggleFreeERG()
        XCTAssertNotNil(game.ride.target)
        game.tick(now: 101.5)
        XCTAssertGreaterThan(game.ride.distance, stats.distance)
        game.finish()
        let result = try XCTUnwrap(game.result)
        XCTAssertEqual(result.duration, 6)
        XCTAssertEqual(result.workoutStats, stats)
        XCTAssertEqual(result.workoutCompleted, true)
        XCTAssertEqual(result.title, "Quick spin")
    }

    func testWinterCreditAndFreeRideControlsSurviveRecovery() throws {
        let calendar = WinterPlan.calendar(TimeZone(secondsFromGMT: 0)!)
        let start = WinterPlan.date(slot: 0, year: 2027, calendar: calendar)
        let plan = WinterPlan.sessions[0].workout
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .workout, workout: plan)
        ride.advance(seconds: 2700, sample: .init(watts: 185, rpm: 82))
        let stats = try XCTUnwrap(ride.workoutStats)
        XCTAssertEqual(stats.average, 185)
        XCTAssertEqual(stats.peak, 185)
        ride.shift(1)
        XCTAssertEqual(ride.gear, 2)
        ride.toggleFreeERG()
        ride.shift(1)
        ride.advance(seconds: 10, sample: .init(watts: 310, rpm: 90))
        let state = try JSONDecoder().decode(RideRecovery.State.self, from: JSONEncoder().encode(ride.recoveryState))
        let recovery = RideRecovery(id: UUID(), header: try ride.recoveryHeader(startedAt: start),
                                    state: state, points: ride.points, fixes: [], revision: 1)
        var resumed = try Ride(recovery: recovery)
        XCTAssertEqual(resumed.mode, .free)
        XCTAssertEqual(resumed.target, ride.freeERGWatts)
        resumed.advance(seconds: 1, sample: .init(watts: 110))
        var summary = resumed.summary
        summary.fitStartedAt = start
        summary.date = start.addingTimeInterval(resumed.elapsed)
        XCTAssertEqual(summary.workoutStats, stats)
        XCTAssertEqual(summary.duration, 2711)
        XCTAssertEqual(summary.peak, 310)
        XCTAssertEqual(summary.workoutID, plan.id)
        var progress = WinterPlan.Progress()
        progress.record(summary, calendar: calendar)
        XCTAssertEqual(progress.completed[2027], [0])
    }
}
