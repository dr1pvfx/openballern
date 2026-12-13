import XCTest
@testable import OpenZwift

final class WorkoutTargetTests: XCTestCase {
    func testSwitchingUnitsPreservesPowerAndBlockIdentity() throws {
        let relative = Interval("Steady", 90, 85)
        XCTAssertFalse(relative.absolute)
        XCTAssertEqual(relative.powerLabel(ftp: 220), "85% · 187 W")
        let fixed = try XCTUnwrap(relative.converted(absolute: true, ftp: 220))
        XCTAssertEqual(fixed.id, relative.id)
        XCTAssertTrue(fixed.absolute)
        XCTAssertEqual(fixed.percent, 187)
        XCTAssertEqual(fixed.converted(absolute: false, ftp: 220), relative)
        XCTAssertEqual(relative.powerLabel(ftp: 275), "85% · 234 W")
        XCTAssertEqual(fixed.powerLabel(ftp: 275), "68% · 187 W")
    }

    func testBulkConversionRoundsOnlyEligibleFixedBlocksAndKeepsSavedOriginal() throws {
        let original = Workout(name: "Mixed", blocks: [
            .init("Easy", 120, 45),
            .init("Tempo", 180, 193, absolute: true),
            .init("FTP", 120, 240, absolute: true),
            .init("Sprint", 15, 700, absolute: true),
            .init("Easy", 20, 30, absolute: true)
        ])
        let saved = try JSONEncoder().encode(original)
        var draft = try JSONDecoder().decode(Workout.self, from: saved)
        let plan = FTPConversion(draft.blocks, ftp: 240)
        XCTAssertEqual(plan.converted, 2)
        XCTAssertEqual(plan.skipped, 2)
        XCTAssertEqual(plan.maxChange, 1)
        draft.blocks = plan.blocks
        XCTAssertTrue(draft.valid)
        XCTAssertEqual(draft.blocks.map(\.id), original.blocks.map(\.id))
        XCTAssertEqual(draft.blocks.map(\.percent), [45, 80, 100, 700, 30])
        XCTAssertEqual(draft.blocks.map(\.absolute), [false, false, false, true, true])
        XCTAssertEqual(draft.blocks.map { $0.watts(ftp: 300) }, [135, 240, 300, 700, 30])
        XCTAssertEqual(FTPConversion(draft.blocks, ftp: 240).converted, 0)
        XCTAssertEqual(try JSONDecoder().decode(Workout.self, from: saved), original)
        XCTAssertEqual(try JSONDecoder().decode(Workout.self, from: JSONEncoder().encode(draft)), draft)
    }

    func testConversionsRespectLimitsAndInvalidEdits() {
        let capped = Interval("Sprint", 15, 250)
        XCTAssertEqual(capped.converted(absolute: true, ftp: 600)?.percent, 800)
        XCTAssertEqual(capped.powerLabel(ftp: 600), "133% · 800 W")
        XCTAssertTrue(capped.isPowerLimited(ftp: 600))
        XCTAssertEqual(capped.powerLabel(ftp: 600, wattsOnly: true), "800 W")
        let high = Interval("Hard", 15, 800, absolute: true)
        XCTAssertEqual(high.converted(absolute: false, ftp: 600)?.watts(ftp: 600), 800)
        let nearLimit = Interval("Almost", 15, 799, absolute: true)
        XCTAssertEqual(nearLimit.converted(absolute: false, ftp: 586)?.watts(ftp: 586), 800)
        XCTAssertNil(high.converted(absolute: false, ftp: 200))
        XCTAssertNil(high.converted(absolute: false, ftp: 0))
        let low = Interval("Cruise", 30, 20)
        XCTAssertEqual(low.converted(absolute: true, ftp: 40)?.percent, 30)
        XCTAssertEqual(low.powerLabel(ftp: 40), "75% · 30 W")
        XCTAssertEqual(Interval("Time trial", 1200, 0).powerLabel(ftp: 220), "Self-paced")
        let invalid = Interval("Bad input", 20, Int.max, absolute: true)
        XCTAssertEqual(FTPConversion([invalid], ftp: 220).blocks, [invalid])
        XCTAssertEqual(invalid.powerLabel(ftp: 220), "–")
    }

    func testDemoUsesActiveFTPAndBiasWithoutChangingStoredTargets() {
        let plan = Workout(name: "Test", blocks: [.init("FTP", 60, 100), .init("Easy", 60, 170, absolute: true)])
        var ride = Ride(rider: Rider(ftp: 200), source: .demo, mode: .workout, workout: plan)
        XCTAssertEqual(ride.target, 200)
        ride.updatePreviewRider(Rider(ftp: 240))
        XCTAssertEqual(ride.target, 240)
        ride.advance(seconds: 2, sample: SensorSample())
        ride.shift(1)
        XCTAssertEqual(ride.target, 252)
        XCTAssertEqual(ride.current?.powerLabel(ftp: ride.rider.ftp, bias: ride.bias), "105% · 252 W")
        ride.advance(seconds: 2, sample: SensorSample())
        XCTAssertEqual(ride.points.compactMap(\.erg), [240, 240, 252, 252])
        ride.skip()
        XCTAssertEqual(ride.target, 179)
        XCTAssertEqual(ride.current?.powerLabel(ftp: ride.rider.ftp, bias: ride.bias), "75% · 179 W")
        XCTAssertEqual(ride.blocks, plan.blocks)
    }
}
