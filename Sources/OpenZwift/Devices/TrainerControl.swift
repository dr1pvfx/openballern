import Foundation

/// Bluetooth SIG Fitness Machine Service §4.16. One procedure at a time.
/// The GATT write receipt is *not* the FTMS response indication.
struct TrainerControl {
    enum Target: Equatable {
        case erg(Int)
        case simulation(Int) // hundredths of one percent

        // Fixed minimum independent of course, FTP and gear range.
        static let easy: Self = .simulation(-400)

        static func power(watts: Int) -> Self {
            .erg(max(0, min(watts, 1200)))
        }

        static func road(gradePercent: Double, gear: Int, strength: Double = 1) -> Self {
            // Software gears for a fixed cog. Vary load with both gear and
            // incline. The course physics use the unmodified road grade.
            guard gear > 1 else { return .easy }
            let step = Double(min(24, gear) - 12)
            // A small fixed cog needs more load than a conventional cassette.
            // Gear 12 adds 0.9%, gear 24 adds 11.47% at the standard setting.
            let slope = gradePercent.isFinite ? gradePercent : 0
            let terrain = slope > 0 ? 0.55 * slope * pow(1.032, step) : 0.25 * slope
            let offset = 0.9 + 3.65 * (pow(1.12, step) - 1)
            // Taper road resistance in the lowest gears. A lighter range
            // should never make a recovery gear harder.
            let low = min(1.0, Double(gear - 1) / 8)
            let factor = offset > 0 ? min(1.25, max(0.65, strength)) : 1
            let load = min(14, max(-3.9, terrain * low + offset * factor - (1 - low) * 2))
            return .simulation(Int((load * 20).rounded()) * 5)
        }

        func approached(from previous: Self, shift: Bool) -> Self {
            switch self {
            case .erg(let watts):
                let before: Int
                if case .erg(let last) = previous { before = last } else { before = 35 }
                return .erg(min(watts, before + 20))
            case .simulation(let grade):
                let before: Int
                if case .simulation(let last) = previous { before = last } else { before = -400 }
                // A manual shift buys one fast step. Recovery and terrain
                // changes always approach higher loads gradually.
                return .simulation(min(grade, before + (shift ? 200 : 50)))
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

    enum State: Equatable { case idle, requesting, ready, releasing, disconnect }
    private(set) var state = State.idle
    private(set) var message = "Read only"
    private var pending: Command?
    private var sentAt = -Double.infinity
    private var requestedAt = -Double.infinity
    private var lastLoadAt = -Double.infinity
    private var target: Target?
    private(set) var resetAcknowledged = false
    private(set) var applied: Target?
    private enum Run { case stopped, active, paused }
    private var run = Run.stopped
    private var manualShift = false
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

    mutating func set(_ target: Target, now: TimeInterval, shift: Bool = false) {
        guard state == .ready else { return }
        // Never queue a higher target across Start, Resume, or a pending
        // unload. A fresh request must follow the trainer's acknowledgement.
        let starting = run != .active || applied == nil || pending == .pause || pending == .set(.easy)
        let desired: Target = starting ? .easy : target
        manualShift = desired != .easy && (shift || (manualShift && self.target == desired))
        self.target = desired
        attemptedUnload = false
        requestedAt = now
    }

    mutating func pause() {
        target = nil
        manualShift = false
    }

    mutating func release(_ reason: String = "Read only") {
        guard state == .ready || state == .requesting else { return }
        if state == .requesting, pending == nil {
            self = Self()
            return
        }
        target = nil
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

    mutating func next(now: TimeInterval, powerFresh: Bool) -> Command? {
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
                    guard let applied, applied != target,
                          now - lastLoadAt >= (manualShift ? 0.075 : 0.4) else { return nil }
                    command = .set(target.approached(from: applied, shift: manualShift))
                    manualShift = false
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
        pending = command
        sentAt = now
        return command
    }

    mutating func indication(_ data: Data) {
        let response = Array(data)
        guard let command = pending, response.count >= 3, response[0] == 0x80,
              response[1] == command.packet.first else { return }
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
            return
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
            guard state == .ready else { return }
            switch target {
            case .erg(let watts): message = "ERG · \(watts) W"
            case .simulation: message = "Simulation · 24 gears"
            }
        }
    }
}
