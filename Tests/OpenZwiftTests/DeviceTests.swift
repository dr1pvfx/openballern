import Foundation
import XCTest
@testable import OpenZwift

final class DeviceTests: XCTestCase {
    func testHeartFormatsAndContact() {
        XCTAssertEqual(BikeSample.heart(Data([0x16, 144, 0x9a, 1])), 144)
        XCTAssertEqual(BikeSample.heart(Data([1, 0, 1])), 256)
        XCTAssertNil(BikeSample.heart(Data([0x04, 130])))
        XCTAssertNil(BikeSample.heart(Data([1, 144])))
        XCTAssertNil(BikeSample.heart(Data()))
    }

    func testIndoorBikeOptionalFieldsAndSplitPackets() {
        let standard = Data([0x44, 0, 0xb8, 0x0b, 178, 0, 0x01, 1])
        XCTAssertEqual(BikeSample.indoorBike(standard),
                       BikeSample(watts: 257, cadence: 89, speedKPH: 30))
        // Average values, distance, resistance and energy separate each
        // live field. Speed is in 0.01 km/h, cadence in 0.5 rpm.
        let data = Data([0xfe, 0x03, 0xb8, 0x0b, 1, 2, 181, 0, 3, 4,
                         5, 6, 7, 8, 9, 0x25, 1, 10, 11, 12, 13, 14, 15, 16, 143])
        XCTAssertEqual(BikeSample.indoorBike(data),
                       BikeSample(watts: 293, cadence: 91, speedKPH: 30, heartRate: 143))
        XCTAssertEqual(BikeSample.indoorBike(Data([0x41, 0x00, 0xfe, 0xff])), BikeSample(watts: 0))
        XCTAssertEqual(BikeSample.indoorBike(Data([0x45, 0, 160, 0, 222, 0])), BikeSample(watts: 222, cadence: 80))
        XCTAssertNil(BikeSample.indoorBike(Data([0, 0, 255])))
        for length in 0..<data.count {
            XCTAssertNil(BikeSample.indoorBike(data.prefix(length))?.heartRate)
        }
    }

    func testCrankRolloverAndCyclingPower() {
        var crank = CrankCounter()
        let p = Data([0x35, 0, 150, 0, 11, 15, 6, 1, 2, 3, 4, 5, 6, 255, 255, 0, 254])
        XCTAssertEqual(BikeSample.cycling(p, isPower: true, crank: &crank), BikeSample(watts: 150))
        let next = Data([0x20, 0, 200, 0, 0, 0, 0, 2])
        XCTAssertEqual(BikeSample.cycling(next, isPower: true, crank: &crank), BikeSample(watts: 200, cadence: 60))
        XCTAssertNil(BikeSample.cycling(next, isPower: true, crank: &crank)?.cadence)
        var csc = CrankCounter()
        XCTAssertNil(BikeSample.cycling(Data([2, 2, 0, 0, 0]), isPower: false, crank: &csc)?.cadence)
        let both = Data([3, 0, 0, 0, 0, 0, 0, 5, 0, 0, 8])
        XCTAssertEqual(BikeSample.cycling(both, isPower: false, crank: &csc)?.cadence, 90)
    }

    func testControlPacketLayoutAndAllVirtualGears() {
        typealias Command = TrainerControl.Command
        typealias Target = TrainerControl.Target
        XCTAssertEqual(Command.set(.erg(300)).packet, Data([5, 44, 1]))
        XCTAssertEqual(Command.set(.simulation(-250)).packet, Data([17, 0, 0, 6, 255, 40, 20]))
        XCTAssertEqual(Command.stop.packet, Data([8, 1]))
        XCTAssertEqual(Command.pause.packet, Data([8, 2]))
        XCTAssertEqual(Command.start.packet, Data([7]))
        XCTAssertEqual(Command.request.packet, Data([0]))
        XCTAssertEqual(Command.reset.packet, Data([1]))
        XCTAssertEqual(Target.road(gradePercent: 0, gear: 12), .simulation(90))
        XCTAssertEqual(Target.road(gradePercent: -100, gear: -1), .simulation(-400))
        XCTAssertEqual(Target.road(gradePercent: 100, gear: 100), .simulation(1400))
        for slope in [-3.0, 0, 3.0] {
            var previous = Int.min
            for gear in 1...24 {
                guard case .simulation(let load) = Target.road(gradePercent: slope, gear: gear)
                else { return XCTFail("Expected simulation") }
                XCTAssertGreaterThan(load, previous)
                previous = load
            }
        }
    }

