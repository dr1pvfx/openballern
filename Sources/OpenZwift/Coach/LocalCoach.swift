#if os(macOS) && arch(arm64)
import Foundation

/// Snapshot only the facts needed for this decision. No names, coordinates,
/// interval labels, account data or full recording cross the actor boundary.
struct CoachRequest {
    let fallback: String
    let previous: String?
    let guidance: String
    let context: String
    let summary: String
    let comparisonLine: String?
    let checkIn: Bool
    let concern: Bool
    let needsRest: Bool
    private let hasNext: Bool
    private let hasRecovery: Bool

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
        needsRest = concern || feeling == .tooHard
        let remaining = ride.current.map { $0.seconds - Int(ride.blockElapsed + 1e-7) }
        checkIn = feeling != .tooHard && !ride.mode.isTest && !stopped && (remaining ?? 60) >= 45 &&
            (ride.current == nil || stable) && (ask || concern)
        let focus = ride.trainingFocus
        let five = ride.lastFiveMinutes
        let span = min(300, ride.points.count)
        let recentMean = ride.recentPower(seconds: span)
        // Show measured values separately. The model never writes the numbers.
        comparisonLine = (span == 300 ? recentMean : recentW).map {
            "Ride avg \(ride.meanPower) W · Last \(span == 300 ? "5 min" : "30 s") \($0) W"
        }
        func value(_ n: Int?) -> String { n.map(String.init) ?? "unknown" }
        func watts(_ step: Interval) -> Int {
            step.percent == 0 ? 0 : step.watts(ftp: ride.rider.ftp, bias: ride.bias)
        }
        let upcoming = ride.blocks.dropFirst(ride.index + 1)
        let timeline = upcoming.prefix(5).map { "\($0.seconds)s@\(watts($0))W" }.joined(separator: ", ")
        let planned = ride.blocks.reduce(0) { $0 + $1.seconds }
        let left = upcoming.reduce(remaining ?? 0) { $0 + $1.seconds }
        let last = recent.reduce(into: RideMetrics()) { $0.record($1) }
        let previousTarget = ride.index > 0 && ride.index <= ride.blocks.count ? watts(ride.blocks[ride.index - 1]) : 0
        let nextTarget = upcoming.first.map(watts) ?? 0
        let lighterNext = nextTarget > 0 && nextTarget < (target ?? 0) && ride.pulseStatus == nil
        let recovery = target.map { previousTarget > $0 && $0 * 4 <= ride.rider.ftp * 3 } ?? false
        hasNext = !upcoming.isEmpty
        hasRecovery = recovery || lighterNext || focus == .recovery
        let (history, trend) = Self.history(ride.points)
        let completed = ride.workoutStats.map { "Finished workout in \($0.duration)s averaging \($0.average) W. Now free riding." } ?? ""
        context = """
        \(ride.mode.rawValue), goal \(focus?.rawValue ?? ride.mode.rawValue), FTP \(ride.rider.ftp) W.
        Ride so far: \(Int(ride.elapsed))s, \(Int(ride.distance))m, \(Int(ride.joules / 1000))kJ. \
        Mean \(ride.meanPower) W, \(value(ride.metrics.averageCadence)) rpm, \(value(ride.metrics.averageHeart)) bpm. Peaks \(ride.peak) W, \(value(ride.metrics.peakHeart)) bpm.
        \(history)
        Last \(span)s mean \(value(recentMean)) W, \(value(five.averageCadence)) rpm, \(value(five.averageHeart)) bpm. \
        Last \(recent.count)s: \(value(recentW)) W, \(value(last.averageCadence)) rpm, \(value(last.averageHeart)) bpm.
        Now \(ride.watts) W, \(value(ride.rpm)) rpm, \(value(ride.heart)) bpm. \
        \(target.map { "Automatic ERG \($0) W" } ?? "Self-paced"). \(ride.heartGoal.map { "HR goal \($0) bpm." } ?? "")
        \(planned > 0 ? "Plan \(planned)s, \(left)s left, \(100 + ride.bias)% intensity. Step \(ride.index + 1)/\(ride.blocks.count), \(value(remaining))s left. Next: \(timeline)." : "")
        \(completed)
        Last rider report: \(feeling?.rawValue ?? "none").
        """
        let comparison: String
        if let recentMean, recentMean * 10 < ride.meanPower * 9 { comparison = "lighter than the ride average" }
        else if let recentMean, recentMean * 10 > ride.meanPower * 11 { comparison = "stronger than the ride average" }
        else { comparison = "close to the ride average" }
        let cadenceNote: String
        if let fullCadence, let mean = ride.metrics.averageCadence {
            cadenceNote = fullCadence < mean - 5 ? "slower than earlier" : (fullCadence > mean + 5 ? "quicker than earlier" : "steady")
        } else { cadenceNote = "unknown" }
        summary = """
        \(focus?.rawValue ?? ride.mode.rawValue) ride. \(target != nil ? "Effort is set automatically." : "Self-paced.")
        \(trend) Recent effort is \(comparison). Cadence is \(cadenceNote).
        """

