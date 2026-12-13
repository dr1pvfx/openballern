import XCTest
@testable import OpenZwift

final class PedalClockTests: XCTestCase {
    func testFractionalSensorRatesPreserveWholeRPMTrainingData() throws {
        let half = try XCTUnwrap(BikeSample.indoorReading(Data([0x45, 0, 181, 0, 222, 0])))
        XCTAssertEqual(half.sample.cadence, 91)
        XCTAssertEqual(half.animationRPM, 90.5)
        XCTAssertEqual(BikeSample.indoorReading(Data([5, 0, 0, 0]))?.animationRPM, 0)
        XCTAssertNil(BikeSample.indoorReading(Data([5, 0, 255, 255]))?.animationRPM)
        XCTAssertNil(BikeSample.indoorReading(Data([0x41, 0, 200, 0]))?.animationRPM)

        for power in [true, false] {
            var crank = CrankCounter()
            let prefix: [UInt8] = power ? [0x20, 0, 150, 0] : [2]
            // Both the revolution and event-time counters roll over.
            let first = Data(prefix + [255, 255, 0xb0, 0xfe])
            let next = Data(prefix + [0, 0, 0x6c, 1])
            XCTAssertNil(BikeSample.cyclingReading(first, isPower: power, crank: &crank)?.animationRPM)
            let reading = try XCTUnwrap(BikeSample.cyclingReading(next, isPower: power, crank: &crank))
            XCTAssertEqual(reading.sample.cadence, 88)
            XCTAssertEqual(try XCTUnwrap(reading.animationRPM), 60 * 1024 / 700, accuracy: 1e-12)
            XCTAssertNil(BikeSample.cyclingReading(next, isPower: power, crank: &crank)?.animationRPM)
        }
    }

    func testRateChangesAndCoastingTakeEffectAtPacketTime() {
        var clock = PedalClock()
        clock.update(now: 0, rpm: 60, sampledAt: 0, moving: true)
        clock.update(now: 0.1, rpm: 120, sampledAt: 0.065, moving: true)
        XCTAssertEqual(clock.rpm, 120)
        XCTAssertEqual(clock.phase, (0.065 + 2 * 0.035) * 2 * .pi, accuracy: 1e-12)
        clock.update(now: 0.2, rpm: 0, sampledAt: 0.145, moving: true)
        XCTAssertEqual(clock.rpm, 0)
        let stopped = clock.phase
        XCTAssertEqual(stopped, (0.065 + 2 * 0.08) * 2 * .pi, accuracy: 1e-12)
        clock.update(now: 0.3, rpm: 0, sampledAt: 0.145, moving: true)
        XCTAssertEqual(clock.phase, stopped)
        clock.update(now: 0.4, rpm: 90, sampledAt: 0.38, moving: true)
        XCTAssertEqual(clock.phase, stopped + 0.02 * 3 * .pi, accuracy: 1e-12)
    }

    func testFrameRateIndependentWithFractionalCadence() {
        let expected = (0.303 * 80.5 + 0.608 * 119 + 0.757 * 91.5) * .pi / 30
        for hz in [10, 30, 60, 144] {
            var clock = PedalClock()
            for frame in 0...(2 * hz) {
                let t = Double(frame) / Double(hz)
                let packet: (at: Double, rpm: Double)
                if t < 0.303 { packet = (0, 80.5) }
                else if t < 0.911 { packet = (0.303, 119) }
                else if t < 1.243 { packet = (0.911, 0) }
                else { packet = (1.243, 91.5) }
                clock.update(now: t, rpm: packet.rpm, sampledAt: packet.at, moving: true)
            }
            XCTAssertEqual(clock.phase, expected.truncatingRemainder(dividingBy: 2 * .pi), accuracy: 1e-11)
        }
    }

    func testPhaseStaysPreciseOverLongRide() {
        var clock = PedalClock()
        for frame in 0...(601 * 60) {
            let t = 250_000 + Double(frame) / 60
            clock.update(now: t, rpm: 89.5, sampledAt: floor(t), moving: true)
        }
        let expected = (601 * 89.5 * Double.pi / 30).truncatingRemainder(dividingBy: 2 * .pi)
        XCTAssertEqual(clock.phase, expected, accuracy: 1e-9)
    }

    func testStalePacketStopsAtExpiryAndNoCatchUpAfterGap() {
        var clock = PedalClock()
        for frame in 0...21 {
            clock.update(now: Double(frame) / 10, rpm: 60, sampledAt: 0, moving: true)
        }
        clock.update(now: 2.25, rpm: 60, sampledAt: 0, moving: true)
        XCTAssertEqual(clock.rpm, 0)
        XCTAssertEqual(clock.phase, 0.2 * 2 * .pi, accuracy: 1e-12)
        let held = clock.phase
        clock.update(now: 2.3, rpm: 90, sampledAt: 2.3, moving: true)
        XCTAssertEqual(clock.phase, held)
        clock.update(now: 20, rpm: 90, sampledAt: 19.9, moving: true)
        XCTAssertEqual(clock.phase, held)
        clock.update(now: 20.1, rpm: 90, sampledAt: 19.9, moving: true)
        XCTAssertEqual(clock.phase, held + 0.3 * .pi, accuracy: 1e-12)
    }

    func testPauseOrMissingInputFreezesUntilResumed() {
        var clock = PedalClock()
        clock.update(now: 0, rpm: 60, sampledAt: 0, moving: true)
        clock.update(now: 0.1, rpm: 60, sampledAt: 0, moving: true)
        let held = clock.phase
        clock.update(now: 0.15, rpm: 60, sampledAt: 0, moving: false)
        XCTAssertEqual(clock.rpm, 0)
        clock.update(now: 0.2, rpm: 60, sampledAt: 0, moving: true)
        XCTAssertEqual(clock.phase, held)
        clock.update(now: 0.25, rpm: nil, sampledAt: 0, moving: true)
        XCTAssertEqual(clock.rpm, 0)
        clock.update(now: 0.3, rpm: 60, sampledAt: 0.3, moving: true)
        XCTAssertEqual(clock.phase, held)
        clock.update(now: 0.4, rpm: 60, sampledAt: 0.3, moving: true)
        XCTAssertEqual(clock.phase, held + 0.2 * .pi, accuracy: 1e-12)
    }
}
