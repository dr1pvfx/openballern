import XCTest
@testable import OpenZwift

final class WorkoutCalloutTests: XCTestCase {
    private let rider = Rider(ftp: 200, cyclingThresholdHR: 170)
    private let steady = SensorSample(watts: 100, rpm: 88, bpm: 134)

    private func session(_ workout: Workout) -> Ride {
        Ride(rider: rider, source: .bluetooth, mode: .workout, workout: workout)
    }

    func testEveryLibraryWinterAndClassicSessionHasGuidance() throws {
        for workout in Workout.presets + (WorkoutLibrary.sessions + WinterPlan.sessions).map(\.workout) {
            var ride = session(workout)
            XCTAssertNotNil(ride.workoutCallout, workout.name)
            for block in workout.blocks {
                if block.seconds >= 20 {
                    let cue = try XCTUnwrap(ride.workoutCallout, workout.name)
                    XCTAssertFalse(cue.message.isEmpty)
                    if let goal = ride.heartGoal {
                        XCTAssertTrue(cue.title.contains("\(goal) bpm"))
                    } else {
                        XCTAssertTrue(cue.message.contains("\(try XCTUnwrap(ride.target)) W"), workout.name)
                    }
                }
                ride.skip()
            }
            XCTAssertNil(ride.workoutCallout)
        }
    }

    func testAdjustedFixedAndRelativeTargetsCountdownAndSkip() {
        var ride = session(Workout(name: "Custom", blocks: [
            Interval("Spin", 60, 50), Interval("Kick", 12, 300, absolute: true),
            Interval("Rest", 10, 48), Interval("Finish", 60, 45)
        ]))
        ride.advance(seconds: 51.9, sample: steady)
        XCTAssertNil(ride.workoutCallout)
        ride.advance(seconds: 0.1, sample: steady)
        XCTAssertEqual(ride.workoutCallout?.countdown, 8)
        XCTAssertEqual(ride.workoutCallout?.message, "Build to 300 W for 12 s.")
        ride.shift(1)
        XCTAssertEqual(ride.workoutCallout?.message, "Build to 315 W for 12 s.")
        ride.advance(seconds: 7.99, sample: steady)
        XCTAssertEqual(ride.workoutCallout?.countdown, 1)
        ride.advance(seconds: 0.01, sample: steady)
        XCTAssertEqual(ride.workoutCallout?.title, "Quick effort")
        ride.skip()
        XCTAssertNil(ride.workoutCallout)
        ride.skip()
        XCTAssertEqual(ride.workoutCallout?.title, "Cool down")
        ride.advance(seconds: 59, sample: steady)
        XCTAssertEqual(ride.workoutCallout?.title, "Almost there")
        ride.advance(seconds: 1, sample: steady)
        XCTAssertNil(ride.workoutCallout)
    }

    func testPacingReadsTheRecordedTargetAndKeepsTheMessageStable() {
        var ride = session(.endurance)
        ride.advance(seconds: 40, sample: steady)
        let praise = ride.workoutCallout
        XCTAssertEqual(praise?.kind, .praise)
        ride.advance(seconds: 6, sample: .init(watts: 0, rpm: 0))
        XCTAssertEqual(ride.workoutCallout, praise)
        ride.advance(seconds: 1, sample: steady)
        XCTAssertNil(ride.workoutCallout)
        for (watts, rpm, title) in [(125, 85, "Above target"), (70, 90, "Below target"),
                                    (100, 30, "Reset"), (0, 0, "Reset")] {
            var check = session(.endurance)
            check.advance(seconds: 40, sample: .init(watts: watts, rpm: rpm))
            XCTAssertEqual(check.workoutCallout?.title, title)
        }
    }