    func testLowestGearAlwaysUnloads() {
        for slope in [-9.0, 0, 5, 12] {
            for factor in [0.65, 1, 1.25] {
                XCTAssertEqual(TrainerControl.Target.road(gradePercent: slope, gear: 1, strength: factor), .easy)
            }
        }
        XCTAssertEqual(TrainerControl.Command.set(.easy).packet, Data([17,0,0,112,254,0,0]))
        guard case .simulation(let load) = TrainerControl.Target.road(gradePercent: 0, gear: 24) else { return XCTFail() }
        XCTAssertGreaterThan(load, 1100)
        XCTAssertLessThanOrEqual(load, 1200)
    }

    private func ready() -> TrainerControl {
        var c = TrainerControl()
        c.request()
        XCTAssertEqual(c.next(now: 0, powerFresh: true), .request)
        c.indication(Data([0x80, 0, 1]))
        XCTAssertEqual(c.state, .ready)
        XCTAssertNil(c.next(now: 0.02, powerFresh: true))
        return c
    }

    private func started() -> TrainerControl {
        var c = ready()
        c.set(.easy, now: 0.05)
        XCTAssertEqual(c.next(now: 0.05, powerFresh: true), .start)
        c.indication(Data([0x80, 7, 1]))
        XCTAssertEqual(c.next(now: 0.1, powerFresh: true), .set(.easy))
        XCTAssertFalse(c.easyAcknowledged)
        c.indication(Data([0x80, 17, 1]))
        XCTAssertTrue(c.easyAcknowledged)
        return c
    }

    private func loaded() -> TrainerControl {
        var c = started()
        c.set(.erg(270), now: 0.6)
        XCTAssertEqual(c.next(now: 0.6, powerFresh: true), .set(.erg(55)))
        c.indication(Data([0x80, 5, 1]))
        XCTAssertFalse(c.easyAcknowledged)
        return c
    }

    func testSwitchFreeRideFromSimulationToERGAndBackWhileWriteIsPending() throws {
        var c = started()
        var ride = Ride(rider: Rider(ftp: 300), source: .bluetooth, mode: .free)
        c.set(.road(gradePercent: 6, gear: ride.gear), now: 0.6)
        XCTAssertEqual(c.next(now: 0.6, powerFresh: true), .set(.simulation(-350)))
        c.indication(Data([0x80, 17, 1]))
        ride.toggleFreeERG()
        c.set(.power(watts: try XCTUnwrap(ride.target)), now: 1.1)
        XCTAssertEqual(c.next(now: 1.1, powerFresh: true), .set(.erg(55)))
        ride.toggleFreeERG()
        XCTAssertNil(ride.target)
        c.set(.road(gradePercent: 6, gear: ride.gear), now: 1.15)
        XCTAssertNil(c.next(now: 1.15, powerFresh: true))
        c.indication(Data([0x80, 5, 1]))
        XCTAssertEqual(c.next(now: 1.16, powerFresh: true), .set(.easy))
        c.indication(Data([0x80, 17, 1]))
        XCTAssertTrue(c.easyAcknowledged)
        XCTAssertNil(c.next(now: 1.6, powerFresh: true))
    }

