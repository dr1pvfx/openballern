import Foundation

/// Bluetooth SIG Fitness Machine Service §4.16. One procedure at a time.
/// The GATT write receipt is *not* the FTMS response indication.
struct TrainerControl {
    enum Target: Equatable {
        case erg(Int)
        case simulation(Int) // hundredths of one percent
        case tunedSimulation(Int, rolling: UInt8, drag: UInt8)

        var simulationGrade: Int? {
            switch self {
            case .simulation(let grade), .tunedSimulation(let grade, _, _): return grade
            case .erg: return nil
            }
        }

        static func simulation(_ grade: Int, rolling: UInt8, drag: UInt8) -> Self {
            rolling == 40 && drag == 20 ? .simulation(grade) : .tunedSimulation(grade, rolling: rolling, drag: drag)
        }

        // Fixed minimum independent of course, FTP and gear range.
        static let easy: Self = .simulation(-400)

        static func power(watts: Int) -> Self {
            .erg(max(0, min(watts, 1200)))
        }

        static func road(gradePercent: Double, gear: Int, strength: Double = 1,
                         tuning: ShiftingTuning? = nil) -> Self {
            let profile = tuning ?? .standard
            let grade = profile.grade(gradePercent, gear: gear, strength: tuning == nil ? strength : nil)
            guard grade != -400 else { return .easy }
            return .simulation(grade, rolling: UInt8(profile["rolling"]), drag: UInt8(profile["windDrag"]))
        }

        func approached(from previous: Self, shift: Bool, tuning: ShiftingTuning) -> Self {
            switch self {
            case .erg(let watts):
                let before: Int
                if case .erg(let last) = previous { before = last } else { before = 35 }
                return .erg(min(watts, before + 20))
            case .simulation(let grade):
                return .simulation(min(grade, (previous.simulationGrade ?? -400) + (shift ? tuning.shiftRise : tuning.rampRise)))
            case .tunedSimulation(let grade, let rolling, let drag):
                let limited = min(grade, (previous.simulationGrade ?? -400) + (shift ? tuning.shiftRise : tuning.rampRise))
                return .simulation(limited, rolling: rolling, drag: drag)
            }
        }
    }

    enum Command: Equatable {
        case request, start, pause, stop, reset, set(Target)

        var packet: Data {
            switch self {
            case .request: return Data([0x00])
            case .reset: return Data([0x01])
            case .start: return Data([0x07])
            case .stop: return Data([0x08, 0x01])
            case .pause: return Data([0x08, 0x02])
            case .set(.erg(let watts)):
                return Data([0x05, UInt8(truncatingIfNeeded: watts), UInt8(truncatingIfNeeded: watts >> 8)])
            case .set(.tunedSimulation(let grade, let rolling, let drag)):
                return Data([0x11, 0, 0, UInt8(truncatingIfNeeded: grade),
                             UInt8(truncatingIfNeeded: grade >> 8), rolling, drag])
            case .set(.simulation(let grade)):
                if grade == -400 {
                    // Coasting with no simulated rolling drag or wind.
                    return Data([0x11, 0, 0, 0x70, 0xfe, 0, 0])
                }
                // Zero wind. Crr 0.0040, Cw 0.20 kg/m.
                return Data([0x11, 0, 0, UInt8(truncatingIfNeeded: grade),
                             UInt8(truncatingIfNeeded: grade >> 8), 40, 20])
            }
        }
    }

    struct RideSample {
        let watts, rpm: Int?
        let powerAt, cadenceAt: TimeInterval

        func hasFreshPower(at now: TimeInterval) -> Bool {
            watts != nil && (0...2.2).contains(now - powerAt)
        }

        func hasDrivingCadence(at now: TimeInterval) -> Bool {
            (rpm ?? 0) >= 35 && (0...2.2).contains(now - cadenceAt)
        }

        // A missing cadence packet needn't interrupt simulation when the
        // rider is producing power. ERG must never chase watts at low rpm.
        func permitsLoad(erg: Bool, at now: TimeInterval) -> Bool {
            guard hasFreshPower(at: now) else { return false }
            return hasDrivingCadence(at: now) || (!erg && (watts ?? 0) > 0)
        }
    }

    /// The FTMS acknowledgement confirms the command was accepted. Check
    /// subsequent trainer readings separately to see whether it is holding.
    enum ERGStatus { case normal, resent, offTarget }

    private struct ERGRecovery {
        var status = ERGStatus.normal
        private var lastPower = -Double.infinity
        private var highSince: TimeInterval?
        private var initialRPM = 0
        private var resentAt: TimeInterval?
        private var settledSince: TimeInterval?

