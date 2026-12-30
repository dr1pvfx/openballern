#if os(macOS) && arch(arm64)
import Foundation

/// Snapshot only the facts needed for this decision. No names, coordinates,
/// interval labels, account data or full recording cross the actor boundary.
struct CoachRequest {
    let fallback: String
    let previous: String?
    let guidance: String
    let context: String
    let checkIn: Bool
    let concern: Bool

    enum Feeling: String { case comfortable, tooHard, tooEasy }

    static func struggling(_ ride: Ride) -> Bool {
        guard let target = ride.target, ride.blockElapsed + 1e-7 >= 30,
              ride.watts > 0, ride.rpm != 0, let mean = ride.recentPower(seconds: 30) else { return false }
        let samples = ride.points.suffix(30)
        guard samples.allSatisfy({ $0.erg == target }) else { return false }
        let cadence = samples.compactMap(\.cadence)
        return mean * 100 < target * 92 || (cadence.count == 30 && cadence.reduce(0, +) < 58 * 30)
    }

    init(ride: Ride, feeling: Feeling?, previous: String?, ask: Bool) {
        self.previous = previous
        let target = ride.target
        let recent = ride.points.suffix(30)
        let rpm = recent.compactMap(\.cadence)
        let fullCadence = rpm.count == 30 ? rpm.reduce(0, +) / 30 : nil
        let recentW = ride.recentPower(seconds: 30)
        let stable = recent.count == 30 && ride.blockElapsed + 1e-7 >= 30 && recent.allSatisfy { $0.erg == target }
        let below = stable && target.map { (recentW ?? 0) * 100 < $0 * 92 } == true
        let slow = (stable || ride.current == nil) && fullCadence.map { $0 < 58 } == true
        let stopped = ride.watts == 0 || ride.rpm == 0
        concern = below || slow || stopped
        let remaining = ride.current.map { $0.seconds - Int(ride.blockElapsed + 1e-7) }
        checkIn = !ride.mode.isTest && !stopped && (remaining ?? 60) >= 45 &&
            (ride.current == nil || stable) && (ask || concern)
        let focus = ride.trainingFocus
        let five = ride.lastFiveMinutes
        let span = min(300, ride.points.count)
        let recentMean = ride.recentPower(seconds: span)
        func value(_ n: Int?) -> String { n.map(String.init) ?? "unknown" }
        func watts(_ step: Interval) -> Int {
            step.percent == 0 ? 0 : step.watts(ftp: ride.rider.ftp, bias: ride.bias)
        }
        let upcoming = ride.blocks.dropFirst(ride.index + 1)
        let timeline = upcoming.prefix(5).map { "\($0.seconds)s@\(watts($0))W" }.joined(separator: ", ")
        let planned = ride.blocks.reduce(0) { $0 + $1.seconds }
        let left = upcoming.reduce(remaining ?? 0) { $0 + $1.seconds }
        let recentMetrics = stride(from: 0, to: span, by: 30).reversed().map { end -> String in
            let points = ride.points.dropLast(end).suffix(min(30, span - end))
            let metrics = points.reduce(into: RideMetrics()) { $0.record($1) }
            return "\(points.reduce(0) { $0 + $1.watts } / points.count)/\(value(metrics.averageCadence))/\(value(metrics.averageHeart))"
        }
        let history = Self.history(ride.points)
        let completed = ride.workoutStats.map { "Finished workout in \($0.duration)s averaging \($0.average) W. Now free riding." } ?? ""
        context = """
        \(ride.source.rawValue), \(ride.mode.rawValue), goal \(focus?.rawValue ?? ride.mode.rawValue), FTP \(ride.rider.ftp) W.
        Ride so far: \(Int(ride.elapsed))s, \(Int(ride.distance))m, ascent \(Int(ride.ascent))m, \(Int(ride.joules / 1000))kJ. \
        Mean \(ride.meanPower) W, \(value(ride.metrics.averageCadence)) rpm, \(value(ride.metrics.averageHeart)) bpm. Peaks \(ride.peak) W, \(value(ride.metrics.peakHeart)) bpm.
        \(history)
        Last \(span)s mean \(value(recentMean)) W, \(value(five.averageCadence)) rpm, \(value(five.averageHeart)) bpm. \
        W/rpm/bpm in 30s bins, oldest first (first may be short): \(recentMetrics.joined(separator: " ")).
        Now \(ride.watts) W, \(value(ride.rpm)) rpm, \(value(ride.heart)) bpm, 1 min HR change \(value(ride.heartChangePerMinute)) bpm, grade \(Int(ride.grade.rounded()))%.
        \(target.map { "Automatic ERG \($0) W" } ?? "Self-paced, gear \(ride.gear)"), HR goal \(value(ride.heartGoal)). \
        Plan \(planned)s, \(left)s left, \(100 + ride.bias)% intensity. Step \(ride.current == nil ? 0 : ride.index + 1)/\(ride.blocks.count), \(value(remaining))s left. \
        Next steps (0W=self-paced): \(timeline). Highest later target \(upcoming.map(watts).max() ?? 0) W.
        \(completed)
        Last rider report: \(feeling?.rawValue ?? "none").
        """

        // A safe offline fallback is separate from the prompt and decoder.
        if stopped {
            fallback = "Pause if you need a break. Give yourself time to settle before resuming."
            guidance = "The rider has stopped."
        } else if below, let recentW, let target {
            fallback = "You averaged \(recentW) W over 30 s against \(target) W. Let ERG manage the load. Pause if needed."
            guidance = "The last thirty seconds were below the same ERG target."
        } else if slow, let fullCadence {
            fallback = "You averaged \(fullCadence) rpm over 30 s. Take a break if the pedals feel heavy."
            guidance = "Cadence has stayed low."
        } else if let target {
            let goal = focus.map { "\($0.rawValue) · " } ?? ""
            let line = "\(goal)ERG target \(target) W. Let the trainer handle resistance and find a comfortable rhythm."
            fallback = previous == line ? "Your ride average is \(ride.meanPower) W. Relax your shoulders and check your breathing." : line
            if ride.mode.isTest {
                guidance = "FTP assessment. Focus only on relaxed form, without pacing advice."
            } else if feeling == .tooHard {
                guidance = "Use the earlier report of difficulty to shape a gentle suggestion to rest."
            } else if let next = upcoming.first, next.percent > 0, watts(next) < target, ride.pulseStatus == nil {
                guidance = "Relate your tip to the lighter interval coming next."
            } else if target * 4 <= ride.rider.ftp * 3 {
                guidance = "This is a planned lighter effort. Help the rider relax their grip or settle their breathing."
            } else {
                guidance = "Relate your tip to conserving energy through this working interval."
            }
        } else {
            fallback = "Your ride average is \(ride.meanPower) W. Relax your shoulders and check your breathing."
            if ride.mode.isTest {
                guidance = "FTP assessment. Give a gentle posture cue only."
            } else if ride.workoutStats != nil {
                guidance = "Relate the tip to unwinding after the completed workout."
            } else if span == 300, let recentMean, recentMean * 10 < ride.meanPower * 9 {
                guidance = "The last five minutes have been lighter than the ride average. Relate your tip to the earlier effort."
            } else if span == 300, let recentMean, recentMean * 10 > ride.meanPower * 11 {
                guidance = "The last five minutes have been stronger than the ride average. Relate your tip to this change in effort."
            } else {
                guidance = "Consider the full ride so far and help the rider find a sustainable rhythm."
            }
        }
    }

