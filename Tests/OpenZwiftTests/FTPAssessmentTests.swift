import XCTest
@testable import OpenZwift

final class FTPAssessmentTests: XCTestCase {
    func testAllPresetsHonorFTPAtEveryBoundaryAndPreviewMatches() {
        for plan in Workout.presets {
            XCTAssertTrue(plan.valid)
            XCTAssertTrue(plan.blocks.allSatisfy { !$0.absolute })
            for ftp in [150, 260] {
                var ride = Ride(rider: Rider(ftp: ftp), source: .demo, mode: .workout, workout: plan)
                for block in plan.blocks {
                    let expected = Int((Double(block.percent * ftp) / 100).rounded())
                    XCTAssertEqual(ride.target, expected)
                    ride.skip()
                }
                XCTAssertTrue(ride.finished)
                XCTAssertTrue(plan.targetSummary(ftp: ftp).contains("Scales with FTP"))
            }
        }
        XCTAssertEqual(Workout.threshold.targetSummary(ftp: 240), "108–240 W  ·  Scales with FTP")
    }

    private func testRide(ftp: Int = 220, protocol choice: RampProtocol = .standard) -> Ride {
        var ride = Ride(rider: Rider(ftp: ftp), source: .bluetooth, mode: .ramp, ramp: choice)
        ride.advance(seconds: 300, sample: .init(watts: 600, rpm: 90))
        return ride
    }

    func testStandardAndLiteDoNotNeedAPriorFTP() {
        for choice in RampProtocol.allCases {
            let plan = Mode.ramp.plan(.sweetSpot, ramp: choice)
            let step = choice == .standard ? 20 : 10
            XCTAssertTrue(plan.allSatisfy { $0.absolute && $0.valid })
            XCTAssertEqual(plan.first?.seconds, 300)
            XCTAssertTrue(plan.dropFirst().allSatisfy { $0.seconds == 60 })
            XCTAssertEqual(plan.map { $0.watts(ftp: 40) }, (4...40).map { $0 * step })
            XCTAssertEqual(plan.map { $0.watts(ftp: 600) }, (4...40).map { $0 * step })
            var ride = testRide(ftp: 40, protocol: choice)
            XCTAssertEqual(ride.target, 5 * step)
            XCTAssertNil(ride.estimate)
            ride.shift(1)
            ride.skip()
            XCTAssertEqual(ride.target, 5 * step)
            ride.advance(seconds: 60, sample: .init(watts: 240))
            XCTAssertEqual(ride.target, 6 * step)
            XCTAssertEqual(ride.estimate, 180)
            XCTAssertEqual(ride.points.last?.erg, 5 * step)
            XCTAssertTrue(ride.ftpResultNote.contains("240 W"))
        }
    }

    func testPeakWindowUsesActualDurationAndMayEndBetweenSeconds() {
        var ride = testRide()
        ride.advance(seconds: 7.5, sample: .init(watts: 40))
        ride.advance(seconds: 30, sample: .init(watts: 200))
        ride.advance(seconds: 22.49, sample: .init(watts: 400))
        XCTAssertNil(ride.estimate)
        ride.advance(seconds: 7.51, sample: .init(watts: 400))
        XCTAssertEqual(ride.estimate, 225)
        ride.advance(seconds: 90, sample: .init(watts: 0))
        XCTAssertEqual(ride.estimate, 225)
    }

    func testRollingWindowAgainstBruteForceReference() {
        var assessment = FTPAssessment()
        var watts: [Int] = []
        var expected = 0
        for i in 0..<2400 {
            let power = 90 + (i * 73 + i / 7) % 310
            watts.append(power)
            assessment.measure(.ramp, power: power, duration: 0.25)
            if i < 239 {
                XCTAssertNil(assessment.estimate(.ramp))
            } else {
                expected = max(expected, watts.suffix(240).reduce(0, +))
                XCTAssertEqual(assessment.estimate(.ramp), Int((Double(expected) * 0.75 / 240).rounded()))
            }
        }
    }

    func testMissingPowerCannotCountAsStallingOrYieldAnEstimate() {
        var ride = testRide()
        let stall = SensorSample(watts: 0, rpm: 0)
        XCTAssertFalse(ride.shouldFinishRamp(sample: stall, now: 10, cadenceAt: 10, powerAt: 10))
        ride.advance(seconds: 90, sample: .init(watts: 320))
        XCTAssertTrue(ride.shouldFinishRamp(sample: stall, now: 10, cadenceAt: 10, powerAt: 10))
        XCTAssertFalse(ride.shouldFinishRamp(sample: .init(rpm: 0), now: 10, cadenceAt: 10, powerAt: 10))
        XCTAssertFalse(ride.shouldFinishRamp(sample: .init(watts: 0), now: 10, cadenceAt: 10, powerAt: 10))
        XCTAssertFalse(ride.shouldFinishRamp(sample: stall, now: 10, cadenceAt: 7, powerAt: 10))
        XCTAssertFalse(ride.shouldFinishRamp(sample: stall, now: 10, cadenceAt: 10, powerAt: 7))
        ride.advance(seconds: 0.1, sample: .init(rpm: 0))
        ride.advance(seconds: 120, sample: .init(watts: 400))
        XCTAssertNil(ride.summary.ftp)
        XCTAssertTrue(ride.ftpResultNote.contains("interrupted"))
    }

