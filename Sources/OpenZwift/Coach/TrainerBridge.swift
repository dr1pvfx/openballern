import Foundation

// Only numeric samples and fixed enum labels cross the ride bridge. The
// Garage tools use a separate endpoint and never receive a CoachFrame.
struct CoachFrame: Codable {
    struct Window: Codable {
        let startSecond, duration, watts: Int
        let rpm, bpm: Int?
    }
    struct Block: Codable {
        let seconds: Int
        let targetW: Int?
    }
    let id: UUID
    let time: Date
    let input, mode: String
    let elapsed, ftp, power: Int
    let cadence, heartRate, gear, targetW, remaining: Int?
    let grade: Double
    let recent: [Window]
    let plan: [Block]

    init(ride: Ride, id: UUID, time: Date = Date()) {
        self.id = id
        self.time = time
        input = ride.source.rawValue
        mode = ride.mode.rawValue
        elapsed = Int(ride.elapsed)
        ftp = ride.rider.ftp
        power = ride.watts
        cadence = ride.rpm
        heartRate = ride.heart
        gear = ride.target == nil ? ride.gear : nil
        targetW = ride.target
        remaining = ride.current.map { max(0, $0.seconds - Int(ride.blockElapsed + 1e-7)) }
        grade = (ride.grade * 10).rounded() / 10
        let points = ride.points.suffix(300)
        recent = stride(from: points.startIndex, to: points.endIndex, by: 30).map { offset in
            let block = points[offset..<min(offset + 30, points.endIndex)]
            func mean(_ values: [Int]) -> Int? {
                values.isEmpty ? nil : values.reduce(0, +) / values.count
            }
            return Window(startSecond: offset, duration: block.count, watts: mean(block.map(\.watts)) ?? 0,
                          rpm: mean(block.compactMap(\.cadence)), bpm: mean(block.compactMap(\.heart)))
        }
        plan = ride.blocks.dropFirst(ride.index).map { step in
            Block(seconds: step.seconds, targetW: step.percent == 0 ? nil : step.watts(ftp: ride.rider.ftp, bias: ride.bias))
        }
    }

    var localCue: String {
        if let n = remaining, n <= 30, plan.count > 1 {
            if let watts = plan[1].targetW { return "Next interval in \(n)s at \(watts) W. Settle into a smooth rhythm." }
            return "Your self-paced effort starts in \(n)s. Ease into a rhythm you can sustain."
        }
        if let cadence, cadence > 0 && cadence < 58 {
            return gear != nil ? "Cadence is low. Try an easier gear or take a break." : "Ease off if the load feels heavy. Pause for a break if needed."
        }
        if let last = recent.last, let targetW {
            return "Recent average \(last.watts) W against a \(targetW) W target. Keep your pedal stroke smooth."
        }
        return "Recent average \(recent.last?.watts ?? power) W. Relax your shoulders and keep a light grip."
    }
}

struct CoachCue: Codable {
    let ride: UUID
    let created: Date
    let message: String
}

