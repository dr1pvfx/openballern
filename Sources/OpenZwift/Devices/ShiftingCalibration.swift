import Combine
import CoreFoundation
import Foundation

struct ShiftingDrivetrain: Codable, Equatable {
    var trainer = ""
    var cog = ""
    var chainringTeeth = 0
    var cogTeeth = 0

    static func model(_ text: String) -> String? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " ._()+/-"))
        guard (1...80).contains(cleaned.utf8.count),
              cleaned.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return cleaned
    }

    var shareable: Self? {
        guard let trainer = Self.model(trainer), let cog = Self.model(cog),
              (20...80).contains(chainringTeeth), (8...60).contains(cogTeeth) else { return nil }
        return Self(trainer: trainer, cog: cog, chainringTeeth: chainringTeeth, cogTeeth: cogTeeth)
    }
}

struct ShiftingProfile: Codable, Equatable {
    var tuning = ShiftingTuning.standard
    var drivetrain = ShiftingDrivetrain()
    var enabled = false

    static func load(for device: UUID, defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key(device)),
              var profile = try? JSONDecoder().decode(Self.self, from: data),
              let validated = ShiftingTuning.standard.updating(profile.tuning.changes)
        else { return Self() }
        profile.tuning = validated
        return profile
    }

    func save(for device: UUID, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key(device))
    }

    private static func key(_ device: UUID) -> String { "ShiftingProfile.v1.\(device)" }
}

struct ShiftingMeasurement: Codable, Equatable {
    let watts: Int
    let rpm: Int
}

enum ShiftingFeel: String, Codable, CaseIterable {
    case good, tooHard, tooSoft, tooSlow, tooAbrupt, noChange, reversed, other

    var label: String {
        switch self {
        case .good: return "Good"
        case .tooHard: return "Too hard"
        case .tooSoft: return "Too easy"
        case .tooSlow: return "Too slow"
        case .tooAbrupt: return "Too abrupt"
        case .noChange: return "No change"
        case .reversed: return "Felt reversed"
        case .other: return "Other"
        }
    }
}

struct ShiftingTrial: Codable, Equatable, Identifiable {
    let id: Int
    let fromGear: Int
    let toGear: Int
    let testGrade: Double
    let fromLoad: Int
    let toLoad: Int
    let before: ShiftingMeasurement
    var after: ShiftingMeasurement?
    var ackMS: Int?
    var feel: ShiftingFeel?
}

/// Measure distinct power and cadence packets under a settled command. Using
/// the timer's current readings alone would count each BLE report repeatedly.
struct ShiftingWindow {
    private var samples: [(when: TimeInterval, value: ShiftingMeasurement)] = []
    private var lastPower = -Double.infinity
    private var lastCadence = -Double.infinity

    mutating func add(now: TimeInterval, since: TimeInterval = -.infinity,
                      watts: Int, rpm: Int, powerAt: TimeInterval, cadenceAt: TimeInterval) {
        samples.removeAll { now - $0.when > 4 }
        guard powerAt > max(since, lastPower), cadenceAt > max(since, lastCadence) else { return }
        lastPower = powerAt
        lastCadence = cadenceAt
        samples.append((now, ShiftingMeasurement(watts: watts, rpm: rpm)))
    }

    var average: ShiftingMeasurement? {
        guard samples.count >= 3, let first = samples.first, let last = samples.last,
              last.when - first.when >= 1.5 else { return nil }
        return ShiftingMeasurement(watts: samples.reduce(0) { $0 + $1.value.watts } / samples.count,
                                   rpm: samples.reduce(0) { $0 + $1.value.rpm } / samples.count)
    }
}

struct ShiftingSubmission: Encodable, Equatable {
    let id: UUID
    let version = 1
    let appVersion = AppIdentity.version
    let drivetrain: ShiftingDrivetrain
    let parameters: [String: Double]
    let trials: [ShiftingTrial]

    // Send only the reviewed device and measured shifts. There is no ride,
    // account, Bluetooth or MCP session identifier in the payload.
    private enum CodingKeys: String, CodingKey {
        case id, version, appVersion, drivetrain, parameters, trials
    }

    func upload() async throws {
        struct Receipt: Decodable { let ok: Bool }
        let server = OnlineServer(OnlineServer.suggested)!
        var request = server.request("/v1/shifting-calibrations")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(self)
        let client = URLSession.multiplayerSession()
        defer { client.finishTasksAndInvalidate() }
        let (data, response) = try await client.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw OnlineError.badResponse }
        switch http.statusCode {
        case 200 where data.count <= 1024 && (try? JSONDecoder().decode(Receipt.self, from: data).ok) == true:
            return
        case 400: throw OnlineError.message("The server rejected this calibration.")
        case 429: throw OnlineError.message("Too many submissions. Wait a minute before retrying.")
        case 404, 405: throw OnlineError.message("The server does not have calibration uploads yet.")
        case 500...599: throw OnlineError.message("Calibration storage is unavailable. Try again shortly.")
        default: throw OnlineError.badResponse
        }
    }
}