        mutating func shouldResend(_ sample: RideSample, target: Int, now: TimeInterval) -> Bool {
            guard let watts = sample.watts, let rpm = sample.rpm, rpm >= 45,
                  (0...2.2).contains(now - sample.powerAt),
                  (0...2.2).contains(now - sample.cadenceAt) else {
                highSince = nil
                settledSince = nil
                return false
            }
            let time = sample.powerAt
            guard time > lastPower else { return false }
            if time - lastPower > 2.2 {
                highSince = nil
                settledSince = nil
            }
            lastPower = time
            let error = watts - target
            if let resentAt {
                // One retry per incident. Only sustained tracking re-arms it.
                if abs(error) <= max(10, target / 10) {
                    if let settledSince {
                        if time - settledSince >= 3 { self = Self() }
                    } else { settledSince = time }
                } else {
                    settledSince = nil
                    if time - resentAt >= 5 { status = .offTarget }
                }
                return false
            }
            // Never chase low power or a cadence collapse with a load command.
            guard error >= max(25, target * 15 / 100) else {
                highSince = nil
                return false
            }
            guard let highSince, abs(rpm - initialRPM) <= 5 else {
                highSince = time
                initialRPM = rpm
                return false
            }
            guard time - highSince >= 5 else { return false }
            status = .resent
            resentAt = now
            return true
        }
    }

    private var recovery = ERGRecovery()
    var ergStatus: ERGStatus { recovery.status }

    enum State: Equatable { case idle, requesting, ready, releasing, disconnect }
    private(set) var state = State.idle
    private(set) var message = "Read only"
    private var pending: Command?
    private var sentAt = -Double.infinity
    private var requestedAt = -Double.infinity
    private var lastLoadAt = -Double.infinity
    private var target: Target?
    private var tuning = ShiftingTuning.standard
    private(set) var resetAcknowledged = false
    private(set) var applied: Target?
    private enum Run { case stopped, active, paused }
    private var run = Run.stopped
    private var queuedShiftAt: TimeInterval?
    private var pendingShiftAt: TimeInterval?
    private var attemptedUnload = false
    private var releaseMessage = "Read only"
    private var releaseBegan: TimeInterval?

    var easyAcknowledged: Bool {
        state == .ready && run == .active && target == .easy && applied == .easy && pending == nil
    }

    mutating func request() {
        guard state == .idle else { return }
        self = Self()
        state = .requesting
        message = "Requesting trainer control…"
    }

    mutating func set(_ target: Target, now: TimeInterval, shift: Bool = false, tuning: ShiftingTuning = .standard) {
        guard state == .ready else { return }
        // Never queue a higher target across Start, Resume, or a pending
        // unload. A fresh request must follow the trainer's acknowledgement.
        let starting = run != .active || applied == nil || pending == .pause || pending == .set(.easy)
        let desired: Target = starting ? .easy : target
        // A terrain refresh can move the requested grade between a Click
        // and the preceding FTMS response. Keep one fast write for that
        // press, unless the new load cancels or reverses the requested step.
        let baseline: Target?
        if case .set(let load) = pending { baseline = load } else { baseline = applied }
        let from = baseline?.simulationGrade ?? -400
        let previousStep = (self.target?.simulationGrade ?? from) - from
        let step = (desired.simulationGrade ?? from) - from
        if desired.simulationGrade == nil || desired == baseline || starting {
            queuedShiftAt = nil
        } else if shift {
            queuedShiftAt = now
        } else if step.signum() != previousStep.signum() || (desired == .easy) != (self.target == .easy) {
            queuedShiftAt = nil
        }
        if self.target != desired { recovery = ERGRecovery() }
        self.target = desired
        self.tuning = tuning
        attemptedUnload = false
        requestedAt = now
    }

    mutating func pause() {
        recovery = ERGRecovery()
        target = nil
        queuedShiftAt = nil
    }

    mutating func release(_ reason: String = "Read only") {
        guard state == .ready || state == .requesting else { return }
        if state == .requesting, pending == nil {
            self = Self()
            return
        }
        recovery = ERGRecovery()
        target = nil
        queuedShiftAt = nil
        state = .releasing
        message = reason == "Read only" ? "Releasing trainer…" : reason
        releaseMessage = reason
    }

    mutating func lost(_ reason: String) {
        self = Self()
        message = reason
    }

    mutating func transportFailed(_ reason: String) {
        // If a procedure is indeterminate, disconnect instead of issuing
        // overlapping procedures or silently keeping control.
        lost(reason)
        state = .disconnect
    }

