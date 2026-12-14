import XCTest
@testable import OpenZwift

final class RoamControlsTests: XCTestCase {
    @MainActor
    func testMultiTouchAndInterruption() async {
        let controls = RoamControls()
        controls.touch(.left, down: true)
        controls.touch(.brake, down: true)
        XCTAssertEqual(controls.sample().steer, -1)
        XCTAssertEqual(controls.sample().brake, 1)
        controls.touch(.right, down: true)
        XCTAssertEqual(controls.sample().steer, 0)
        controls.touch(.left, down: false)
        XCTAssertEqual(controls.sample().steer, 1)
        controls.focused = false
        controls.touch(.right, down: true)
        controls.focused = true
        XCTAssertEqual(controls.sample().steer, 0)
        XCTAssertEqual(controls.sample().brake, 0)
    }

    @MainActor
    func testClickRemainsAShifterOnGPXAndSteersOnlyInActiveRoam() async throws {
        let game = Game(previewOnly: true)
        let controls = game.roamControls
        let track = try RealTrack(name: "Fixed course", coordinates: [
            GeoPoint(latitude: 0, longitude: 0, elevation: 10),
            GeoPoint(latitude: 0, longitude: 0.001, elevation: 10)
        ])
        game.showPreviewRide(Ride(rider: Rider(), source: .bluetooth, mode: .free, world: .real(track)))
        controls.clickSteering = true
        XCTAssertFalse(game.canSteer)
        let gear = game.ride.gear
        game.devices.onShift?(1)
        game.devices.onSteer?(-1)
        XCTAssertEqual(game.ride.gear, gear + 1)
        XCTAssertEqual(controls.sample().steer, 0)

        let roam = try RealTrack(roam: RoamStart(name: "Test", latitude: 0, longitude: 0, bearing: 0))
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free, world: .real(roam))
        let street = RealMapFeature(layer: "transportation", kind: 2, tags: ["class": "minor"],
                                    paths: [[SIMD2(0, -100), SIMD2(0, 100)]])
        ride.installScenery(RealSceneryMesh.build(track: roam, distance: 0, features: [street],
                                                  tiles: [:], mapped: true, partial: false, revision: 1,
                                                  roam: ride.roam?.pose))
        game.showPreviewRide(ride)
        XCTAssertTrue(game.canSteer)
        controls.clickSteering = false
        game.devices.onSteer?(-1)
        XCTAssertEqual(controls.sample().steer, -1)
        game.devices.onSteer?(0)
        XCTAssertEqual(controls.sample().steer, 0)
        controls.clickSteering = true
        game.devices.onShift?(1)
        XCTAssertEqual(game.ride.gear, ride.gear)
        XCTAssertEqual(controls.sample().steer, 1)
        game.pause()
        XCTAssertFalse(game.canSteer)
        game.devices.onSteer?(-1)
        game.pause()
        XCTAssertEqual(controls.sample().steer, 0)
        game.devices.onSteer?(1)
        game.open(.devices)
        XCTAssertFalse(game.canSteer)
        XCTAssertEqual(controls.sample().steer, 0)
    }

    @MainActor
    func testInterceptsOnlyActiveRoamKeysAndTracksPhysicalReleases() async {
        let controls = RoamControls()
        func press(_ code: UInt16, _ key: String? = nil, shift: Bool = false, enabled: Bool = true) -> Bool {
            controls.keyDown(code: code, characters: key, repeating: false, shift: shift, canSteer: enabled)
        }
        for code: UInt16 in [123, 124] {
            XCTAssertFalse(press(code, enabled: false))
        }
        for key in ["a", "D", "x"] { XCTAssertFalse(press(0, key, enabled: false)) }
        for key in ["A", "D"] { XCTAssertFalse(press(0, key, shift: true)) }
        for key in [" ", "+", "=", "-", "e", "m"] { XCTAssertFalse(press(0, key)) }
        XCTAssertFalse(press(125))
        XCTAssertFalse(press(126))
        XCTAssertEqual(controls.sample().steer, 0)
        XCTAssertTrue(press(123))
        XCTAssertTrue(press(0, "A"))
        XCTAssertTrue(press(7, "x"))
        XCTAssertTrue(controls.keyUp(code: 123))
        XCTAssertEqual(controls.sample().steer, -1)
        XCTAssertEqual(controls.sample().brake, 1)
        XCTAssertTrue(press(2, "d"))
        XCTAssertEqual(controls.sample().steer, 0)
        XCTAssertTrue(controls.keyUp(code: 0))
        XCTAssertEqual(controls.sample().steer, 1)
        XCTAssertTrue(controls.keyUp(code: 2))
        XCTAssertTrue(controls.keyUp(code: 7))
        XCTAssertFalse(controls.keyUp(code: 7))
        XCTAssertEqual(controls.sample().steer, 0)
        XCTAssertEqual(controls.sample().brake, 0)
    }

    @MainActor
    func testBlurAndResetCannotRearmHeldKeys() async {
        let controls = RoamControls()
        func press(_ repeatPress: Bool) -> Bool {
            controls.keyDown(code: 124, characters: nil, repeating: repeatPress, shift: false, canSteer: true)
        }
        controls.clickSteering = true
        XCTAssertTrue(press(false))
        controls.click(-1)
        controls.steerClick(1)
        controls.focused = false
        XCTAssertFalse(press(false))
        controls.click(-1)
        controls.steerClick(1)
        controls.focused = true
        XCTAssertTrue(press(true))
        XCTAssertEqual(controls.sample().steer, 0)
        XCTAssertTrue(press(false))
        XCTAssertEqual(controls.sample().steer, 1)
        controls.reset()
        XCTAssertTrue(press(true))
        XCTAssertEqual(controls.sample().steer, 0)
        XCTAssertTrue(controls.clickSteering)
    }

    @MainActor
    func testPadHotPlugDeadZoneBrakePriorityAndDisconnect() async {
        let one = NSObject(), two = NSObject()
        var pad: RoamControls.Pad?
        var reads = 0
        let controls = RoamControls(readPad: { withAxes in
            if withAxes { reads += 1 }
            return pad
        })
        XCTAssertNil(controls.controllerName)
        pad = .init(id: ObjectIdentifier(one), name: "One", stick: -1)
        XCTAssertEqual(controls.controllerName, "One")
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(controls.sample().steer, 0)  // require neutral after hot plug
        pad?.stick = 0.1
        pad?.trigger = 0.02
        XCTAssertEqual(controls.sample().steer, 0)
        XCTAssertEqual(controls.sample().brake, 0)
        pad?.stick = -0.58
        pad?.trigger = 0.52
        XCTAssertEqual(controls.sample().steer, -0.5, accuracy: 1e-8)
        XCTAssertEqual(controls.sample().brake, 0.5, accuracy: 1e-8)
        pad?.dpad = 1
        XCTAssertEqual(controls.sample().steer, 1)
        XCTAssertTrue(controls.keyDown(code: 123, characters: nil, repeating: false, shift: false, canSteer: true))
        XCTAssertEqual(controls.sample().steer, -1)
        controls.reset()
        XCTAssertEqual(controls.sample().steer, 0)
        XCTAssertEqual(controls.sample().brake, 0)
        pad = .init(id: ObjectIdentifier(one), name: "One")
        XCTAssertEqual(controls.sample().steer, 0)
        pad?.stick = 1
        XCTAssertEqual(controls.sample().steer, 1)
        pad = .init(id: ObjectIdentifier(two), name: "Two", stick: -1)
        XCTAssertEqual(controls.sample().steer, 0)
        pad?.stick = 0
        XCTAssertEqual(controls.sample().steer, 0)
        pad?.stick = -1
        pad?.trigger = 1
        XCTAssertEqual(controls.sample().steer, -1)
        XCTAssertEqual(controls.sample().brake, 1)
        pad = nil
        XCTAssertEqual(controls.sample().steer, 0)
        XCTAssertEqual(controls.sample().brake, 0)
        XCTAssertNil(controls.controllerName)
        controls.focused = false
        let before = reads
        XCTAssertEqual(controls.sample().steer, 0)
        XCTAssertEqual(reads, before)
    }

    @MainActor
    func testTwoButtonClickOptInAndSeparateSteering() async {
        var time = 10.0
        let controls = RoamControls(now: { time })
        controls.click(1)
        XCTAssertEqual(controls.sample().steer, 0)
        controls.clickSteering = true
        controls.click(-1)
        time += 0.25
        XCTAssertEqual(controls.sample().steer, -1)
        controls.click(1)
        XCTAssertEqual(controls.sample().steer, 1)
        time += 0.36
        XCTAssertEqual(controls.sample().steer, 0)
        controls.click(-1)
        controls.clickSteering = false
        XCTAssertEqual(controls.sample().steer, 0)
        controls.steerClick(1)
        time += 1
        XCTAssertEqual(controls.sample().steer, 1)
        controls.steerClick(0)
        XCTAssertEqual(controls.sample().steer, 0)
        controls.steerClick(-1)
        XCTAssertEqual(controls.sample().steer, -1)
        time += 5.1
        XCTAssertEqual(controls.sample().steer, 0)
    }

    func testV2DirectionalBitsIndependentFromShifts() {
        var buttons = ClickButtons(model: .left)
        func frame(_ low: UInt8, _ high: UInt8 = 0xff) -> Data {
            Data([0x23, 8, low, high, 0xff, 0xff, 0x0f])
        }
        XCTAssertEqual(buttons.receive(frame(0xfe)), 0)
        XCTAssertEqual(buttons.steering, -1)
        XCTAssertNil(buttons.receive(Data([0x23, 8, 0xff])))
        XCTAssertEqual(buttons.steering, -1)
        XCTAssertEqual(buttons.receive(frame(0xfe, 0xdf)), 1)
        XCTAssertEqual(buttons.steering, -1)
        XCTAssertEqual(buttons.receive(frame(0xfb, 0xdf)), 0)
        XCTAssertEqual(buttons.steering, 1)
        XCTAssertEqual(buttons.receive(frame(0xfa)), 0)
        XCTAssertEqual(buttons.steering, 0)
        XCTAssertEqual(buttons.receive(frame(0xfb, 0xfd)), -1)
        XCTAssertEqual(buttons.steering, 1)
        XCTAssertEqual(buttons.receive(frame(0xff)), 0)
        XCTAssertEqual(buttons.steering, 0)
        var v1 = ClickButtons(model: .v1)
        XCTAssertNil(v1.receive(frame(0xfe)))
        XCTAssertEqual(v1.receive(Data([0x37, 8, 0, 16, 1])), 1)
        XCTAssertEqual(v1.steering, 0)
    }
}