@MainActor
final class ShiftingCalibration: ObservableObject, Identifiable {
    @Published private(set) var draft: ShiftingTuning
    @Published private(set) var enabled: Bool
    @Published var drivetrain: ShiftingDrivetrain
    @Published var testGrade = 0
    @Published var startingGear = 8
    @Published private(set) var gear = 1
    @Published private(set) var testing = false
    @Published private(set) var canShift = false
    @Published private(set) var status = "Warm up, then start a short test."
    @Published private(set) var trials: [ShiftingTrial] = []
    @Published private(set) var mcpReady = false

    let ftp: Int
    let device: UUID
    private(set) var sessionID = UUID()
    private(set) var revision = 0
    private let bridge: ShiftingBridge
    private var port: CFMessagePort?
    private weak var devices: BikeDevices?
    private var gate = SpinUp()
    private var tuning = ShiftingTuning.standard
    private var grade = 0.0
    private var target = TrainerControl.Target.easy
    private var window = ShiftingWindow()
    private var settledAt: TimeInterval?
    private var pending: ShiftingTrial?
    private var shiftedAt = 0.0
    private var nextTrial = 0
    private var readyBefore: ShiftingMeasurement?
    private var controlDeadline = 0.0
    private var sawControl = false

    init(devices: BikeDevices, device: UUID, ftp: Int, bridge: ShiftingBridge = .init()) {
        self.devices = devices
        self.device = device
        self.ftp = ftp
        self.bridge = bridge
        let profile = ShiftingProfile.load(for: device)
        draft = profile.tuning
        enabled = profile.enabled
        drivetrain = profile.drivetrain
    }

    func open() {
        guard port == nil else { return }
        sessionID = UUID()
        let currentID = sessionID
        guard let listener = bridge.port.listen(nonce: sessionID, handle: { [weak self] name, args in
                  guard let self, self.sessionID == currentID, self.bridge.port.current == currentID else { return LocalToolPort.failure("Fine-tuning closed.") }
                  return self.runTool(name, args)
              }) else {
            status = "Local MCP is unavailable. You can continue manually."
            return
        }
        do {
            try bridge.port.publish(sessionID)
            port = listener
            mcpReady = true
        } catch {
            CFMessagePortInvalidate(listener)
            status = "Local MCP is unavailable. You can continue manually."
        }
    }

    func close() {
        stop()
        disconnectMCP()
    }

    func disconnectMCP() {
        if let port {
            CFMessagePortInvalidate(port)
            bridge.port.withdraw(sessionID)
            self.port = nil
        }
        mcpReady = false
    }

    deinit {
        if let port {
            CFMessagePortInvalidate(port)
            bridge.port.withdraw(sessionID)
        }
    }

    @discardableResult
    func patch(_ changes: [String: Double]) -> Bool {
        guard !testing, let next = draft.updating(changes) else { return false }
        if draft != next { draft = next; revision += 1 }
        return true
    }

    func resetDraft() {
        guard !testing else { return }
        draft = .standard
        revision += 1
    }

    func save(enabled: Bool) {
        guard !testing, let devices, devices.trainerID == device else { return }
        let profile = ShiftingProfile(tuning: draft, drivetrain: drivetrain, enabled: enabled)
        devices.saveShifting(profile, for: device)
        self.enabled = enabled
        status = enabled ? "Fine-tuning saved for this trainer." : "Standard shifting selected for this trainer."
    }

    func start() {
        guard !testing, (1...24).contains(startingGear), (-3...8).contains(testGrade) else { return }
        guard let devices, devices.beginShiftingTest(self) else {
            status = "Connect a controllable trainer and pedal steadily before starting."
            return
        }
        if tuning != draft { trials.removeAll() }
        tuning = draft
        grade = Double(testGrade)
        gear = 1
        gate = SpinUp()
        window = ShiftingWindow()
        settledAt = nil
        sawControl = false
        controlDeadline = ProcessInfo.processInfo.systemUptime + 6
        testing = true
        revision += 1
        status = "Spin steadily to start at easy load."
    }