// Local, ephemeral mailbox between the game and a separate stdio MCP process.
// Session UUIDs and short leases reject stale cues after pause, quit or restart.
struct TrainerBridge {
    let directory: URL
    let designer: DesignerBridge
    let shifting: ShiftingBridge
    let hardware: HardwareSupportBridge
    let computer: RideComputerBridge
    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("OpenZwift/Trainer"), designer: DesignerBridge = .init(),
         shifting: ShiftingBridge = .init(), hardware: HardwareSupportBridge = .init(),
         computer: RideComputerBridge = .init()) {
        self.directory = directory
        self.designer = designer
        self.shifting = shifting
        self.hardware = hardware
        self.computer = computer
    }
    private var frameURL: URL { directory.appendingPathComponent("now.json") }
    private var cueURL: URL { directory.appendingPathComponent("cue.json") }

    func publish(_ frame: CoachFrame) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                              attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(frame).write(to: frameURL, options: .atomic)
    }

    func clear() {
        try? FileManager.default.removeItem(at: frameURL)
        try? FileManager.default.removeItem(at: cueURL)
    }

    func current(now: Date = Date()) -> CoachFrame? {
        guard let data = try? Data(contentsOf: frameURL),
              let frame = try? JSONDecoder().decode(CoachFrame.self, from: data),
              (0...8).contains(now.timeIntervalSince(frame.time)) else { return nil }
        return frame
    }
    func receive(id: UUID, now: Date = Date()) -> CoachCue? {
        guard let data = try? Data(contentsOf: cueURL) else { return nil }
        try? FileManager.default.removeItem(at: cueURL)
        guard let cue = try? JSONDecoder().decode(CoachCue.self, from: data),
              cue.ride == id, (0...10).contains(now.timeIntervalSince(cue.created)),
              cue.message.count <= 160 else { return nil }
        return cue
    }

    func serve() {
        while let line = readLine() {
            // Release temporary JSON objects after every request, including
            // the large base64 strings used for rendered design previews.
            autoreleasepool {
                if var data = handle(Data(line.utf8)) {
                    data.append(10)
                    FileHandle.standardOutput.write(data)
                }
            }
        }
    }

    func handle(_ input: Data) -> Data? {
        typealias Obj = [String: Any]
        let request = try? JSONSerialization.jsonObject(with: input) as? Obj
        let requestID: Any = request?["id"] ?? NSNull()
        func reply(_ value: Obj, error: Bool = false) -> Data? {
            try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": requestID, error ? "error" : "result": value] as Obj)
        }
        func invalid(_ code: Int, _ message: String) -> Data? { reply(["code": code, "message": message], error: true) }
        guard let method = request?["method"] as? String else { return invalid(-32700, "Invalid JSON-RPC request") }
        guard request?["id"] != nil else { return nil }
        let params = request?["params"] as? Obj ?? [:]
        let session: Obj = ["type": "string", "description": "Current ride id from ride_stats"]
        func tool(_ name: String, _ detail: String, _ properties: Obj = [:]) -> Obj {
            ["name": name, "description": detail,
             "inputSchema": ["type": "object", "properties": properties, "additionalProperties": false, "required": Array(properties.keys)] as Obj,
             "annotations": ["readOnlyHint": properties.isEmpty, "destructiveHint": false, "openWorldHint": false]]
        }
        func content(_ message: String, error: Bool = false) -> Data? {
            reply(["content": [["type": "text", "text": message]], "isError": error])
        }
        switch method {
        case "initialize":
            let requested = params["protocolVersion"] as? String ?? ""
            let versions = ["2025-11-25","2025-06-18","2025-03-26","2024-11-05"]
            return reply(["protocolVersion": versions.contains(requested) ? requested : versions[0],
                          "serverInfo": ["name": AppIdentity.name, "version": AppIdentity.version], "capabilities": ["tools": ["listChanged": false]]])
        case "ping": return reply([:])
        case "tools/list": return reply(["tools": [
            tool("ride_stats", "Read active cycling stats, 30-second averages for five minutes and upcoming intervals. Only available with AI Trainer enabled."),
            tool("show_hint", "Display one concise coaching cue in openballern. Never controls the trainer. Respect rest and avoid medical advice.",
                 ["ride_id": session, "message": ["type": "string", "minLength": 1, "maxLength": 160]]),
            tool("clear_hint", "Dismiss the current coaching cue.", ["ride_id": session])
        ] + DesignerBridge.tools + ShiftingBridge.tools + HardwareSupportBridge.tools + RideComputerBridge.tools])
        case "tools/call":
            let args = params["arguments"] as? Obj ?? [:]
            if let name = params["name"] as? String, name.hasPrefix("bike_computer_") || name.hasPrefix("hud_") {
                guard RideComputerBridge.tools.contains(where: { $0["name"] as? String == name })
                else { return invalid(-32602, "Unknown tool") }
                guard params["arguments"] == nil || params["arguments"] is Obj
                else { return content("Expected a bike computer arguments object.", error: true) }
                return reply(computer.port.call(name, arguments: args))
            }
            if let name = params["name"] as? String, name.hasPrefix("designer_") {
                guard DesignerBridge.tools.contains(where: { $0["name"] as? String == name })
                else { return invalid(-32602, "Unknown tool") }
                guard params["arguments"] == nil || params["arguments"] is Obj
                else { return content("Expected a design arguments object.", error: true) }
                return reply(designer.call(name, arguments: args))
            }
            if let name = params["name"] as? String, name.hasPrefix("shifting_") {
                guard ShiftingBridge.tools.contains(where: { $0["name"] as? String == name })
                else { return invalid(-32602, "Unknown tool") }
                guard params["arguments"] == nil || params["arguments"] is Obj
                else { return content("Expected a calibration arguments object.", error: true) }
                return reply(shifting.port.call(name, arguments: args))
            }
            if let name = params["name"] as? String, name.hasPrefix("hardware_") {
                guard HardwareSupportBridge.tools.contains(where: { $0["name"] as? String == name })
                else { return invalid(-32602, "Unknown tool") }
                guard params["arguments"] == nil || params["arguments"] is Obj
                else { return content("Expected a hardware support arguments object.", error: true) }
                return reply(hardware.call(name, arguments: args))
            }
            guard let frame = current() else { return content("No active ride with AI Trainer enabled.", error: true) }
            switch params["name"] as? String {
            case "ride_stats":
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                guard let data = try? encoder.encode(frame) else { return content("Metrics unavailable.", error: true) }
                return content(String(decoding: data, as: UTF8.self))
            case "show_hint", "clear_hint":
                guard let ride = args["ride_id"] as? String, UUID(uuidString: ride) == frame.id else {
                    return content("Ride changed. Read ride_stats again.", error: true)
                }
                var text = ""
                if params["name"] as? String == "show_hint" {
                    text = (args["message"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard (1...160).contains(text.count), text.rangeOfCharacter(from: .controlCharacters) == nil
                    else { return content("Use 1–160 characters on one line.", error: true) }
                }
                do {
                    try JSONEncoder().encode(CoachCue(ride: frame.id, created: Date(), message: text)).write(to: cueURL, options: .atomic)
                    return content("Queued for the current HUD.")
                } catch { return content("Could not write hint.", error: true) }
            default: return invalid(-32602, "Unknown tool")
            }
        default: return invalid(-32601, "Method not found")
        }
    }
}