        // A safe offline fallback is separate from the prompt and decoder.
        if feeling == .tooHard {
            fallback = "You said this felt too hard. Take a break now if you need one."
            guidance = "I told you this feels too hard. Respond with empathy and suggest a short break now."
        } else if stopped {
            fallback = "Pause if you need a break. Give yourself time to settle before resuming."
            guidance = "I have stopped. Reassure me that I can take a break."
        } else if below, let recentW, let target {
            fallback = "You averaged \(recentW) W over 30 s against \(target) W. Let ERG manage the load. Pause if needed."
            guidance = "This effort has become difficult for me. Encourage me to take a short break now."
        } else if slow, let fullCadence {
            fallback = "You averaged \(fullCadence) rpm over 30 s. Take a break if the pedals feel heavy."
            guidance = "My cadence has stayed low. Encourage me to take a break if needed."
        } else if let target {
            let goal = focus.map { "\($0.rawValue) · " } ?? ""
            let line = "\(goal)ERG target \(target) W. Let the trainer handle resistance and find a comfortable rhythm."
            fallback = previous == line ? "Your ride average is \(ride.meanPower) W. Relax your shoulders and check your breathing." : line
            if ride.mode.isTest {
                guidance = "FTP assessment. Focus only on relaxed form, without pacing advice."
            } else if recovery {
                guidance = "I'm in planned recovery after a hard effort. Give me a breathing tip for this recovery."
            } else if lighterNext {
                guidance = "A lighter interval is coming next. Help me keep my hands light on the bars until then."
            } else if ride.index == 0, nextTarget > target {
                guidance = "I'm warming up. Give me a tip about relaxed shoulders during the warm-up."
            } else if target * 4 <= ride.rider.ftp * 3 {
                guidance = "This is a planned lighter effort. Help me relax my grip or settle my breathing."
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
                guidance = "My recent effort is lighter than the ride average. Help me relax after that earlier effort."
            } else if span == 300, let recentMean, recentMean * 10 > ride.meanPower * 11 {
                guidance = "The last five minutes have been stronger than the ride average. Relate your tip to this change in effort."
            } else {
                guidance = "Consider my full ride so far and help me find a sustainable rhythm."
            }
        }
    }

    /// The plan alone cannot reconstruct skipped steps, earlier bias changes
    /// or a transition to free riding. Use the actual one-second recordings.
    private static func history(_ points: [RidePoint]) -> (String, String) {
        guard points.count > 300 else { return ("The recent samples below cover the entire ride.", "Early in the ride.") }
        var averages = [Int]()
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
            averages.append(watts / count)
            let control = controlled == 0 ? "self-paced" : "ERG mean \(target / controlled) W for \(controlled)s"
            let cadence = metrics.averageCadence.map(String.init) ?? "unknown"
            let heart = metrics.averageHeart.map(String.init) ?? "unknown"
            return "\(start)-\(end)s: \(watts / count) W, \(cadence) rpm, \(heart) bpm, \(control)"
        }
        let changes = zip(averages, averages.dropFirst()).map { previous, current in
            current > previous + 10 ? "rose" : current < previous - 10 ? "eased" : "held steady"
        }
        return ("Full ride, successive quarters (means): " + phases.joined(separator: "; "),
                "Across the ride, effort " + changes.joined(separator: ", then ") + ".")
    }

    func messages(retry: Bool) -> (system: String, user: String) {
        let avoid = needsRest ? nil : previous.flatMap { CoachMessage($0, resting: false)?.topic }
        let system = """
        \(retry ? "" : "Background ride data:\n\(context)\n")
        You are a cycling coach speaking directly to the rider. Write one original English sentence.
        Give practical advice in plain words. No data, numbers, equipment or changes to effort.
        \(avoid.map { "Pick a different topic from the last tip about \($0)." } ?? "")
        """
        let user = """
        \(summary)
        \(guidance)
        \(needsRest ? "Include the word break." : "Start with a verb like Relax, Keep or Let.") \(retry ? "Under twelve words." : "Eight to sixteen words.") Only output the sentence.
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
        guard let cue = CoachMessage(draft, resting: needsRest, previous: previous),
              !prompt(retry: retry).localizedCaseInsensitiveContains(cue.text) else { return nil }
        let line = cue.text.lowercased()
        if !hasNext && (line.contains("next interval") || line.contains("next block")) { return nil }
        if !hasRecovery && !needsRest && line.contains("recovery") { return nil }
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
