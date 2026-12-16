import XCTest
@testable import OpenZwift

final class ERGControlTests: XCTestCase {
    func testMenuRetainsFreeGearButRequiresANewEasyStart() {
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        ride.gear = 9
        var gate = SpinUp()
        func easing(_ time: Double, acknowledged: Bool = true) -> Bool {
            gate.update(now: time, cadenceAt: time, acknowledged: acknowledged, power: 130, rpm: 75)
        }
        XCTAssertTrue(easing(0))
        XCTAssertTrue(easing(1))
        XCTAssertFalse(easing(2))
        gate.reset(ride: &ride, returningFromMenu: true)
        XCTAssertTrue(easing(3, acknowledged: false))
        XCTAssertTrue(easing(4))
        XCTAssertTrue(easing(5))
        XCTAssertFalse(easing(6))
        XCTAssertEqual(ride.gear, 9)

        gate.reset(ride: &ride, returningFromMenu: false)
        XCTAssertTrue(gate.easing)
        XCTAssertEqual(ride.gear, 1)
    }

    func testDriveKeyMappingAndRepeat() {
        XCTAssertEqual(DriveShortcut(keyCode: 14, characters: "e", repeating: false), .toggleERG)
        XCTAssertEqual(DriveShortcut(keyCode: 14, characters: "E", repeating: false), .toggleERG)
        XCTAssertNil(DriveShortcut(keyCode: 14, characters: "e", repeating: true))
        XCTAssertNil(DriveShortcut(keyCode: 3, characters: "f", repeating: false))
        for (code, step) in [(126, 1), (124, 1), (125, -1), (123, -1)] {
            XCTAssertEqual(DriveShortcut(keyCode: UInt16(code), characters: nil, repeating: true), .shift(step))
        }
        for (key, step) in [("+", 1), ("=", 1), ("-", -1)] {
            XCTAssertEqual(DriveShortcut(keyCode: 0, characters: key, repeating: false), .shift(step))
        }
    }

    @MainActor
    func testFreeRideKeyAndMenuControls() async throws {
        let game = Game(previewOnly: true)
        let toggle = DriveShortcut.toggleERG
        toggle.perform(in: game)
        XCTAssertNil(game.ride.target)
        game.start()
        let gear = game.ride.gear
        toggle.perform(in: game)
        let target = try XCTUnwrap(game.ride.target)
        DriveShortcut.shift(1).perform(in: game)
        XCTAssertEqual(game.ride.target, target + 5)
        XCTAssertEqual(game.ride.gear, gear)
        game.pause()
        toggle.perform(in: game)
        DriveShortcut.shift(-1).perform(in: game)
        XCTAssertEqual(game.ride.target, target + 5)
        game.pause()
        game.desktopActive = true
        game.shift(-1)
        XCTAssertEqual(game.ride.target, target)
        game.toggleFreeERG()
        XCTAssertNil(game.ride.freeERGFTPLabel)
        XCTAssertEqual(DesktopMetric(.drive, ride: game.ride).name, "Gear")
    }

    @MainActor
    func testSyntheticClickAndDesktopTargetOnGPX() async throws {
        let game = Game(previewOnly: true)
        let track = try RealTrack(name: "Test", coordinates: [
            GeoPoint(latitude: 0, longitude: 0, elevation: 10),
            GeoPoint(latitude: 0, longitude: 0.001, elevation: 10)
        ])
        let ride = Ride(rider: Rider(ftp: 200), source: .bluetooth, mode: .free, world: .real(track), freeERG: 150)
        game.showPreviewRide(ride)
        XCTAssertFalse(game.usesControl)
        let metric = DesktopMetric(.drive, ride: game.ride)
        XCTAssertEqual(metric.name, "ERG · 75% FTP")
        XCTAssertEqual(metric.value, "150")
        XCTAssertEqual(metric.unit, "W")
        game.devices.onShift?(1)
        XCTAssertEqual(game.ride.target, 155)
        XCTAssertEqual(game.ride.freeERGFTPLabel, "78% FTP")
        game.devices.onShift?(-1)
        XCTAssertEqual(game.ride.target, 150)
    }

    @MainActor
    func testWorkoutAndFTPModesKeepTheirOwnTargets() async throws {
        let game = Game(previewOnly: true)
        for mode in [Mode.workout, .ramp, .twenty] {
            let ride = Ride(rider: Rider(ftp: 200), source: .demo, mode: mode)
            game.showPreviewRide(ride)
            DriveShortcut.toggleERG.perform(in: game)
            XCTAssertFalse(game.ride.freeERGEnabled)
            XCTAssertNil(game.ride.freeERGFTPLabel)
            XCTAssertEqual(game.ride.target, ride.target)
            let block = try XCTUnwrap(ride.current)
            XCTAssertEqual(ride.intervalPowerLabel(block).contains("%"), mode != .ramp)
            DriveShortcut.shift(1).perform(in: game)
            XCTAssertEqual(game.ride.bias, mode == .workout ? 5 : 0)
        }
    }

    func testRampEstimateAppearsAfterMeasuredMinute() {
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .ramp)
        let sample = SensorSample(watts: 200, rpm: 80)
        ride.advance(seconds: 359, sample: sample)
        XCTAssertNil(ride.rampEstimateLabel)
        ride.advance(seconds: 1, sample: sample)
        XCTAssertEqual(ride.rampEstimateLabel, "Est. FTP 150 W")
    }
}