    func testReadOnlyRequiresExplicitPermissionAndMatchingIndication() {
        var c = TrainerControl()
        c.set(.erg(300), now: 0)
        XCTAssertNil(c.next(now: 0, powerFresh: true))
        c.request()
        XCTAssertEqual(c.next(now: 1, powerFresh: true), .request)
        c.indication(Data([0x80, 7, 1]))
        XCTAssertNil(c.next(now: 2, powerFresh: true))
        c.indication(Data([0x80, 0, 5]))
        XCTAssertEqual(c.state, .idle)
        XCTAssertNil(c.next(now: 3, powerFresh: true))
        c.request()
        XCTAssertEqual(c.next(now: 4, powerFresh: true), .request)
        c.release()
        c.indication(Data([0x80, 0, 1]))
        XCTAssertEqual(c.next(now: 5, powerFresh: true), .reset)
        c.indication(Data([0x80, 1, 1]))
        XCTAssertEqual(c.state, .idle)
    }

    func testSlowStartCannotBypassAcknowledgedMinimum() {
        var c = ready()
        c.set(.easy, now: 0.1)
        XCTAssertEqual(c.next(now: 0.1, powerFresh: true), .start)
        c.set(.erg(350), now: 2.2)
        c.indication(Data([0x80, 7, 1]))
        XCTAssertEqual(c.next(now: 2.3, powerFresh: true), .set(.easy))
        c.set(.simulation(700), now: 2.5, shift: true)
        XCTAssertFalse(c.easyAcknowledged)
        c.indication(Data([0x80, 17, 1]))
        XCTAssertTrue(c.easyAcknowledged)
        XCTAssertNil(c.next(now: 3, powerFresh: true))
    }

    func testEachExplicitShiftGetsOnlyOneFastStep() {
        var c = started()
        c.set(.simulation(-325), now: 0.15, shift: true)
        XCTAssertNil(c.next(now: 0.15, powerFresh: true))
        c.set(.simulation(-325), now: 0.17) // Same target from the game clock
        XCTAssertEqual(c.next(now: 0.18, powerFresh: true), .set(.simulation(-325)))
        c.indication(Data([0x80, 17, 1]))
        c.set(.simulation(800), now: 0.27, shift: true)
        XCTAssertEqual(c.next(now: 0.27, powerFresh: true), .set(.simulation(-125)))
        c.indication(Data([0x80, 17, 1]))
        XCTAssertNil(c.next(now: 0.4, powerFresh: true))
        XCTAssertEqual(c.next(now: 0.7, powerFresh: true), .set(.simulation(-75)))
        c.indication(Data([0x80, 17, 1]))
        c.set(.easy, now: 0.71)
        XCTAssertEqual(c.next(now: 0.71, powerFresh: true), .set(.easy))
    }

    func testMovingGradeCannotDemoteShiftWaitingForTrainer() {
        var c = started()
        c.set(.simulation(-300), now: 0.2, shift: true)
        XCTAssertEqual(c.next(now: 0.2, powerFresh: true), .set(.simulation(-300)))
        c.set(.simulation(-240), now: 0.22, shift: true)
        c.set(.simulation(-235), now: 0.24) // Next frame, same gear on a rising road.
        XCTAssertNil(c.next(now: 0.3, powerFresh: true))
        XCTAssertNil(c.indication(Data([0x80, 5, 1])))
        XCTAssertEqual(c.indication(Data([0x80, 17, 1]))?.shiftAt, 0.2)
        XCTAssertEqual(c.next(now: 0.3, powerFresh: true), .set(.simulation(-235)))
        let timing = c.indication(Data([0x80, 17, 1]))
        XCTAssertEqual(timing?.shiftAt, 0.22)
        XCTAssertEqual(timing?.sentAt, 0.3)
        c.set(.simulation(-100), now: 0.31)
        XCTAssertNil(c.next(now: 0.4, powerFresh: true))
        XCTAssertEqual(c.next(now: 0.71, powerFresh: true), .set(.simulation(-185)))
    }

