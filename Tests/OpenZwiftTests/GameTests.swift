import Foundation
import XCTest
@testable import OpenZwift

final class GameTests: XCTestCase {
    func testProfilesPreserveIdentityAndValidateInputs() throws {
        let riders = [Rider(name: "Éva", ftp: 235, weight: 67.5), Rider(name: "Éva")]
        XCTAssertNotEqual(riders[0].id, riders[1].id)
        let data = try JSONEncoder().encode(riders)
        XCTAssertEqual(try JSONDecoder().decode([Rider].self, from: data), riders)
        XCTAssertTrue(riders.allSatisfy(\.valid))
        XCTAssertTrue(Rider(ftp: 40, weight: 25).valid)
        XCTAssertTrue(Rider(ftp: 600, weight: 250).valid)
        XCTAssertFalse(Rider(name: " \n ").valid)
        XCTAssertFalse(Rider(name: String(repeating: "A", count: 31)).valid)
        XCTAssertFalse(Rider(ftp: 39).valid)
        XCTAssertFalse(Rider(ftp: 601).valid)
        XCTAssertFalse(Rider(weight: 24).valid)
        XCTAssertFalse(Rider(weight: .nan).valid)
    }

    func testSavedWorkoutAndTargets() throws {
        let relative = Interval("Build", 25, 75)
        let absolute = Interval("Hold", 30, 275, absolute: true)
        let workout = Workout(name: "Two steps", blocks: [relative, absolute])
        XCTAssertTrue(workout.valid)
        XCTAssertEqual(workout.duration, 55)
        XCTAssertEqual(try JSONDecoder().decode(Workout.self, from: JSONEncoder().encode(workout)), workout)
        XCTAssertEqual(relative.watts(ftp: 230), 173)
        XCTAssertEqual(relative.watts(ftp: 200, bias: 10), 165)
        XCTAssertEqual(absolute.watts(ftp: 200), 275)
        XCTAssertEqual(absolute.watts(ftp: 450, bias: -20), 220)
        XCTAssertEqual(Interval("Over", 15, 250).watts(ftp: 600), 800)
        XCTAssertEqual(Interval("Rest", 15, 20).watts(ftp: 40), 30)
        XCTAssertTrue(Workout.presets.allSatisfy(\.valid))
        XCTAssertFalse(Workout(name: "Empty", blocks: []).valid)
        XCTAssertFalse(Workout(name: "Too many", blocks: Array(repeating: relative, count: 101)).valid)
        XCTAssertFalse(Interval(" ", 30, 50).valid)
        XCTAssertFalse(Interval("Short", 4, 50).valid)
        XCTAssertFalse(Interval("Long", 10801, 50).valid)
        XCTAssertFalse(Interval("Percent", 10, 251).valid)
        XCTAssertFalse(Interval("Watts", 10, 801, absolute: true).valid)
    }

    func testClockAndOneSamplePerSecond() {
        XCTAssertEqual(durationText(-5), "00:00")
        XCTAssertEqual(durationText(3599), "59:59")
        XCTAssertEqual(durationText(3600), "1:00:00")
        XCTAssertEqual(durationText(7384), "2:03:04")
        let rider = Rider()
        var ride = Ride(rider: rider, source: .bluetooth, mode: .free)
        let sample = SensorSample(watts: 200, rpm: 83, bpm: 142)
        for _ in 0..<300 { ride.advance(seconds: 1.0 / 60, sample: sample) }
        XCTAssertEqual(ride.elapsed, 5, accuracy: 1e-8)
        XCTAssertEqual(ride.points.map(\.second), [1, 2, 3, 4, 5])
        XCTAssertEqual(ride.points.last?.cadence, 83)
        XCTAssertEqual(ride.points.last?.heart, 142)
        XCTAssertEqual(ride.points.last?.gear, 12)
        XCTAssertNil(ride.points.last?.erg)
        XCTAssertGreaterThan(ride.distance, 0)
        XCTAssertEqual(ride.summary.kilojoules, 1)
        XCTAssertEqual(ride.summary.riderID, rider.id)
        ride.advance(seconds: 5, sample: SensorSample(watts: 400))
        XCTAssertEqual(ride.summary.kilojoules, 3)
        XCTAssertEqual(ride.summary.average, 300)
        XCTAssertEqual(ride.summary.peak, 400)
        XCTAssertEqual(ride.summary.duration, 10)
        XCTAssertNil(ride.points.last?.heart)
        XCTAssertNil(ride.points.last?.cadence)
    }

    func testFreeRideControls() {
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        for _ in 0..<25 { ride.shift(-1) }
        XCTAssertEqual(ride.gear, 1)
        for _ in 0..<25 { ride.shift(1) }
        XCTAssertEqual(ride.gear, 24)
        XCTAssertNil(ride.target)
        ride.advance(seconds: 1, sample: SensorSample(watts: -100))
        XCTAssertEqual(ride.watts, 0)
        ride.advance(seconds: 1, sample: SensorSample(watts: 8000))
        XCTAssertEqual(ride.watts, 4000)
    }

