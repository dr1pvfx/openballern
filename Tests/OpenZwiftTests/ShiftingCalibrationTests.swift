import Foundation
import XCTest
@testable import OpenZwift

final class ShiftingCalibrationTests: XCTestCase {
    func testTuningUsesGearCorrectionsWithoutChangingUnload() throws {
        let baseline = TrainerControl.Target.road(gradePercent: 0, gear: 12, strength: 1)
        XCTAssertEqual(baseline, .simulation(90))
        let tuning = try XCTUnwrap(ShiftingTuning.standard.updating([
            "gear12": 1, "gear13": -4, "rolling": 26, "windDrag": 0
        ]))
        let adjusted = TrainerControl.Target.road(gradePercent: 0, gear: 12, tuning: tuning)
        XCTAssertEqual(adjusted, .tunedSimulation(190, rolling: 26, drag: 0))
        XCTAssertEqual(TrainerControl.Target.road(gradePercent: 0, gear: 13, tuning: tuning), adjusted)
        XCTAssertEqual(TrainerControl.Command.set(adjusted).packet, Data([17, 0, 0, 190, 0, 26, 0]))
        XCTAssertEqual(TrainerControl.Target.road(gradePercent: 15, gear: 1, tuning: tuning), .easy)
        XCTAssertNil(tuning.updating(["maximum": 15]))
        XCTAssertNil(tuning.updating(["shiftInterval": 0.6]))
        XCTAssertNil(tuning.updating(["gain": .nan]))
    }

    func testTuneRampsStillReleaseToEasyAndReset() throws {
        let tuning = try XCTUnwrap(ShiftingTuning.standard.updating([
            "shiftStep": 0.75, "shiftInterval": 0.15, "rampStep": 0.25, "rampInterval": 0.5
        ]))
        var controller = TrainerControl()
        func accept(_ cmd: TrainerControl.Command, _ now: Double, fresh: Bool = true) {
            XCTAssertEqual(controller.next(now: now, powerFresh: fresh), cmd)
            controller.indication(Data([0x80, cmd.packet[0], 1]))
        }
        controller.request()
        accept(.request, 0)
        controller.set(.easy, now: 0.1)
        accept(.start, 0.1)
        accept(.set(.easy), 0.15)
        controller.set(.simulation(400), now: 0.22, shift: true, tuning: tuning)
        XCTAssertNil(controller.next(now: 0.25, powerFresh: true))
        accept(.set(.simulation(-325)), 0.31)
        XCTAssertNil(controller.next(now: 0.75, powerFresh: true))
        accept(.set(.simulation(-300)), 0.83)
        accept(.set(.easy), 0.89, fresh: false)
        accept(.stop, 0.95)
        accept(.reset, 1)
        XCTAssertTrue(controller.resetAcknowledged)
    }

    func testMeasurementUsesNewPairedPacketsAndDropsOldSamples() {
        var window = ShiftingWindow()
        window.add(now: 1, watts: 160, rpm: 88, powerAt: 1, cadenceAt: 1)
        window.add(now: 1.5, watts: 160, rpm: 88, powerAt: 1.5, cadenceAt: 1)
        window.add(now: 2, watts: 180, rpm: 90, powerAt: 2, cadenceAt: 2)
        XCTAssertNil(window.average)
        window.add(now: 3, watts: 200, rpm: 92, powerAt: 3, cadenceAt: 3)
        XCTAssertEqual(window.average, ShiftingMeasurement(watts: 180, rpm: 90))
        window.add(now: 6, since: 5, watts: 210, rpm: 91, powerAt: 6, cadenceAt: 4)
        XCTAssertNil(window.average)
    }

    @MainActor
    func testShiftingToolRequiresOptInAndStagesGuardedDraft() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bridge = ShiftingBridge(directory: directory)
        let devices = BikeDevices()
        let session = ShiftingCalibration(devices: devices, device: UUID(), ftp: 230, bridge: bridge)
        XCTAssertEqual(session.runTool("shifting_read", [:])["isError"] as? Bool, true)
        let server = TrainerBridge(directory: directory.appendingPathComponent("coach"), shifting: bridge)
        let response = try XCTUnwrap(server.handle(Data(#"{"jsonrpc":"2.0","method":"tools/list","id":1}"#.utf8)))
        XCTAssertTrue(String(decoding: response, as: UTF8.self).contains("shifting_propose"))
        XCTAssertFalse(String(decoding: response, as: UTF8.self).contains("shifting_upload"))

        session.open()
        defer { session.close() }
        XCTAssertTrue(session.mcpReady)
        let values = session.runTool("shifting_read", [:])["structuredContent"] as? [String: Any]
        XCTAssertEqual(values?["ftp_watts"] as? Int, 230)
        let patch: [String: Any] = ["session_id": session.sessionID.uuidString, "revision": 0, "changes": ["gear10": 0.45]]
        XCTAssertEqual(session.runTool("shifting_propose", patch)["isError"] as? Bool, false)
        XCTAssertEqual(session.draft["gear10"], 0.45)
        XCTAssertFalse(session.testing)
        XCTAssertFalse(session.enabled)
        XCTAssertEqual(session.runTool("shifting_propose", patch)["isError"] as? Bool, true)
        session.disconnectMCP()
        XCTAssertEqual(session.runTool("shifting_read", [:])["isError"] as? Bool, true)
    }

    func testReviewedSubmissionContainsDeviceAndMetrics() throws {
        let drivetrain = ShiftingDrivetrain(trainer: "KICKR CORE", cog: "Zwift Cog v2", chainringTeeth: 42, cogTeeth: 14)
        let trial = ShiftingTrial(id: 1, fromGear: 7, toGear: 8, testGrade: 0, fromLoad: -130, toLoad: -90,
                                 before: .init(watts: 180, rpm: 90), after: .init(watts: 183, rpm: 89), ackMS: 300, feel: .good)
        let payload = ShiftingSubmission(id: UUID(), drivetrain: drivetrain,
                                         parameters: ShiftingTuning.standard.values, trials: [trial])
        let json = String(decoding: try JSONEncoder().encode(payload), as: UTF8.self)
        XCTAssertTrue(json.contains("KICKR CORE"))
        XCTAssertTrue(json.contains("Zwift Cog v2"))
        XCTAssertTrue(json.contains("\"watts\":183"))
        XCTAssertTrue(json.contains("\"version\":1"))
        XCTAssertFalse(json.contains("ftp"))
        XCTAssertFalse(json.contains("session"))
    }
}
