import CoreFoundation
import Foundation

struct ShiftingBridge {
    typealias Object = [String: Any]
    let port: LocalToolPort

    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("OpenZwift/Shifting")) {
        port = LocalToolPort(directory: directory, channelPrefix: "org.openzwift.shifting",
                             inactive: "Open Devices → Fine-tune shifting and enable MCP access.",
                             timeout: "Calibration did not answer. Check shifting_read before retrying.")
    }

    static var tools: [Object] {
        let session: Object = ["type": "string", "description": "session_id returned by shifting_read"]
        let revision: Object = ["type": "integer", "minimum": 0, "description": "Current revision returned by shifting_read"]
        func tool(_ name: String, _ detail: String, _ extra: Object = [:]) -> Object {
            var fields = extra
            if !extra.isEmpty { fields["session_id"] = session; fields["revision"] = revision }
            let schema: Object = ["type": "object", "properties": fields, "additionalProperties": false,
                                  "required": fields.keys.sorted()]
            return ["name": name, "description": detail,
                    "inputSchema": schema, "annotations": [
                        "readOnlyHint": extra.isEmpty, "destructiveHint": false, "openWorldHint": false
                    ]]
        }
        let parameterSchema = Dictionary(uniqueKeysWithValues: ShiftingTuning.fields.map { field in
            (field.id, ["type": "number", "minimum": field.range.lowerBound, "maximum": field.range.upperBound,
                        "description": field.label] as Object)
        })
        return [
            tool("shifting_read", """
                Read the live virtual shifting calibration, draft parameters, trainer telemetry and trials. Use the rider's FTP as an effort reference. After an easy warm-up, ask for a steady, comfortable effort near 90 rpm, using about three quarters of FTP as an optional starting reference. Once ready_to_shift is true, ask for one easier and one harder shift in separate trials with a brief steady cadence after each. Ask how each felt and compare the before/after cadence, watts, requested load and acknowledgement time. Try one small change at a time. Only the rider can start a test, change gear, save or upload.
                """),
            tool("shifting_propose", "Stage small tuning changes for the rider to review. Only works while a test is stopped. The proposal does not send trainer commands.",
                 ["changes": ["type": "object", "properties": parameterSchema, "minProperties": 1, "additionalProperties": false] as Object]),
            tool("shifting_rate", "Record the rider's explicit feedback for one measured shift. Ask the rider first and use their assessment.",
                 ["trial_id": ["type": "integer", "minimum": 1] as Object,
                  "feel": ["type": "string", "enum": ShiftingFeel.allCases.map(\.rawValue)] as Object])
        ]
    }
}

extension ShiftingCalibration {
    func runTool(_ name: String, _ args: ShiftingBridge.Object) -> ShiftingBridge.Object {
        let fail = LocalToolPort.failure
        guard mcpReady else { return fail("Enable MCP access in Fine-tune shifting.") }
        if name == "shifting_read" {
            guard args.isEmpty else { return fail("shifting_read takes no arguments.") }
            return toolSnapshot()
        }
        func number(_ value: Any?) -> NSNumber? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            return number
        }
        func integer(_ value: Any?) -> Int? { number(value).flatMap { Int(exactly: $0.doubleValue) } }
        guard let session = args["session_id"] as? String, UUID(uuidString: session) == sessionID,
              integer(args["revision"]) == revision else { return fail("Calibration changed. Read shifting_read again.") }
        switch name {
        case "shifting_propose":
            guard Set(args.keys) == ["session_id", "revision", "changes"],
                  let changes = args["changes"] as? ShiftingBridge.Object, !changes.isEmpty else {
                return fail("Supply a nonempty parameter patch.")
            }
            guard !testing else { return fail("Ask the rider to stop the test before staging an edit.") }
            let numeric = changes.compactMapValues { number($0)?.doubleValue }
            guard numeric.count == changes.count, patch(numeric) else {
                return fail("Check the parameter names, ranges and write intervals. The first shift interval must be at most the subsequent interval.")
            }
        case "shifting_rate":
            guard Set(args.keys) == ["session_id", "revision", "trial_id", "feel"],
                  let id = integer(args["trial_id"]), let feel = (args["feel"] as? String).flatMap(ShiftingFeel.init),
                  rate(id, feel) else { return fail("Choose an existing trial and a supported rider rating.") }
        default: return fail("Unknown shifting tool.")
        }
        return toolSnapshot()
    }

    private func toolSnapshot() -> ShiftingBridge.Object {
        guard let data = try? JSONEncoder().encode(trials),
              let measurements = try? JSONSerialization.jsonObject(with: data) else {
            return LocalToolPort.failure("Measurements unavailable.")
        }
        var result: ShiftingBridge.Object = [
            "session_id": sessionID.uuidString, "revision": revision, "status": status,
            "ftp_watts": ftp, "suggested_rpm": 90, "test_running": testing, "ready_to_shift": canShift,
            "gear": gear, "starting_gear": startingGear, "test_slope_percent": testGrade,
            "profile_enabled": enabled, "parameters": draft.values, "trials": measurements,
            "trainer_model": drivetrain.trainer, "cog_model": drivetrain.cog,
            "chainring_teeth": drivetrain.chainringTeeth, "cog_teeth": drivetrain.cogTeeth,
            "trials_match_draft": trialsMatchDraft
        ]
        if let latest = currentMeasurement {
            result["watts"] = latest.watts
            result["rpm"] = latest.rpm
        }
        return LocalToolPort.success(result)
    }
}