    func testWorkoutLimitsAndPreciseBoundaries() {
        let workout = Workout(name: "Short", blocks: [.init("Base", 5, 50), .init("Build", 5, 80)])
        var ride = Ride(rider: Rider(ftp: 200), source: .bluetooth, mode: .workout, workout: workout)
        let sample = SensorSample(watts: 150)
        for _ in 0..<10 { ride.shift(1) }
        XCTAssertEqual(ride.target, 130)
        for _ in 0..<20 { ride.shift(-1) }
        XCTAssertEqual(ride.target, 70)
        XCTAssertEqual(ride.gear, 12)
        ride.advance(seconds: 4.99, sample: sample)
        XCTAssertEqual(ride.index, 0)
        ride.advance(seconds: 0.01, sample: sample)
        XCTAssertEqual(ride.index, 1)
        XCTAssertEqual(ride.points.last?.erg, 70)
        XCTAssertNil(ride.points.last?.gear)
        XCTAssertEqual(ride.target, 112)
        ride.advance(seconds: 10, sample: sample)
        XCTAssertFalse(ride.finished)
        XCTAssertEqual(ride.mode, .free)
        XCTAssertNil(ride.target)
        XCTAssertEqual(ride.elapsed, 15)
        XCTAssertEqual(ride.points.count, 15)
        XCTAssertEqual(ride.points[9].erg, 112)
        XCTAssertNil(ride.points[10].erg)
        XCTAssertEqual(ride.points[10].gear, 1)
    }

    func testSkipPreservesFractionalStartOfNextInterval() {
        let workout = Workout(name: "Skip", blocks: [.init("A", 5, 50), .init("B", 5, 80), .init("C", 5, 75)])
        var ride = Ride(rider: Rider(), source: .demo, mode: .workout, workout: workout)
        ride.advance(seconds: 2.34, sample: SensorSample())
        ride.skip()
        XCTAssertEqual(ride.index, 1)
        XCTAssertEqual(ride.blockElapsed, 0)
        ride.advance(seconds: 12, sample: SensorSample())
        XCTAssertTrue(ride.finished)
        XCTAssertEqual(ride.elapsed, 12.34, accuracy: 1e-8)
        XCTAssertEqual(ride.points.count, 12)
    }

    func testRampUsesBestRollingMinuteWithoutWarmup() {
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .ramp)
        ride.advance(seconds: 300, sample: SensorSample(watts: 500))
        XCTAssertTrue(ride.inTest)
        let target = ride.target
        ride.skip()
        ride.shift(1)
        XCTAssertEqual(ride.index, 1)
        XCTAssertEqual(ride.target, target)
        ride.advance(seconds: 59, sample: SensorSample(watts: 200))
        XCTAssertNil(ride.estimate)
        ride.advance(seconds: 1, sample: SensorSample(watts: 200))
        XCTAssertEqual(ride.estimate, 150)
        // The best minute straddles the boundary between two ramp blocks.
        ride.advance(seconds: 30, sample: SensorSample(watts: 200))
        ride.advance(seconds: 60, sample: SensorSample(watts: 320))
        ride.advance(seconds: 90, sample: SensorSample(watts: 100))
        XCTAssertEqual(ride.summary.ftp, 240)
        ride.invalidateInterruptedTest()
        XCTAssertNil(ride.estimate)
    }

    func testTwentyMinuteEffortRequiresFullSampleWindow() {
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .twenty)
        ride.advance(seconds: 1200, sample: SensorSample(watts: 350))
        XCTAssertTrue(ride.inTest)
        XCTAssertNil(ride.target)
        let gear = ride.gear
        ride.shift(1)
        XCTAssertEqual(ride.gear, gear + 1)
        ride.advance(seconds: 600, sample: SensorSample(watts: 220))
        ride.advance(seconds: 599, sample: SensorSample(watts: 300))
        XCTAssertNil(ride.estimate)
        var interrupted = ride
        interrupted.invalidateInterruptedTest()
        interrupted.advance(seconds: 1, sample: SensorSample(watts: 300))
        XCTAssertNil(interrupted.estimate)
        ride.advance(seconds: 1, sample: SensorSample(watts: 300))
        XCTAssertFalse(ride.inTest)
        XCTAssertNotNil(ride.target)
        XCTAssertEqual(ride.estimate, 247)
        ride.advance(seconds: 300, sample: SensorSample(watts: 50))
        XCTAssertTrue(ride.finished)
        XCTAssertEqual(ride.summary.ftp, 247)
    }

    func testOnlyBluetoothCanProduceFTPResults() {
        for input in [RideInput.demo] {
            var ride = Ride(rider: Rider(), source: input, mode: .ramp)
            ride.advance(seconds: 360, sample: SensorSample(watts: 200))
            XCTAssertNil(ride.estimate)
        }
    }
}