    func testHeartGuidanceAndMissingSignal() throws {
        let sessionHR = try XCTUnwrap(WorkoutLibrary.sessions.first { $0.heartPercent == 79 })
        var ride = session(sessionHR.workout)
        ride.skip()
        ride.skip()
        XCTAssertEqual(ride.workoutCallout?.title, "Heart rate · 134 bpm")
        ride.advance(seconds: 40, sample: steady)
        XCTAssertEqual(ride.workoutCallout?.kind, .praise)
        ride.advance(seconds: 90, sample: .init(watts: 136, rpm: 80))
        XCTAssertEqual(ride.workoutCallout?.title, "Check heart rate")
        ride.advance(seconds: 90, sample: .init(watts: 125, rpm: 80, bpm: 159))
        XCTAssertEqual(ride.workoutCallout?.kind, .pulse)
    }

    func testRepCountFollowsThePlanAndSkips() {
        var ride = session(.openers)
        ride.skip()
        XCTAssertEqual(ride.workoutCallout?.title, "Hard effort · 1 of 5")
        ride.skip()
        ride.skip()
        XCTAssertEqual(ride.workoutCallout?.title, "Hard effort · 2 of 5")
        var alternating = session(.overUnders)
        for _ in 0..<3 { alternating.skip() }
        XCTAssertEqual(alternating.workoutCallout?.title, "Surge · 1 of 6")
        alternating.skip()
        XCTAssertTrue(alternating.workoutCallout?.message.contains("Ease to 180 W") == true)
    }

    func testDrinkWaitsForAnEasyWindowAndDoesNotCarryIntoTheNextStep() throws {
        var ride = session(Workout(name: "Surges", blocks: [
            Interval("Long", 750, 92), Interval("Short rest", 15, 50),
            Interval("Easy", 90, 50), Interval("Sprint", 15, 152), Interval("Base", 900, 60)
        ]))
        ride.advance(seconds: 720, sample: steady)
        XCTAssertNil(ride.lastDrinkBreak)
        ride.advance(seconds: 45, sample: steady)
        XCTAssertNil(ride.lastDrinkBreak)
        ride.advance(seconds: 16, sample: steady)
        XCTAssertEqual(ride.workoutCallout?.kind, .drink)
        let at = ride.lastDrinkBreak
        let recovery = RideRecovery(id: UUID(), header: try ride.recoveryHeader(startedAt: Date()),
                                    state: ride.recoveryState, points: ride.points, fixes: [], revision: 1)
        ride = try recovery.restore().ride
        XCTAssertEqual(ride.lastDrinkBreak, at)
        ride.skip()
        XCTAssertEqual(ride.workoutCallout?.kind, .effort)
        ride.advance(seconds: 5, sample: steady)
        XCTAssertNil(ride.workoutCallout)
        ride.advance(seconds: 650, sample: steady)
        XCTAssertEqual(ride.lastDrinkBreak, at)
        ride.advance(seconds: 90, sample: steady)
        XCTAssertNotEqual(ride.lastDrinkBreak, at)
    }

    func testFreeRideAndTests() {
        let free = Ride(rider: rider, source: .bluetooth, mode: .free, freeERG: 120)
        XCTAssertNil(free.workoutCallout)
        var test = Ride(rider: rider, source: .bluetooth, mode: .twenty)
        test.advance(seconds: 1195, sample: steady)
        XCTAssertEqual(test.workoutCallout?.message, "Choose a pace you can hold for 20 min.")
        test.advance(seconds: 5, sample: steady)
        XCTAssertEqual(test.workoutCallout?.title, "Self-paced")
        XCTAssertNil(test.lastDrinkBreak)
        test.invalidateInterruptedTest()
        XCTAssertNil(test.workoutCallout)
        var ramp = Ride(rider: rider, source: .bluetooth, mode: .ramp)
        ramp.advance(seconds: 300, sample: steady)
        XCTAssertEqual(ramp.workoutCallout?.title, "Ramp step")
    }

    @MainActor func testPreferenceIsIndependentOfAudio() throws {
        let name = "openballern.WorkoutCalloutTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let alerts = RideAlerts(defaults: defaults)
        alerts.settings.enabled = false
        XCTAssertTrue(alerts.workoutCallouts)
        alerts.workoutCallouts = false
        alerts.settings.enabled = true
        XCTAssertFalse(RideAlerts(defaults: defaults).workoutCallouts)
    }
}
