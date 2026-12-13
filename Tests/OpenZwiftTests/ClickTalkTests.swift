import XCTest
@testable import OpenZwift

final class ClickTalkTests: XCTestCase {
    private let plus = Data([0x37, 8, 0, 16, 1])
    private let minus = Data([0x37, 8, 1, 16, 0])
    private let both = Data([0x37, 8, 0, 16, 0])
    private let up = Data([0x37, 8, 1, 16, 1])

    private func v2(_ low: UInt8 = 0xff, _ high: UInt8 = 0xff) -> Data {
        Data([0x23, 8, low, high, 0xff, 0xff, 0x0f])
    }

    @MainActor
    func testV2HoldAIndependentOfSteeringAndShifting() async {
        for model in [ClickModel.left, .right, .unknown] {
            var talk = [Bool](), shifts = [Int](), turns = [Int]()
            let input = ClickInput(model: model, onShift: { shifts.append($0) },
                                   onSteer: { turns.append($0) }, talkEnabled: { true },
                                   onTalk: { talk.append($0) })
            for frame in [v2(0xef), v2(0xef), v2(0xee, 0xdf), v2(0xfe), v2()] {
                XCTAssertTrue(input.receive(frame))
            }
            XCTAssertEqual(talk, [true, false])
            XCTAssertEqual(turns, [-1, 0])
            XCTAssertEqual(shifts, [1])
        }
    }

    @MainActor
    func testV1ChordSuppressesShiftsAndEitherReleaseMutes() async {
        var talk = [Bool](), shifts = [Int]()
        let input = ClickInput(model: .v1, onShift: { shifts.append($0) }, onSteer: { _ in },
                               talkEnabled: { true }, onTalk: { talk.append($0) })
        for frame in [plus, both, both, minus, up, minus, both, plus, up, both, up] {
            XCTAssertTrue(input.receive(frame))
        }
        XCTAssertEqual(talk, [true, false, true, false, true, false])
        XCTAssertTrue(shifts.isEmpty)
        for frame in [minus, up, plus, up] { XCTAssertTrue(input.receive(frame)) }
        XCTAssertEqual(shifts, [-1, 1])
    }

    @MainActor
    func testV1LongShiftCannotBeReinterpretedAsTalk() async {
        var talk = [Bool](), shifts = [Int]()
        let shifted = expectation(description: "Held shifter changes gear once")
        let input = ClickInput(model: .v1, onShift: { shifts.append($0); shifted.fulfill() },
                               onSteer: { _ in }, talkEnabled: { true }, onTalk: { talk.append($0) })
        XCTAssertTrue(input.receive(plus))
        XCTAssertTrue(input.receive(plus))
        await fulfillment(of: [shifted], timeout: 2)
        XCTAssertTrue(input.receive(both))
        XCTAssertTrue(input.receive(up))
        XCTAssertEqual(shifts, [1])
        XCTAssertTrue(talk.isEmpty)
    }

    @MainActor
    func testDisabledChatShiftsImmediatelyAndNeedsAFreshPress() async {
        var enabled = false
        var talk = [Bool](), shifts = [Int]()
        let input = ClickInput(model: .v1, onShift: { shifts.append($0) }, onSteer: { _ in },
                               talkEnabled: { enabled }, onTalk: { talk.append($0) })
        XCTAssertTrue(input.receive(plus))
        XCTAssertEqual(shifts, [1])
        XCTAssertTrue(input.receive(both))
        enabled = true
        XCTAssertTrue(input.receive(both))
        XCTAssertTrue(input.receive(up))
        XCTAssertTrue(input.receive(Data([0x37, 8, 0])))
        XCTAssertTrue(talk.isEmpty)
        XCTAssertTrue(input.receive(up))
        XCTAssertTrue(input.receive(both))
        enabled = false
        XCTAssertTrue(input.receive(up))
        XCTAssertEqual(talk, [true, false])
    }

    @MainActor
    func testTransportInterruptionAndMalformedKeypadFailClosed() async {
        var talk = [Bool]()
        let input = ClickInput(model: .right, onShift: { _ in }, onSteer: { _ in },
                               talkEnabled: { true }, onTalk: { talk.append($0) })
        XCTAssertTrue(input.receive(v2(0xef)))
        XCTAssertFalse(input.receive(Data([0x19, 16, 93]))) // battery
        XCTAssertEqual(talk, [true])
        input.release()
        input.release()
        XCTAssertTrue(input.receive(v2(0xef)))
        XCTAssertEqual(talk, [true, false])
        XCTAssertTrue(input.receive(v2()))
        XCTAssertTrue(input.receive(v2(0xef)))
        XCTAssertFalse(input.receive(Data([0x23, 8, 0x80])))
        XCTAssertTrue(input.receive(Data([0x23, 8, 0])))
        XCTAssertEqual(talk, [true, false, true, false])
    }
}