    /// The plan alone cannot reconstruct skipped steps, earlier bias changes
    /// or a transition to free riding. Use the actual one-second recordings.
    private static func history(_ points: [RidePoint]) -> String {
        guard points.count > 300 else { return "The recent samples below cover the entire ride." }
        let phases = (0..<4).map { phase -> String in
            let start = points.count * phase / 4
            let end = points.count * (phase + 1) / 4
            var metrics = RideMetrics()
            var watts = 0, target = 0, controlled = 0
            for point in points[start..<end] {
                metrics.record(point)
                watts += point.watts
                if let erg = point.erg {
                    target += erg
                    controlled += 1
                }
            }
            let count = end - start
            let control = controlled == 0 ? "self-paced" : "ERG mean \(target / controlled) W for \(controlled)s"
            let cadence = metrics.averageCadence.map(String.init) ?? "unknown"
            let heart = metrics.averageHeart.map(String.init) ?? "unknown"
            return "\(start)-\(end)s: \(watts / count) W, \(cadence) rpm, \(heart) bpm, \(control)"
        }
        return "Full ride, successive quarters (means): " + phases.joined(separator: "; ")
    }

    func messages(retry: Bool) -> (system: String, user: String) {
        let avoid = concern ? nil : previous.flatMap { CoachMessage($0, resting: false)?.topic }
        let system = """
        You are an indoor cycling coach. Speak to the rider in one original English sentence.
        Base your tip on the ride history, workout goal, rider feedback and upcoming efforts. Planned recovery is normal.
        The trainer handles ERG automatically. Never ask for more effort, speed, gear shifts or target changes.
        No health claims, diagnoses, numbers, units, controls, questions or formatting.
        \(avoid.map { "Pick a different topic from the last tip about \($0)." } ?? "")
        """
        let user = """
        \(context)
        \(concern ? "Invite the rider to rest now. Use the word break. Do not give pacing advice." : "Give one gentle, practical tip about posture or rhythm for this part of the ride.")
        \(guidance)
        \(retry ? "Use very simple words. Keep it under ten words." : "Use eight to sixteen words.")
        Only output the tip, ending in a period.
        """
        return (system, user)
    }

