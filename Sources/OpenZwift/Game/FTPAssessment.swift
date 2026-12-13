import Foundation

/// A ramp measures a rider who may have no useful FTP setting yet. Even the
/// warm-up is fixed so an old profile cannot silently change the protocol.
enum RampProtocol: String, CaseIterable {
    case standard = "Standard"
    case lite = "Lite"

    var increment: Int { self == .standard ? 20 : 10 }
    var start: Int { 5 * increment }
    var warmup: Int { start - increment }
    var blocks: [Interval] {
        let first = Interval("Warm up", 300, warmup, absolute: true)
        return [first] + (0..<36).map {
            Interval("Ramp \($0 + 1)", 60, start + $0 * increment, absolute: true)
        }
    }
}

struct FTPAssessment {
    private struct Segment {
        var seconds: Double
        let power: Int
    }

    private var segments = [Segment]()
    private var head = 0
    private var seconds = 0.0
    private var joules = 0.0
    private var bestMinute: Double?
    private(set) var interrupted = false

    mutating func interrupt() { interrupted = true }

    /// The caller splits each frame at the actual start/end of the measured
    /// effort. Weight by time, independent of packet frequency and frame rate.
    mutating func measure(_ mode: Mode, power: Int?, duration: Double) {
        guard !interrupted, mode.isTest, duration.isFinite, duration > 0 else { return }
        guard let power, (0...4000).contains(power) else { interrupt(); return }
        if mode == .twenty {
            joules += Double(power) * duration
            seconds += duration
            return
        }

        // Integrate a rolling 60 s window. Its peak can fall between whole
        // seconds, at either an incoming or an outgoing power change.
        if segments.last?.power == power {
            segments[segments.count - 1].seconds += duration
        } else {
            segments.append(Segment(seconds: duration, power: power))
        }
        let fill = min(duration, max(0, 60 - seconds))
        seconds += fill
        joules += Double(power) * fill
        guard seconds >= 60 - 1e-8 else { return }
        bestMinute = max(bestMinute ?? 0, joules)
        var remaining = duration - fill
        while remaining > 1e-10 {
            let removed = min(segments[head].seconds, remaining)
            joules += Double(power - segments[head].power) * removed
            remaining -= removed
            segments[head].seconds -= removed
            if segments[head].seconds < 1e-10 { head += 1 }
            bestMinute = max(bestMinute ?? 0, joules)
        }
        if head >= 128 && head * 2 >= segments.count {
            segments.removeFirst(head)
            head = 0
        }
    }

    private func average(_ mode: Mode) -> Double? {
        guard !interrupted else { return nil }
        if mode == .ramp { return bestMinute.map { $0 / 60 } }
        if mode == .twenty && seconds >= 1200 - 1e-7 { return joules / 1200 }
        return nil
    }

    func estimate(_ mode: Mode) -> Int? {
        guard let measured = average(mode) else { return nil }
        let watts = Int((measured * (mode == .ramp ? 0.75 : 0.95) + 1e-8).rounded())
        return Rider.ftpRange.contains(watts) ? watts : nil
    }

    func note(_ mode: Mode) -> String {
        if interrupted { return "Test interrupted · A continuous effort is required." }
        guard let value = average(mode) else {
            return mode == .ramp ? "Complete at least 60 seconds after the warm-up."
                                 : "Complete the full 20-minute effort for a result."
        }
        guard estimate(mode) != nil else { return "Estimate outside the supported 40–600 W range." }
        let power = Int((value + 1e-8).rounded())
        return mode == .ramp ? "Best 60 s · \(power) W × 75%" : "20 min average · \(power) W × 95%"
    }
}