    func testRejectOutOfRangeAndWeightMeasuredTwentyMinutesByTime() {
        var ramp = FTPAssessment()
        ramp.measure(.ramp, power: 1000, duration: 60)
        XCTAssertNil(ramp.estimate(.ramp))
        var twenty = FTPAssessment()
        for _ in 0..<1200 {
            twenty.measure(.twenty, power: 200, duration: 0.75)
            twenty.measure(.twenty, power: 360, duration: 0.25)
        }
        XCTAssertEqual(twenty.estimate(.twenty), 228)
        XCTAssertTrue(twenty.note(.twenty).contains("240 W"))
    }

    @MainActor
    func testAcceptTestUpdatesOnlyActiveRiderAndNextWorkout() async throws {
        var library = Library()
        library.riders.append(Rider(name: "Other", ftp: 175))
        let game = Game(previewOnly: true, previewLibrary: library)
        let original = library.rider
        var ride = Ride(rider: original, source: .bluetooth, mode: .ramp)
        ride.advance(seconds: 300, sample: .init(watts: 100))
        ride.advance(seconds: 150, sample: .init(watts: 320))
        game.showPreviewRide(ride)
        XCTAssertFalse(game.applyFTP())
        game.finish()
        XCTAssertEqual(game.result?.ftp, 240)
        XCTAssertEqual(game.library.rider.ftp, 220)
        XCTAssertTrue(game.applyFTP())
        XCTAssertEqual(game.library.rider.ftp, 240)
        XCTAssertEqual(game.ride.rider.ftp, 220)
        XCTAssertEqual(game.library.riders[1].ftp, 175)
        let encoded = try JSONEncoder().encode(game.library)
        XCTAssertEqual(try JSONDecoder().decode(Library.self, from: encoded).rider.ftp, 240)
        game.changeRide()
        game.mode = .workout
        game.selected = .sweetSpot
        game.start()
        XCTAssertEqual(game.ride.target, 132)
        XCTAssertTrue(game.setFTP(300, for: original.id))
        XCTAssertEqual(game.ride.target, 132)
        game.finish()
        game.changeRide()
        game.start()
        XCTAssertEqual(game.ride.target, 165)
    }

    @MainActor
    func testProfilesRejectUnrelatedOrInvalidResults() async {
        let game = Game(previewOnly: true)
        let active = game.library.active
        for watts in [-1, 0, 39, 601, Int.max] { XCTAssertFalse(game.setFTP(watts, for: active)) }
        XCTAssertFalse(game.setFTP(240, for: UUID()))
        var someoneElse = testRide()
        someoneElse.advance(seconds: 60, sample: .init(watts: 300))
        game.showPreviewRide(someoneElse)
        game.finish()
        XCTAssertFalse(game.applyFTP())
        XCTAssertEqual(game.library.rider.ftp, 220)
        XCTAssertEqual(game.library.active, active)
    }

    @MainActor
    func testFreeRideTargetAndProfileChangesAreIsolated() async {
        let game = Game(previewOnly: true)
        XCTAssertFalse(game.canToggleFreeERG)
        game.startFreeERG = true
        game.freeERGStartWatts = 300
        game.saveRider(Rider(name: "Other", ftp: 250))
        XCTAssertFalse(game.startFreeERG)
        XCTAssertEqual(game.freeERGStartWatts, 150)
        game.startFreeERG = true
        game.freeERGStartWatts = 180
        game.start()
        XCTAssertEqual(game.ride.target, 180)
        game.shift(1)
        XCTAssertEqual(game.ride.target, 185)
        game.advancePreview(seconds: 1)
        XCTAssertEqual(game.ride.points.last?.erg, 185)
        XCTAssertNil(game.ride.points.last?.gear)
        game.toggleFreeERG()
        XCTAssertNil(game.ride.target)
        game.advancePreview(seconds: 1)
        XCTAssertNil(game.ride.points.last?.erg)
        XCTAssertNotNil(game.ride.points.last?.gear)
        game.toggleFreeERG()
        XCTAssertEqual(game.ride.target, 185)
        XCTAssertEqual(game.ride.elapsed, 2)
        game.pause()
        game.toggleFreeERG()
        XCTAssertEqual(game.ride.target, 185)
        game.finish()
        XCTAssertFalse(game.canToggleFreeERG)
        game.changeRide()
        game.start()
        XCTAssertNil(game.ride.target)
    }

    func testERGIsBoundedAndManualShiftingReturnsToEasyGear() {
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        ride.gear = 22
        ride.toggleFreeERG()
        for _ in 0..<200 { ride.shift(-1) }
        XCTAssertEqual(ride.target, 30)
        for _ in 0..<200 { ride.shift(1) }
        XCTAssertEqual(ride.target, 800)
        XCTAssertEqual(ride.bias, 0)
        ride.toggleFreeERG()
        XCTAssertNil(ride.target)
        XCTAssertEqual(ride.gear, 1)
        for mode in [Mode.twenty, .workout, .ramp] {
            var other = Ride(rider: Rider(), source: .bluetooth, mode: mode, freeERG: 400)
            let original = other.target
            other.toggleFreeERG()
            XCTAssertEqual(other.target, original)
            XCTAssertFalse(other.freeERGEnabled)
        }
    }
}