    func testDownshiftTracksNewGradeButDoesNotAccelerateAReversal() {
        var c = started()
        c.set(.simulation(-200), now: 0.2, shift: true)
        XCTAssertEqual(c.next(now: 0.2, powerFresh: true), .set(.simulation(-200)))
        c.indication(Data([0x80, 17, 1]))
        c.set(.simulation(-250), now: 0.21, shift: true)
        c.set(.simulation(-255), now: 0.23)
        XCTAssertNil(c.next(now: 0.25, powerFresh: true))
        XCTAssertEqual(c.next(now: 0.28, powerFresh: true), .set(.simulation(-255)))
        c.indication(Data([0x80, 17, 1]))
        c.set(.simulation(-260), now: 0.29, shift: true)
        c.set(.simulation(-150), now: 0.30)
        XCTAssertNil(c.next(now: 0.4, powerFresh: true))
        XCTAssertEqual(c.next(now: 0.69, powerFresh: true), .set(.simulation(-205)))
    }

    func testSupersededShiftDoesNotAccelerateUnrelatedTerrain() {
        var c = started()
        c.set(.simulation(-300), now: 0.2, shift: true)
        XCTAssertEqual(c.next(now: 0.2, powerFresh: true), .set(.simulation(-300)))
        c.set(.simulation(-240), now: 0.22, shift: true)
        c.set(.simulation(-300), now: 0.23, shift: true) // Back to the in-flight load.
        c.indication(Data([0x80, 17, 1]))
        c.set(.simulation(-150), now: 0.3)
        XCTAssertNil(c.next(now: 0.3, powerFresh: true))
        XCTAssertEqual(c.next(now: 0.61, powerFresh: true), .set(.simulation(-250)))
    }

    func testAutomaticRecoveryAndImmediateUnload() {
        var c = loaded()
        XCTAssertNil(c.next(now: 0.75, powerFresh: true))
        XCTAssertEqual(c.next(now: 1.1, powerFresh: true), .set(.erg(75)))
        c.set(.easy, now: 1.11)
        XCTAssertNil(c.next(now: 1.11, powerFresh: true)) // outstanding indication
        c.indication(Data([0x80, 5, 1]))
        XCTAssertEqual(c.next(now: 1.12, powerFresh: true), .set(.easy))
        c.indication(Data([0x80, 17, 1]))
        c.set(.simulation(1000), now: 1.13)
        XCTAssertNil(c.next(now: 1.3, powerFresh: true))
        XCTAssertEqual(c.next(now: 1.6, powerFresh: true), .set(.simulation(-350)))
    }

    func testPauseResumeAndFinishWhilePaused() {
        var c = loaded()
        c.pause()
        XCTAssertEqual(c.next(now: 0.61, powerFresh: true), .set(.easy))
        c.indication(Data([0x80, 17, 1]))
        XCTAssertEqual(c.next(now: 0.63, powerFresh: true), .pause)
        c.machineStatus(2)
        c.indication(Data([0x80, 8, 1]))
        XCTAssertEqual(c.state, .ready)
        XCTAssertFalse(c.easyAcknowledged)
        XCTAssertNil(c.next(now: 4.5, powerFresh: true))

        var finish = c
        finish.release()
        XCTAssertEqual(finish.next(now: 5, powerFresh: true), .stop)
        finish.indication(Data([0x80, 8, 1]))
        XCTAssertEqual(finish.next(now: 5.1, powerFresh: true), .reset)
        finish.indication(Data([0x80, 1, 1]))
        XCTAssertEqual(finish.state, .idle)

        c.set(.simulation(400), now: 5)
        XCTAssertEqual(c.next(now: 5, powerFresh: true), .start)
        c.indication(Data([0x80, 7, 1]))
        XCTAssertEqual(c.next(now: 5.1, powerFresh: true), .set(.easy))
        c.indication(Data([0x80, 17, 1]))
        XCTAssertTrue(c.easyAcknowledged)
    }

