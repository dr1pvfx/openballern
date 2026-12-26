import XCTest
@testable import OpenZwift

final class RideButtonTests: XCTestCase {
    // Encode an active-low bitmap as a protobuf uint32.
    private func frame(_ pressed: UInt32 = 0) -> Data {
        var mask = ~pressed
        var data = Data([0x23, 8])
        while mask > 127 {
            data.append(UInt8(mask & 127) | 128)
            mask >>= 7
        }
        data.append(UInt8(mask))
        return data
    }

    @MainActor
    func testClickV2FreshPressesAndDefaultRelease() async {
        var events = [RideButton](), shifts = [Int](), turns = [Int](), talk = [Bool]()
        let mapped: Set<RideButton> = [.clickPlus, .clickLeft, .clickA]
        let input = ClickInput(model: .left, onShift: { shifts.append($0) }, onSteer: { turns.append($0) },
                               talkEnabled: { true }, onTalk: { talk.append($0) },
                               onRideButton: { events.append($0); return mapped.contains($0) })
        let keys: [(UInt32, RideButton)] = [
            (1, .clickLeft), (2, .clickUp), (4, .clickRight), (8, .clickDown),
            (16, .clickA), (32, .clickB), (64, .clickY), (128, .clickZ),
            (256, .clickMinus), (4096, .clickPlus)
        ]
        for (bit, key) in keys {
            XCTAssertTrue(input.receive(frame(bit)))
            XCTAssertTrue(input.receive(frame(bit)))
            XCTAssertEqual(events.last, key)
            XCTAssertTrue(input.receive(frame()))
        }
        XCTAssertEqual(events.count, keys.count)
        XCTAssertEqual(shifts, [-1])
        XCTAssertEqual(turns, [1, 0])
        XCTAssertTrue(talk.isEmpty)
        XCTAssertTrue(input.receive(frame(4)))
        XCTAssertTrue(input.receive(frame(4 | 1)))
        XCTAssertEqual(turns, [1, 0, 1])
        XCTAssertTrue(input.receive(frame(1)))
        XCTAssertEqual(turns, [1, 0, 1, 0])
        XCTAssertTrue(input.receive(frame(1 | 2)))
        XCTAssertEqual(events.last, .clickUp)
        XCTAssertEqual(turns, [1, 0, 1, 0])
    }

    @MainActor
    func testSinglePodBAndVoiceAreIndependentAcrossInterruptions() async {
        var events = [RideButton](), shifts = [Int](), talk = [Bool]()
        let input = ClickInput(model: .right, onShift: { shifts.append($0) }, onSteer: { _ in },
                               talkEnabled: { true }, onTalk: { talk.append($0) },
                               onRideButton: { events.append($0); return $0 == .clickB })
        XCTAssertTrue(input.receive(frame(0x30)))
        XCTAssertFalse(input.receive(Data([0x23, 8, 0x80])))
        XCTAssertTrue(input.receive(frame(0x30)))
        XCTAssertTrue(input.receive(Data([0x23, 8, 0])))
        XCTAssertTrue(input.receive(frame(0x30)))
        XCTAssertEqual(talk, [true, false])
        XCTAssertTrue(shifts.isEmpty)
        XCTAssertEqual(events, [.clickA, .clickB])
        XCTAssertTrue(input.receive(frame()))
        XCTAssertTrue(input.receive(frame(0x100)))
        XCTAssertEqual(shifts, [-1])
    }

    @MainActor
    func testClickV1TalkChordHasPriorityOverMappedShifts() async {
        var events = [RideButton](), shifts = [Int](), talk = [Bool]()
        let input = ClickInput(model: .v1, onShift: { shifts.append($0) }, onSteer: { _ in },
                               talkEnabled: { true }, onTalk: { talk.append($0) },
                               onRideButton: { events.append($0); return $0 == .clickPlus })
        let plus = Data([0x37, 8, 0, 16, 1]), minus = Data([0x37, 8, 1, 16, 0])
        let both = Data([0x37, 8, 0, 16, 0]), up = Data([0x37, 8, 1, 16, 1])
        for press in [plus, both, minus, up, plus, plus, up, minus, up, plus] { XCTAssertTrue(input.receive(press)) }
        input.release()
        XCTAssertEqual(events, [.clickPlus, .clickMinus])
        XCTAssertEqual(shifts, [-1])
        XCTAssertEqual(talk, [true, false])
    }

    @MainActor
    func testPadPressEdgesAndFreshStartAfterFocusMenuOrReconnect() async {
        let one = NSObject(), two = NSObject()
        var pad = RoamControls.Pad(id: ObjectIdentifier(one), name: "One", confirm: true)
        var reads = 0
        let input = RoamControls(readPad: { _ in reads += 1; return pad })
        func poll(_ enabled: Bool = true) -> [RideButton] {
            input.pollButtons(enabled: enabled, mapped: [.padA, .padX, .padRB, .padUp])
        }
        XCTAssertEqual(poll(), [])
        pad.x = true
        XCTAssertEqual(poll(), [.padX])
        XCTAssertEqual(poll(), [])
        input.focused = false
        let previous = reads
        XCTAssertEqual(poll(), [])
        XCTAssertEqual(reads, previous)
        input.focused = true
        XCTAssertEqual(poll(), [])
        pad.confirm = false
        XCTAssertEqual(poll(), [])
        pad.confirm = true
        XCTAssertEqual(poll(), [.padA])
        XCTAssertEqual(poll(false), [])
        pad.rb = true
        XCTAssertEqual(poll(), [])
        pad = .init(id: ObjectIdentifier(two), name: "Two", dpadY: 1)
        XCTAssertEqual(poll(), [])
        pad.dpadY = 0
        XCTAssertEqual(poll(), [])
        pad.dpadY = 1
        XCTAssertEqual(poll(), [.padUp])
    }

    @MainActor
    func testMappedPadDirectionKeepsAnalogSteeringAndMenuButtons() async {
        let controller = NSObject()
        var pad = RoamControls.Pad(id: ObjectIdentifier(controller), name: "Pad")
        let controls = RoamControls(readPad: { _ in pad })
        XCTAssertEqual(controls.pollButtons(enabled: true, mapped: [.padRight]), [])
        XCTAssertEqual(controls.sample().steer, 0)
        pad.dpad = 1
        XCTAssertEqual(controls.pollButtons(enabled: true, mapped: [.padRight]), [.padRight])
        XCTAssertEqual(controls.sample().steer, 0)
        pad.stick = -1
        pad.trigger = 1
        XCTAssertEqual(controls.sample().steer, -1)
        XCTAssertEqual(controls.sample().brake, 1)
        pad.confirm = true
        pad.micro = true
        XCTAssertEqual(controls.pollButtons(enabled: true, mapped: [.padA]), [.padA])
        XCTAssertEqual(controls.sample().brake, 0)
        XCTAssertEqual(controls.menuPad?.confirm, true)
        XCTAssertEqual(controls.menuPad?.dpad, 1)
    }
}