    func prompt(retry: Bool) -> String {
        let (system, user) = messages(retry: retry)
        return """
        <|im_start|>system
        \(system)<|im_end|>
        <|im_start|>user
        \(user)<|im_end|>
        <|im_start|>assistant

        """
    }

    func validate(_ draft: String, retry: Bool) -> CoachMessage? {
        guard let cue = CoachMessage(draft, resting: concern, previous: previous),
              !prompt(retry: retry).localizedCaseInsensitiveContains(cue.text) else { return nil }
        return cue
    }
}

/// A proposal previews exactly one existing workout shift. On approval the
/// game recalculates it and requires equality, including the original step.
struct CoachAdjustment: Equatable {
    let direction, intensity, fromWatts, toWatts: Int
    let step: Int

    init?(ride: Ride, feeling: CoachRequest.Feeling) {
        guard ride.mode == .workout, !ride.finished, let current = ride.current,
              let target = ride.target, ride.pulseStatus == nil, ride.heartGoal == nil,
              ride.blockElapsed + 1e-7 >= 30, Double(current.seconds) - ride.blockElapsed > 20,
              ride.watts > 0, (ride.rpm ?? 0) >= 35, feeling != .comfortable else { return nil }
        let recent = ride.points.suffix(30)
        guard recent.count == 30, recent.allSatisfy({ $0.erg == target }) else { return nil }
        direction = feeling == .tooHard ? -1 : 1
        var preview = ride
        preview.shift(direction)
        guard let next = preview.target, next != target, preview.bias - ride.bias == 5 * direction else { return nil }
        if feeling == .tooEasy {
            // Power above target does not mean the workout is too easy.
            // Only offer a small increase during a settled working interval.
            let focus = ride.trainingFocus
            let endurance = focus == .aerobic && current.seconds >= 600 &&
                target * 5 >= ride.rider.ftp * 3 && next * 4 <= ride.rider.ftp * 3
            guard ride.bias < 5, focus != .recovery, focus != .pulse,
                  endurance || target * 4 > ride.rider.ftp * 3,
                  (ride.blocks.count == 1 || (ride.index > 0 && ride.index < ride.blocks.count - 1)),
                  (ride.rpm ?? 0) >= 65, abs(ride.watts - target) <= max(5, target / 10),
                  recent.allSatisfy({ ($0.cadence ?? 0) >= 60 && $0.watts > 0 }),
                  let mean = ride.recentPower(seconds: 30), abs(mean - target) <= max(4, target / 20) else { return nil }
        }
        step = ride.index
        intensity = 100 + preview.bias
        fromWatts = target
        toWatts = next
    }

    var question: String {
        "\(direction > 0 ? "Raise" : "Lower") the rest of this workout to \(intensity)%? This target changes from \(fromWatts) W to \(toWatts) W."
    }
}

struct CoachQuestion: Identifiable {
    enum Stage: Equatable { case check, difficulty, confirm(CoachAdjustment) }
    let id = UUID()
    let stage: Stage
    let shown: TimeInterval
    var left: String {
        switch stage {
        case .check: return "Feels off"
        case .difficulty: return "Too hard"
        case .confirm: return "Keep"
        }
    }
    var right: String {
        switch stage {
        case .check: return "Feels right"
        case .difficulty: return "Too easy"
        case .confirm: return "Apply"
        }
    }
}
#endif