    func testReleaseSurvivesRejectedUnloadAndStop() {
        var c = loaded()
        c.release()
        XCTAssertEqual(c.next(now: 1, powerFresh: true), .set(.easy))
        c.indication(Data([0x80, 17, 3]))
        XCTAssertEqual(c.next(now: 1.1, powerFresh: true), .stop)
        c.indication(Data([0x80, 8, 2]))
        XCTAssertEqual(c.next(now: 1.2, powerFresh: true), .reset)
        c.indication(Data([0x80, 1, 1]))
        XCTAssertEqual(c.state, .idle)
    }

    func testStalePowerOrTargetReleasesAndTimeoutCoversWholeSequence() {
        var c = loaded()
        XCTAssertEqual(c.next(now: 0.7, powerFresh: false), .set(.easy))
        c.indication(Data([0x80, 17, 1]))
        XCTAssertEqual(c.next(now: 0.8, powerFresh: false), .stop)
        c = loaded()
        XCTAssertEqual(c.next(now: 2.2, powerFresh: true), .set(.easy))
        XCTAssertEqual(c.state, .releasing)
        c.set(.erg(300), now: 2.3)
        c.indication(Data([0x80, 17, 1]))
        XCTAssertEqual(c.next(now: 3, powerFresh: true), .stop)
        c.indication(Data([0x80, 8, 1]))
        XCTAssertEqual(c.next(now: 4, powerFresh: true), .reset)
        XCTAssertNil(c.next(now: 5.3, powerFresh: true))
        XCTAssertEqual(c.state, .disconnect)
    }

    func testPhysicalStopAndControlRevocationOverridePendingTarget() {
        for code: UInt8 in [1, 0xff] {
            var c = loaded()
            XCTAssertNotNil(c.next(now: 1.1, powerFresh: true))
            c.machineStatus(code)
            c.indication(Data([0x80, 5, 1]))
            c.set(.erg(200), now: 2)
            XCTAssertNil(c.next(now: 3, powerFresh: true))
            XCTAssertEqual(c.state, .idle)
        }
        var c = loaded()
        c.machineStatus(2)
        XCTAssertEqual(c.next(now: 1, powerFresh: true), .reset)
        c = loaded()
        c.machineStatus(3)
        XCTAssertEqual(c.state, .disconnect)
    }

    func testStopDuringStartAndReleaseDuringUnansweredShift() {
        var c = ready()
        c.set(.easy, now: 0.1)
        XCTAssertEqual(c.next(now: 0.1, powerFresh: true), .start)
        c.machineStatus(2)
        c.indication(Data([0x80, 7, 1]))
        XCTAssertEqual(c.state, .disconnect)
        XCTAssertNil(c.next(now: 0.2, powerFresh: true))

        c = started()
        c.set(.simulation(-300), now: 1, shift: true)
        XCTAssertEqual(c.next(now: 1, powerFresh: true), .set(.simulation(-300)))
        c.release()
        XCTAssertNil(c.next(now: 1.1, powerFresh: true))
        XCTAssertEqual(c.state, .releasing)
        XCTAssertNil(c.next(now: 4.2, powerFresh: true))
        XCTAssertEqual(c.state, .disconnect)
    }
}

extension DeviceTests {
    func testReleaseConfirmationOnlyAfterSuccessfulReset() {
        var control = TrainerControl()
        control.request()
        XCTAssertEqual(control.next(now: 0, powerFresh: true), .request)
        control.indication(Data([0x80,0,1]))
        control.release()
        XCTAssertEqual(control.next(now: 0.1, powerFresh: true), .reset)
        XCTAssertFalse(control.resetAcknowledged)
        control.indication(Data([0x80,1,1]))
        XCTAssertTrue(control.resetAcknowledged)
        control.request()
        XCTAssertFalse(control.resetAcknowledged)
    }
}
