import CoreBluetooth
import XCTest
@testable import OpenZwift

final class ClickTests: XCTestCase {
    func testClickDiscoveryRejectsSharedTrainerService() async {
        await MainActor.run {
            let service = CBUUID(string: "FC82")
            XCTAssertTrue(ClickSession.isClick(name: "Zwift Click", advertisement: [:], services: []))
            XCTAssertFalse(ClickSession.isClick(name: "Unknown", advertisement: [:], services: [service]))
            XCTAssertFalse(ClickSession.isClick(name: "KICKR CORE", advertisement: [:], services: [service]))
            XCTAssertFalse(ClickSession.isClick(name: "Zwift Click", advertisement: [:],
                                                services: [service, CBUUID(string: "1826")]))
            for (id, model) in [(0x09, ClickModel.v1), (0x0a, .right), (0x0b, .left)] {
                let ad = [CBAdvertisementDataManufacturerDataKey: Data([0x4a, 0x09, UInt8(id), 0x00])]
                XCTAssertEqual(ClickModel.detect(name: "", advertisement: ad), model)
                XCTAssertTrue(ClickSession.isClick(name: "", advertisement: ad, services: [service]))
            }
            let play = [CBAdvertisementDataManufacturerDataKey: Data([0x4a, 0x09, 0x02])]
            XCTAssertFalse(ClickSession.isClick(name: "Zwift Play", advertisement: play, services: [service]))
        }
    }

    func testGreeting() {
        let plain = Data("RideOn".utf8)
        XCTAssertEqual(ClickModel.v1.handshake, plain)
        XCTAssertEqual(ClickModel.unknown.handshake, plain)
        XCTAssertEqual(ClickModel.right.handshake, plain)
        XCTAssertEqual(ClickModel.left.handshake, plain + Data([0x02, 0x03]))
    }

    func testV1HoldsAndReleases() {
        var buttons = ClickButtons(model: .v1)
        let plus = Data([0x37, 8, 0, 16, 1])
        let release = Data([0x37, 8, 1, 16, 1])
        XCTAssertEqual(buttons.receive(plus), 1)
        XCTAssertNil(buttons.receive(Data([0x19, 16, 93])))
        XCTAssertEqual(buttons.receive(plus), 0)
        XCTAssertEqual(buttons.receive(release), 0)
        XCTAssertEqual(buttons.receive(plus), 1)
        XCTAssertEqual(buttons.receive(release), 0)
        XCTAssertEqual(buttons.receive(Data([0x37, 16, 0, 8, 1])), -1)
        XCTAssertEqual(buttons.receive(Data([0x37, 8, 1])), 0)
        XCTAssertEqual(buttons.receive(release), 0)
        XCTAssertEqual(buttons.receive(Data([0x37, 16, 1])), 1)
    }

    func testV2PairedAndSinglePod() {
        let up = Data([0x23, 8, 0xff, 0xdf, 0xff, 0xff, 0x0f])
        let down = Data([0x23, 8, 0xff, 0xfd, 0xff, 0xff, 0x0f])
        let b = Data([0x23, 8, 0xdf, 0xff, 0xff, 0xff, 0x0f])
        let upAndDown = Data([0x23, 8, 0xff, 0xdd, 0xff, 0xff, 0x0f])
        let release = Data([0x23, 8, 0xff, 0xff, 0xff, 0xff, 0x0f])
        var pair = ClickButtons(model: .left)
        XCTAssertEqual(pair.receive(upAndDown), 0)
        XCTAssertEqual(pair.receive(down), 0)
        XCTAssertEqual(pair.receive(release), 0)
        XCTAssertEqual(pair.receive(down), -1)
        XCTAssertEqual(pair.receive(b), 0)
        XCTAssertEqual(pair.receive(up), 1)
        XCTAssertEqual(pair.receive(up), 0)
        var single = ClickButtons(model: .right)
        XCTAssertEqual(single.receive(b), -1)
        XCTAssertEqual(single.receive(b), 0)
        XCTAssertEqual(single.receive(release), 0)
        XCTAssertEqual(single.receive(up), 1)
        var noAdvertisement = ClickButtons()
        XCTAssertEqual(noAdvertisement.receive(b), -1)
        XCTAssertEqual(noAdvertisement.receive(release), 0)
        XCTAssertEqual(noAdvertisement.receive(down), -1)
    }

    func testUnknownFieldsAndMalformedFrames() {
        var buttons = ClickButtons()
        // Skip a length-delimited extension containing bytes that resemble a key.
        let up = Data([0x23, 0x1a, 2, 8, 1, 8, 0xff, 0xdf, 0xff, 0xff, 0x0f])
        XCTAssertEqual(buttons.receive(up), 1)
        let invalid: [[UInt8]] = [
            [], [0x23], [0x37], [0x37, 8, 3, 16, 1], [0x37, 8, 1, 16], [0x37, 0x0a, 0, 16, 1],
            [0x23, 0], [0x23, 8, 0x80], [0x23, 8, 0x81, 0x80, 0x80, 0x80, 16],
            [0x23, 8, 1, 8, 2], [0x23, 8, 1, 0x1a, 2, 0], [0x23, 0x1d, 1, 2],
            [0x23, 8, 0xff, 0xff, 0xff, 0xff, 0x0f, 0x80]
        ]
        for frame in invalid { XCTAssertNil(buttons.receive(Data(frame)), "\(frame)") }
        XCTAssertEqual(buttons.receive(up), 0)
    }
}
