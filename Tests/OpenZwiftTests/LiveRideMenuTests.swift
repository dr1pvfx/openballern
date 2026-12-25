import XCTest
@testable import OpenZwift

final class LiveRideMenuTests: XCTestCase {
    @MainActor
    func testWorkoutKeepsRecordingAndChangingTargetsBehindMenus() async {
        let game = Game(previewOnly: true)
        game.mode = .workout
        game.selected = Workout(name: "Intervals", blocks: [.init("Easy", 5, 50), .init("Build", 5, 80)])
        game.start()
        game.tick(now: 10)
        let initialTarget = game.ride.target
        for (index, panel) in [Panel.setup, .devices, .online, .friends, .career, .history].enumerated() {
            game.open(panel)
            game.tick(now: 11 + Double(index))
            XCTAssertTrue(game.active)
            XCTAssertEqual(game.ride.points.count, index + 1)
        }
        XCTAssertNotEqual(game.ride.target, initialTarget)
        let distance = game.ride.distance
        game.close()
        game.tick(now: 17)
        XCTAssertEqual(game.ride.elapsed, 7)
        XCTAssertGreaterThan(game.ride.distance, distance)

        game.open(.devices)
        for time in 18...20 { game.tick(now: Double(time)) }
        XCTAssertNil(game.result)
        XCTAssertEqual(game.panel, .devices)
        XCTAssertEqual(game.ride.mode, .free)
        XCTAssertTrue(game.active)
        game.tick(now: 21)
        XCTAssertEqual(game.ride.points.count, 11)
        XCTAssertNil(game.ride.points.last?.erg)

        game.finish()
        XCTAssertEqual(game.result?.duration, 11)
        XCTAssertEqual(game.result?.workoutStats?.duration, 10)
        XCTAssertNil(game.panel)
        XCTAssertFalse(game.active)
    }

    @MainActor
    func testExplicitPauseSurvivesNavigationAndCanBeUsedFromSettings() async {
        let game = Game(previewOnly: true)
        game.start()
        game.tick(now: 10)
        game.tick(now: 11)
        game.pause()
        game.open(.devices)
        game.tick(now: 20)
        game.close()
        XCTAssertTrue(game.paused)
        XCTAssertEqual(game.ride.elapsed, 1)

        game.open(.setup)
        game.pause()
        game.tick(now: 30)
        game.tick(now: 31)
        XCTAssertEqual(game.ride.elapsed, 2)
        game.pause()
        game.close()
        XCTAssertTrue(game.paused)
    }

    @MainActor
    func testDevicesPreservesFTPAssessmentUntilExplicitPause() async {
        let game = Game(previewOnly: true)
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .ramp)
        ride.advance(seconds: 360, sample: .init(watts: 200, rpm: 85))
        game.showPreviewRide(ride)
        XCTAssertNotNil(game.ride.estimate)
        game.open(.devices)
        game.close()
        XCTAssertFalse(game.ride.testInterrupted)
        XCTAssertEqual(game.ride.estimate, ride.estimate)
        game.pause()
        XCTAssertTrue(game.ride.testInterrupted)
    }

    @MainActor
    func testTestingShifterInDevicesLeavesSprintAndGearIntact() async {
        let game = Game(previewOnly: true)
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        ride.distance = ride.world.sprintStart - 1
        ride.speed = 8
        ride.advance(seconds: 1, sample: .init(watts: 200, rpm: 85))
        game.showPreviewRide(ride)
        XCTAssertNotNil(ride.sprint.startedAt)
        game.open(.devices)
        game.devices.onShift?(1)
        XCTAssertEqual(game.ride.gear, ride.gear)
        game.close()
        XCTAssertEqual(game.ride.sprint.startedAt, ride.sprint.startedAt)
        game.devices.onShift?(1)
        XCTAssertEqual(game.ride.gear, ride.gear + 1)
        game.pause()
        XCTAssertNil(game.ride.sprint.startedAt)
    }

    @MainActor
    func testPowerLossAndClockInterruptionsPauseEvenWhileBrowsing() async {
        let game = Game(previewOnly: true)
        game.showPreviewRide(Ride(rider: Rider(), source: .bluetooth, mode: .free))
        game.open(.devices)
        game.tick(now: 10) // No power reading.
        XCTAssertTrue(game.paused)
        XCTAssertNotNil(game.problem)
        game.close()
        XCTAssertTrue(game.paused)

        let demo = Game(previewOnly: true)
        demo.start()
        demo.tick(now: 10)
        demo.open(.friends)
        demo.tick(now: 13)
        demo.close()
        XCTAssertTrue(demo.paused)
        XCTAssertEqual(demo.ride.elapsed, 0)
    }
}
