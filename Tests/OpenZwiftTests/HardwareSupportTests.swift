import CoreBluetooth
import Foundation
import XCTest
@testable import OpenZwift

final class HardwareSupportTests: XCTestCase {
    private typealias Object = [String: Any]
    private let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var bridge: HardwareSupportBridge { HardwareSupportBridge(directory: cache.appendingPathComponent("Support")) }
    private var trainer: TrainerBridge { TrainerBridge(directory: cache.appendingPathComponent("Trainer"), hardware: bridge) }

    override func tearDown() {
        try? FileManager.default.removeItem(at: cache)
        super.tearDown()
    }

    @MainActor @discardableResult
    private func call(_ name: String, _ arguments: Object = [:], fails: Bool = false) async throws -> Object {
        let input = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "tools/call",
            "params": ["name": name, "arguments": arguments] as Object
        ] as Object)
        let server = trainer
        let data = await Task.detached { server.handle(input) }.value
        let response = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? Object)
        let result = try XCTUnwrap(response["result"] as? Object)
        XCTAssertEqual(result["isError"] as? Bool, fails, "\(result)")
        if fails { return [:] }
        return try XCTUnwrap(result["structuredContent"] as? Object)
    }

    func testHardwareToolsAreAdvertisedWithoutARide() throws {
        let reply = try XCTUnwrap(trainer.handle(Data(
            #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#.utf8
        )))
        let response = try XCTUnwrap(JSONSerialization.jsonObject(with: reply) as? Object)
        let result = try XCTUnwrap(response["result"] as? Object)
        let tools = try XCTUnwrap(result["tools"] as? [Object])
        let names = tools.compactMap { $0["name"] as? String }.filter { $0.hasPrefix("hardware_") }
        XCTAssertEqual(Set(names), ["hardware_guide", "hardware_status", "hardware_scan", "hardware_prepare", "hardware_submit"])
    }

    @MainActor
    func testSubmitNeedsAppApprovalAndRetriesSamePackage() async throws {
        let support = HardwareSupportSession(bridge: bridge, canProbe: { _ in false })
        defer { support.stop() }
        try await call("hardware_guide")
        try await call("hardware_status", fails: true)
        support.start()
        XCTAssertTrue(support.available)
        try await call("hardware_prepare", ["transport": "usb", "model": "Test sensor", "notes": ""], fails: true)
        // The rejected call leaves the panel without a draft.
        XCTAssertNil(support.package)
        let args = ["transport": "usb", "model": "Test sensor", "notes": "The app cannot find it."]
        let first = try await call("hardware_prepare", args)
        let stale = try XCTUnwrap(first["ticket_id"] as? String)
        await support.approve { _ in
            XCTFail("An assistant draft cannot upload before review is requested")
            throw OnlineError.badResponse
        }
        let draft = try await call("hardware_prepare", args)
        let id = try XCTUnwrap(draft["ticket_id"] as? String)
        try await call("hardware_submit", ["ticket_id": stale], fails: true)
        let awaiting = try await call("hardware_submit", ["ticket_id": id])
        XCTAssertEqual(awaiting["stage"] as? String, "awaitingConfirmation")
        XCTAssertNil(support.receipt)
        try await call("hardware_prepare", args, fails: true)

        await support.approve { package in
            XCTAssertEqual(package.id.uuidString, id)
            throw OnlineError.message("Simulated network failure")
        }
        XCTAssertEqual(support.stage, .awaitingConfirmation)
        XCTAssertEqual(support.uploadError, "Simulated network failure")
        await support.approve { package in
            XCTAssertEqual(package.id.uuidString, id)
            return HardwareSupportReceipt(ticketID: package.id)
        }
        let uploaded = try await call("hardware_status")
        XCTAssertEqual(uploaded["submitted_ticket_id"] as? String, id)
        try await call("hardware_submit", ["ticket_id": id])
        XCTAssertEqual(support.stage, .submitted)
        support.stop()
        try await call("hardware_status", fails: true)
    }

    @MainActor
    func testSupersededPanelCannotRemoveCurrentEndpoint() async throws {
        let old = HardwareSupportSession(bridge: bridge, canProbe: { _ in false })
        let current = HardwareSupportSession(bridge: bridge, canProbe: { _ in false })
        old.start()
        current.start()
        defer { old.stop(); current.stop() }
        let args = ["transport": "ant_plus", "model": "Sensor", "notes": "Works in the manufacturer's app."]
        let prepared = try await call("hardware_prepare", args)
        old.stop()
        let status = try await call("hardware_status")
        XCTAssertEqual(status["ticket_id"] as? String, prepared["ticket_id"] as? String)
        XCTAssertNil(old.package)
    }

    func testNotificationSamplingExcludesWritesAndUnrelatedStandardData() {
        XCTAssertTrue(HardwareProbe.canSample(uuid: "2AD2", properties: .notify))
        XCTAssertTrue(HardwareProbe.canSample(uuid: "FF01", properties: .indicate))
        XCTAssertFalse(HardwareProbe.canSample(uuid: "FF01", properties: [.notify, .writeWithoutResponse]))
        XCTAssertFalse(HardwareProbe.canSample(uuid: "2AD2", properties: [.notify, .authenticatedSignedWrites]))
        XCTAssertFalse(HardwareProbe.canSample(uuid: "2AD9", properties: [.indicate, .write]))
        XCTAssertFalse(HardwareProbe.canSample(uuid: "2A25", properties: .notify))
        XCTAssertFalse(HardwareProbe.canSample(uuid: "FF01", properties: .read))
    }

    func testNonBluetoothReportOmitsCacheAndDeviceDetails() throws {
        let capture = HardwareCapture(advertisedServices: ["1826"], companyID: 1)
        let p = try XCTUnwrap(HardwareSupportPackage(transport: .usb, model: "  Sensor  ",
            firmware: " ", notes: "One step\nThen another", bluetooth: capture))
        XCTAssertEqual(p.model, "Sensor")
        XCTAssertNil(p.bluetooth)
        XCTAssertNil(p.firmware)
        XCTAssertNil(HardwareSupportPackage(transport: .usb, model: String(repeating: "é", count: 61),
            firmware: nil, notes: "Issue", bluetooth: nil))
    }
}