    func stop(_ message: String = "Test stopped. You can rate the last shift or edit the draft.") {
        guard testing else { return }
        testing = false
        canShift = false
        readyBefore = nil
        pending = nil
        revision += 1
        devices?.endShiftingTest(self)
        status = message
    }

    func tick(now: TimeInterval, applied: TrainerControl.Target?, easy: Bool) {
        guard testing, let devices else { return }
        guard devices.trainerID == device, let watts = devices.watts, let rpm = devices.cadence,
              now - devices.powerAt <= 2.2, now - devices.cadenceAt <= 2.2
        else { stop("Sensor signal lost. Trainer control released."); return }
        if !devices.controlling {
            if sawControl || now >= controlDeadline || !devices.requestingControl {
                stop(devices.controlStatus)
            }
            return
        }
        sawControl = true

        let wasEasing = gate.easing
        if gate.update(now: now, cadenceAt: devices.cadenceAt, acknowledged: easy, power: watts, rpm: rpm) {
            if wasEasing { devices.setShiftingTestTarget(.easy, tuning: tuning) }
            else { stop("Cadence fell. Trainer control released.") }
            return
        }
        if wasEasing {
            gear = startingGear
            target = road(gear)
            status = "Hold your cadence while the starting gear settles."
        }
        devices.setShiftingTestTarget(target, tuning: tuning)

        if applied == target {
            acknowledge(target: applied, now: now)
            window.add(now: now, since: settledAt ?? now, watts: watts, rpm: rpm,
                       powerAt: devices.powerAt, cadenceAt: devices.cadenceAt)
        }
        let wasMeasuring = pending != nil
        if var trial = pending {
            if let settledAt, (0...15).contains(settledAt - shiftedAt) {
                if trial.fromLoad != trial.toLoad { trial.ackMS = Int((settledAt - shiftedAt) * 1000) }
                if now - settledAt >= 3, let after = window.average {
                    trial.after = after
                    finish(trial)
                }
            }
            if pending != nil, now - shiftedAt >= 15 {
                finish(trial)
                stop("Shift measurement timed out. Trainer control released.")
                return
            }
        }
        readyBefore = pending == nil ? window.average : nil
        let ready = readyBefore != nil
        if canShift != ready {
            canShift = ready
            if ready && !wasMeasuring {
                status = "Ready. Shift one gear, then hold your cadence."
            }
        }
    }

    func acknowledge(target applied: TrainerControl.Target?, now: TimeInterval) {
        if testing, settledAt == nil, !gate.easing, applied == target { settledAt = now }
    }

    func shift(_ direction: Int) {
        guard testing, pending == nil, let devices, let before = readyBefore,
              direction == -1 || direction == 1, (1...24).contains(gear + direction)
        else { return }
        let previous = gear
        let previousTarget = target
        gear += direction
        target = road(gear)
        nextTrial += 1
        pending = ShiftingTrial(id: nextTrial, fromGear: previous, toGear: gear, testGrade: grade,
                               fromLoad: previousTarget.simulationGrade!, toLoad: target.simulationGrade!, before: before)
        shiftedAt = ProcessInfo.processInfo.systemUptime
        settledAt = nil
        window = ShiftingWindow()
        readyBefore = nil
        canShift = false
        status = "Hold your cadence for the post-shift sample."
        devices.setShiftingTestTarget(target, tuning: tuning, shift: true)
    }

    private func road(_ gear: Int) -> TrainerControl.Target {
        .road(gradePercent: grade, gear: gear, tuning: tuning)
    }

    private func finish(_ trial: ShiftingTrial) {
        pending = nil
        trials = Array((trials + [trial]).suffix(12))
        revision += 1
        status = "Rate that shift, then repeat in either direction."
    }

    @discardableResult
    func rate(_ id: Int, _ feel: ShiftingFeel) -> Bool {
        guard let index = trials.firstIndex(where: { $0.id == id }) else { return false }
        trials[index].feel = feel
        revision += 1
        return true
    }

    var currentMeasurement: ShiftingMeasurement? {
        guard let devices, devices.trainerID == device, let watts = devices.watts, let rpm = devices.cadence else { return nil }
        return ShiftingMeasurement(watts: watts, rpm: rpm)
    }

    var trialsMatchDraft: Bool { tuning == draft }
    var canShare: Bool { !testing && trialsMatchDraft && drivetrain.shareable != nil && trials.contains { $0.feel != nil } }

    func submission(id: UUID = UUID()) -> ShiftingSubmission? {
        guard canShare, let drivetrain = drivetrain.shareable else { return nil }
        return ShiftingSubmission(id: id, drivetrain: drivetrain, parameters: draft.values,
                                  trials: trials.filter { $0.feel != nil })
    }
}
