#if os(macOS) && arch(arm64)
import Foundation

/// Snapshot only the facts needed for this decision. No names, coordinates,
/// interval labels, account data or full recording cross the actor boundary.
struct CoachRequest {
    let fallback: String
    private let memory: CoachMemory
    let manualChange: WorkoutIntensityChange?
    let guidance: String
    private let tip: (when: String, focus: String)?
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
        self.init(ride: ride, feeling: feeling, memory: CoachMemory(previous: previous), ask: ask)
    }

    init(ride: Ride, feeling: Feeling?, memory: CoachMemory, ask: Bool) {
        self.memory = memory
        manualChange = memory.pendingChange(in: ride)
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
        let powerLine = (span == 300 ? recentMean : recentW).map {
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
        let priorRPM = Self.priorCadence(ride, stable: stable)
        let past = memory.past
        let adjustments = ride.intensityChanges.suffix(4).map { shift in
            "\(shift.second)s \(shift.source.rawValue) \(100 + shift.fromBias)% to \(100 + shift.toBias)%"
        }.joined(separator: ", ")
        if let change = manualChange {
            comparisonLine = "Manual \(100 + change.fromBias)% → \(100 + change.toBias)% · \(ride.watts) W"
        } else if let priorRPM, let fullCadence {
            comparisonLine = "Last 30 s \(fullCadence) rpm · Prior effort \(priorRPM) rpm"
        } else if let stats = ride.workoutStats, let past, past.sameWorkout {
            comparisonLine = "Workout \(stats.average) W · Usual \(past.typicalWatts) W"
        } else {
            comparisonLine = powerLine
        }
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
        \(past?.context ?? "")
        \(adjustments.isEmpty ? "" : "Recent workout changes: " + adjustments)
        \(priorRPM.map { "At this point in the previous matching effort, cadence averaged \($0) rpm for 30s." } ?? "")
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

        // Prefer a technique that has not been used recently. Give the model
        // the situation and a focus, never a sentence to select or complete.
        var goal: (when: String, focus: String)?
        func tip(_ situation: String, _ phase: String, _ preferences: [CoachTopic]) -> String {
            let topic = memory.choose(preferences)
            let aim: String
            switch topic {
            case .shoulders: aim = "relaxed shoulders"
            case .grip: aim = "relaxing your grip on the bars"
            case .breathing: aim = "calm, even breathing"
            case .elbows: aim = "softly bent elbows"
            case .pedaling: aim = "smooth, even pedal strokes"
            case .hips: aim = "steady hips"
            case .jaw: aim = "a relaxed jaw"
            case .posture: aim = "relaxed posture"
            case .rest: aim = "taking a break"
            }
            goal = (phase, aim)
            return situation
        }
        let prior = past?.sameWorkout == true ? "I've completed this workout before. " : ""
        // A safe offline fallback is separate from the prompt and decoder.
        if feeling == .tooHard {
            fallback = "You said this felt too hard. Take a break now if you need one."
            guidance = "I told you this feels too hard. Respond with empathy and suggest a short break now."
        } else if stopped {
            fallback = "Pause if you need a break. Give yourself time to settle before resuming."
            guidance = "I have stopped. Reassure me that I can take a break."
        } else if below, let recentW, let target {
            fallback = "You averaged \(recentW) W over 30 s against \(target) W. Let ERG manage the load. Pause if needed."
            guidance = "This effort looks tough. Respond with empathy and suggest a short break now."
        } else if slow, let fullCadence {
            fallback = "You averaged \(fullCadence) rpm over 30 s. Take a break if the pedals feel heavy."
            guidance = "Suggest a short break now if the pedals feel heavy. No explanation."
        } else if let change = manualChange {
            let direction = change.lowered ? "lowered" : "raised"
            fallback = "You \(direction) the workout to \(100 + change.toBias)%. Check how your breathing feels at this setting."
            let reductions = ride.intensityChanges.reversed().prefix { $0.step == change.step && $0.source == .manual && $0.lowered }
            let timing = change.lowered ? (reductions.count > 1 ? "after easing back again" : "as the effort eases") :
                "as you settle into the new effort"
            guidance = tip("I already \(direction) the effort myself.", timing,
                           [.breathing, .shoulders, .elbows, .posture])
        } else if let target {
            let label = focus.map { "\($0.rawValue) · " } ?? ""
            let detail: String
            if recovery {
                detail = "Let your breathing settle as the load eases."
            } else if let priorRPM, let fullCadence {
                detail = "Cadence is \(fullCadence) rpm versus \(priorRPM) rpm at this point last time. Find a comfortable rhythm."
            } else if lighterNext, let remaining {
                detail = "\(remaining) s until the lighter interval. Keep your grip light."
            } else {
                detail = "Let the trainer handle resistance and find a comfortable rhythm."
            }
            let line = "\(label)ERG target \(target) W. \(detail)"
            fallback = memory.previous == line ? "Your ride average is \(ride.meanPower) W. Relax your shoulders and check your breathing." : line
            if ride.mode.isTest {
                guidance = tip("FTP assessment. Relaxed form only, no pacing advice.", "during the test", [.posture, .shoulders, .grip])
            } else if recovery && upcoming.isEmpty && !ride.customWorkout && Int(ride.elapsed) + left == planned {
                guidance = tip("I'm in the cool-down after my last effort.", "as you cool down", [.jaw, .breathing, .shoulders])
            } else if recovery {
                guidance = tip("I'm in planned recovery after an effort.", "between efforts", [.breathing, .jaw, .shoulders])
            } else if let priorRPM, let fullCadence {
                let difference = fullCadence - priorRPM
                let comparison = abs(difference) <= 5 ? "similar to" : difference < 0 ? "slower than" : "quicker than"
                guidance = tip("I'm repeating an effort at a cadence \(comparison) the previous effort.", "on this repeat",
                               [.elbows, .grip, .posture, .breathing])
            } else if ride.index == 0, nextTarget > target {
                let timing = past?.sameWorkout == true ? "as you warm up for this familiar session" : "while warming up"
                guidance = tip(prior + "I'm warming up.", timing, [.shoulders, .elbows, .grip])
            } else if previousTarget > 0, previousTarget < target, target < nextTarget {
                guidance = tip("I'm building up to my next effort.", "as the warm-up builds", [.elbows, .pedaling, .breathing])
            } else if lighterNext {
                guidance = tip("I'm working steadily until the next lighter interval.", "during this effort", [.grip, .elbows, .jaw, .breathing])
            } else if target * 4 <= ride.rider.ftp * 3 {
                guidance = tip("I'm in a planned lighter effort.", "during this easy interval", [.grip, .breathing, .posture])
            } else {
                guidance = tip(prior + "I'm in a sustained working interval.", "during this effort", [.elbows, .pedaling, .grip, .breathing])
            }
        } else {
            fallback = "Your ride average is \(ride.meanPower) W. Relax your shoulders and check your breathing."
            if ride.mode.isTest {
                guidance = tip("FTP assessment. Give a gentle posture cue only.", "during the test", [.posture, .shoulders])
            } else if ride.workoutStats != nil {
                guidance = tip("I've finished my workout and I'm now free riding.", "after your workout", [.breathing, .posture, .shoulders])
            } else if let past, Int(ride.elapsed) > past.typicalSeconds {
                guidance = tip("This free ride has lasted longer than my recent typical ride.", "on this longer ride", [.posture, .grip, .breathing])
            } else if span == 300, let recentMean, recentMean * 10 < ride.meanPower * 9 {
                guidance = tip("My recent effort is lighter than the ride average.", "as the effort eases", [.breathing, .shoulders, .posture])
            } else if span == 300, let recentMean, recentMean * 10 > ride.meanPower * 11 {
                guidance = tip("My recent effort is stronger than the ride average.", "during this stronger stretch", [.elbows, .breathing, .hips])
            } else {
                guidance = tip("My free ride has been steady lately.", "on this free ride", [.pedaling, .shoulders, .grip, .posture])
            }
        }
        self.tip = goal
    }

    /// Compare the same 30-second slice of a previous repetition. Reject
    /// skipped intervals, different loads, missing readings and sensor gaps.
    private static func priorCadence(_ ride: Ride, stable: Bool) -> Int? {
        guard stable, ride.mode == .workout, ride.pulseStatus == nil,
              let target = ride.target, let current = ride.current,
              target * 4 > ride.rider.ftp * 3, ride.index > 0 else { return nil }
        let earlier = ride.blocks.prefix(ride.index)
        let start = earlier.reduce(0) { $0 + $1.seconds }
        guard abs(ride.elapsed - ride.blockElapsed - Double(start)) < 1e-5,
              let match = earlier.lastIndex(where: { $0.seconds == current.seconds &&
                  $0.percent == current.percent && $0.absolute == current.absolute }) else { return nil }
        let end = earlier.prefix(match).reduce(0) { $0 + $1.seconds } + Int(ride.blockElapsed + 1e-7)
        guard end >= 30, end <= ride.points.count else { return nil }
        let slice = ride.points[(end - 30)..<end]
        guard slice.indices.allSatisfy({ index in
            let point = slice[index]
            return point.second == index + 1 && point.erg == target && (point.cadence ?? 0) > 0
        }) else { return nil }
        return slice.reduce(into: RideMetrics()) { $0.record($1) }.averageCadence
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
        let background = retry ? "" : "Background ride data:\n\(context)\n"
        let role = """
        You are a cycling coach speaking directly to the rider. Write one original English sentence.
        Give practical advice in plain words. No data, numbers, equipment or changes to effort.
        """
        if let tip {
            let system = [background + guidance, memory.reminder, role].joined(separator: "\n")
            let user = "Write one simple coaching sentence about \(tip.focus) \(tip.when). " +
                "Include the phrase '\(tip.when)'. Under twelve words. Skip explanations."
            return (system, user)
        }
        let system = [background, role, ""].joined(separator: "\n")
        let user = """
        \(summary)
        \(guidance)
        Include the word break. \(retry ? "Under twelve words." : "Eight to sixteen words.") Only output the sentence.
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
        guard let cue = CoachMessage(draft, resting: needsRest), !memory.repeats(cue, resting: needsRest),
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
        preview.shift(direction, source: .coach)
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
