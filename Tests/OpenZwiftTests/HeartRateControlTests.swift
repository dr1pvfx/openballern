import XCTest
@testable import OpenZwift

final class HeartRateControlTests: XCTestCase {
    private func session() throws -> TrainingSession {
        try XCTUnwrap(WorkoutLibrary.sessions.first { $0.heartPercent == 79 })
    }

    func testFeedbackUsesFreshWindowsAndStaysInsideLimits() {
        var control = HeartRateControl()
        func sample(_ heart: Int?, _ count: Int, pedalling: Bool = true) {
            for _ in 0..<count {
                control.sample(bpm: heart, goal: 140, ftp: 250, pedalling: pedalling)
            }
        }
        sample(120, 59)
        XCTAssertEqual(control.offset, 0)
        sample(120, 1)
        XCTAssertEqual(control.offset, 5)
        sample(137, 30)
        XCTAssertEqual(control.offset, 5)
        sample(120, 300)
        XCTAssertEqual(control.offset, 25)
        sample(nil, 1)
        XCTAssertEqual(control.offset, 0)
        sample(120, 59)
        sample(120, 1, pedalling: false)
        sample(20, 90)
        XCTAssertEqual(control.offset, 0)
        sample(155, 300)
        XCTAssertEqual(control.offset, -25)
        sample(nil, 10)
        XCTAssertEqual(control.offset, -25)
        sample(110, 59)
        XCTAssertEqual(control.offset, -25)
        sample(110, 1)
        XCTAssertEqual(control.offset, -20)
    }

    func testTargetRecordingBiasAndRecovery() throws {
        let item = try session()
        let rider = Rider(ftp: 200, cyclingThresholdHR: 170)
        var ride = Ride(rider: rider, source: .bluetooth, mode: .workout, workout: item.workout)
        let high = SensorSample(watts: 140, rpm: 85, bpm: 155)
        XCTAssertNil(ride.heartGoal)
        ride.advance(seconds: 480, sample: high)
        XCTAssertEqual(ride.heartGoal, 134)
        XCTAssertEqual(ride.target, 136)
        ride.advance(seconds: 61, sample: high)
        XCTAssertEqual(ride.target, 132)
        XCTAssertEqual(ride.points.last?.erg, 132)
        XCTAssertEqual(ride.intervalPowerLabel(try XCTUnwrap(ride.current)), "132 W")
        let backup = RideRecovery(id: UUID(), header: try ride.recoveryHeader(startedAt: Date()),
                                  state: ride.recoveryState, points: ride.points, fixes: [], revision: 1)
        var resumed = try backup.restore().ride
        XCTAssertEqual(resumed.target, 132)
        resumed.advance(seconds: 2, sample: SensorSample(watts: 130, rpm: 85))
        XCTAssertEqual(resumed.target, 132)
        XCTAssertEqual(resumed.pulseStatus, "Waiting for HR")
        resumed.shift(-1)
        XCTAssertEqual(resumed.target, 125)
        resumed.skip()
        XCTAssertNil(resumed.heartGoal)
        XCTAssertEqual(resumed.target, 86)
    }

    func testNoThresholdOrCopiedProfileUsesOnlyPower() throws {
        let session = try session()
        for (rider, workout) in [(Rider(), session.workout),
                                (Rider(cyclingThresholdHR: 160), Workout(name: "Copy", blocks: session.workout.blocks))] {
            var ride = Ride(rider: rider, source: .bluetooth, mode: .workout, workout: workout)
            ride.advance(seconds: 600, sample: .init(watts: 100, rpm: 85, bpm: 160))
            XCTAssertNil(ride.heartGoal)
            XCTAssertEqual(ride.target, 150)
        }
    }
}