final class FITFeedTests: XCTestCase {
    // All fixtures are synthetic. FIT file lengths stay zero while being written.
    private let header = Data([14, 0x20, 0, 0, 0, 0, 0, 0, 46, 70, 73, 84, 0, 0])
    private let definition = Data([0x40, 0, 0, 20, 0, 3, 7, 2, 0x84, 4, 1, 2, 3, 1, 2])
    private let sample = Data([0, 44, 1, 89, 158])
    private let expected = SensorSample(watts: 300, rpm: 89, bpm: 158)

    func testIncrementalDefinitionAndPartialRecords() {
        let file = header + definition + sample
        var reader = FITReader()
        for end in 0..<file.count {
            reader.read(file.prefix(end))
            XCTAssertNil(reader.latest)
            XCTAssertEqual(reader.recordCount, 0)
        }
        reader.read(file)
        XCTAssertEqual(reader.latest, expected)
        XCTAssertEqual(reader.offset, file.count)
        reader.read(file)
        reader.read(file + sample.dropLast())
        XCTAssertEqual(reader.recordCount, 1)
        XCTAssertEqual(reader.offset, file.count)
        reader.read(file + Data([0, 255, 255, 255, 255]))
        XCTAssertEqual(reader.recordCount, 2)
        XCTAssertEqual(reader.latest, SensorSample())
    }

    func testBigEndianCompressedTimestampAndDeveloperField() {
        var reader = FITReader()
        var data = header
        // Unknown global message 19, local 0, with one two-byte field.
        data += Data([0x40, 0, 0, 19, 0, 1, 3, 2, 0x84, 0, 10, 20])
        // Big-endian record, local 1, with an additional developer field.
        data += Data([0x61, 0, 1, 0, 20, 4, 253, 4, 0x86, 4, 1, 2, 3, 1, 2, 7, 2, 0x84, 1, 3, 1, 0])
        data += Data([1, 0, 0, 0, 1, 89, 158, 1, 44, 42])
        reader.read(data)
        XCTAssertEqual(reader.latest, expected)
        XCTAssertEqual(reader.recordCount, 1)
        data += Data([0xa7, 77, 145, 1, 64, 42])
        reader.read(data)
        XCTAssertEqual(reader.latest, SensorSample(watts: 320, rpm: 77, bpm: 145))
        XCTAssertEqual(reader.recordCount, 2)
        XCTAssertEqual(reader.offset, data.count)
    }

    func testCorruptInputAndDeclaredEnd() {
        for bytes in [Data(repeating: 0xff, count: 100), header + sample,
                      header + Data([0x40, 0, 0, 20, 0, 255]),
                      header + Data([0x60, 0, 0, 20, 0, 0, 1])] {
            var reader = FITReader()
            reader.read(bytes)
            XCTAssertNil(reader.latest)
            XCTAssertEqual(reader.recordCount, 0)
            XCTAssertLessThanOrEqual(reader.offset, bytes.count)
        }
        var file = header + definition + sample + sample
        file[4] = UInt8(definition.count + sample.count)
        var reader = FITReader()
        reader.read(file)
        XCTAssertEqual(reader.latest, expected)
        XCTAssertEqual(reader.recordCount, 1)
        XCTAssertEqual(reader.offset, file.count - sample.count)
    }

}

final class SpinUpTests: XCTestCase {
    func testFreshDistinctCadenceAfterAcknowledgedMinimum() {
        var gate = SpinUp()
        func easy(_ now: Double, _ packet: Double, _ rpm: Int?, ack: Bool = true) -> Bool {
            gate.update(now: now, cadenceAt: packet, acknowledged: ack, power: 500, rpm: rpm)
        }
        for t in 0...8 { XCTAssertTrue(easy(Double(t), Double(t), 80, ack: false)) }
        XCTAssertTrue(easy(9, 9, 60))
        XCTAssertTrue(easy(11, 9, 60))
        XCTAssertTrue(easy(12, 9, 60))
        XCTAssertTrue(easy(13, 13, nil))
        XCTAssertTrue(easy(14, 14, 80))
        XCTAssertTrue(easy(15, 15, 80))
        XCTAssertFalse(easy(16, 16, 80))
        XCTAssertFalse(easy(17, 17, 50, ack: false))
        XCTAssertTrue(easy(18, 18, 25))
        XCTAssertTrue(easy(19, 19, 80))
        XCTAssertTrue(easy(20, 20, 80))
        XCTAssertFalse(easy(21, 21, 80))
        XCTAssertTrue(easy(24, 21, 80))
    }
}