    mutating func machineStatus(_ code: UInt8) {
        guard state != .idle && state != .disconnect else { return }
        switch code {
        case 0xff:
            lost("Trainer revoked control.")
        case 0x01 where pending != .reset:
            lost("Trainer reset.")
        case 0x02 where pending == .start:
            // An in-flight Start may still be acknowledged after this stop.
            transportFailed("Trainer stopped while starting. Reconnect to retry.")
        case 0x02 where state == .ready && target != nil && pending != .pause:
            // A stop from the trainer itself must override the game's next
            // target. A response to our own stop/pause has no such effect.
            run = .stopped
            release("Trainer stopped. Resume to request control.")
        case 0x03:
            transportFailed("Trainer stopped. Reconnect to retry.")
        default: break
        }
    }

    mutating func next(now: TimeInterval, powerFresh: Bool, ergSample: RideSample? = nil) -> Command? {
        if state == .ready, target != nil, !powerFresh || now - requestedAt > 1.5 {
            release("Ride signal lost. Control released.")
        }
        if state == .releasing {
            if let releaseBegan, now - releaseBegan >= 3 {
                transportFailed("Release timed out. Reconnect the trainer.")
                return nil
            }
            if releaseBegan == nil { releaseBegan = now }
        }
        if pending != nil {
            if now - sentAt > 4 { transportFailed("No trainer response. Reconnect to retry.") }
            return nil
        }
        let command: Command
        switch state {
        case .idle, .disconnect: return nil
        case .requesting: command = .request
        case .releasing:
            // Reset relinquishes control per FTMS §4.16.2.1.
            if run == .active && !attemptedUnload && applied != .easy {
                attemptedUnload = true
                command = .set(.easy)
            } else {
                command = run == .stopped ? .reset : .stop
            }
        case .ready:
            if let target {
                if run != .active {
                    command = .start
                } else if applied == nil || target == .easy {
                    guard applied != .easy else { return nil }
                    command = .set(.easy)
                    lastLoadAt = now
                } else {
                    let isSimulation = target.simulationGrade != nil
                    let manualShift = queuedShiftAt != nil
                    let interval = isSimulation ? (manualShift ? tuning.shiftInterval : tuning.rampInterval) : 0.4
                    guard let applied, now - lastLoadAt >= interval else { return nil }
                    if applied == target {
                        guard case .erg(let watts) = target, let ergSample, ergSample.powerAt > lastLoadAt,
                              recovery.shouldResend(ergSample, target:watts, now:now) else { return nil }
                    }
                    command = .set(target.approached(from: applied, shift: manualShift, tuning: tuning))
                    lastLoadAt = now
                }
            } else if run == .active {
                if applied != .easy && !attemptedUnload {
                    attemptedUnload = true
                    command = .set(.easy)
                } else {
                    command = .pause
                }
            } else { return nil }
        }
        pendingShiftAt = queuedShiftAt
        queuedShiftAt = nil
        pending = command
        sentAt = now
        return command
    }

    /// Time the first acknowledged write, even if a large shift needs
    /// further ramp steps or another press has already changed the target.
    @discardableResult
    mutating func indication(_ data: Data) -> (shiftAt: TimeInterval, sentAt: TimeInterval)? {
        let response = Array(data)
        guard let command = pending, response.count >= 3, response[0] == 0x80,
              response[1] == command.packet.first else { return nil }
        defer { pendingShiftAt = nil }
        pending = nil
        if response[2] != 1 {
            let reason: String
            switch response[2] {
            case 2: reason = "Trainer does not support this mode."
            case 3: reason = "Trainer rejected the target."
            case 5: reason = "Control denied. Close other riding apps."
            default: reason = "Trainer command failed."
            }
            if command == .request || response[2] == 5 {
                lost(reason)
            } else if command == .reset {
                transportFailed(reason)
            } else {
                // A rejected Stop still permits a final Reset attempt.
                if command == .stop { run = .stopped }
                if command == .set(.easy) { attemptedUnload = true }
                if state == .releasing { releaseMessage = reason }
                release(reason)
            }
            return nil
        }
        switch command {
        case .request:
            if state == .requesting {
                state = .ready
                message = "Trainer ready"
            }
        case .start: run = .active
        case .pause, .stop:
            run = command == .pause ? .paused : .stopped
            applied = nil
            if state == .ready { message = "Trainer paused" }
        case .reset:
            lost(releaseMessage)
            resetAcknowledged = true
        case .set(let target):
            applied = target
            guard state == .ready else { return nil }
            switch target {
            case .erg(let watts): message = "ERG · \(watts) W"
            case .simulation, .tunedSimulation: message = "Simulation · 24 gears"
            }
            if let pendingShiftAt { return (pendingShiftAt, sentAt) }
        }
        return nil
    }
}
