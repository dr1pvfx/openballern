#if os(macOS) && arch(arm64)
import Foundation

/// Snapshot only the facts needed for this decision. No names, coordinates,
/// interval labels, account data or full recording cross the actor boundary.
struct CoachRequest {
    let options: [String]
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
        context = """
        \(ride.source.rawValue), \(ride.mode.rawValue), goal \(focus?.rawValue ?? ride.mode.rawValue), FTP \(ride.rider.ftp) W.
        Ride so far: \(Int(ride.elapsed))s, \(Int(ride.distance))m, ascent \(Int(ride.ascent))m, \(Int(ride.joules / 1000))kJ. \
        Mean \(ride.meanPower) W, \(value(ride.metrics.averageCadence)) rpm, \(value(ride.metrics.averageHeart)) bpm. Peaks \(ride.peak) W, \(value(ride.metrics.peakHeart)) bpm.
        Last \(span)s mean \(value(ride.recentPower(seconds: span))) W, \(value(five.averageCadence)) rpm, \(value(five.averageHeart)) bpm. \
        W/rpm/bpm in 30s bins, oldest first (first may be short): \(recentMetrics.joined(separator: " ")).
        Now \(ride.watts) W, \(value(ride.rpm)) rpm, \(value(ride.heart)) bpm, 1 min HR change \(value(ride.heartChangePerMinute)) bpm, grade \(Int(ride.grade.rounded()))%.
        \(target.map { "Automatic ERG \($0) W" } ?? "Self-paced, gear \(ride.gear)"), HR goal \(value(ride.heartGoal)). \
        Plan \(planned)s, \(left)s left, \(100 + ride.bias)% intensity. Step \(ride.current == nil ? 0 : ride.index + 1)/\(ride.blocks.count), \(value(remaining))s left. \
        Next steps (0W=self-paced): \(timeline). Highest later target \(upcoming.map(watts).max() ?? 0) W.
        Last rider report: \(feeling?.rawValue ?? "none"). Last cue: \(previous ?? "none").
        """

        var cues: [String] = []
        if stopped {
            cues.append("Pause if you need a break. Give yourself time to settle before resuming.")
            cues.append("Take a moment to reset. Check your sensors if the numbers look wrong.")
        } else if concern {
            if below, let recentW, let target {
                cues.append("You averaged \(recentW) W over 30 s against \(target) W. Let ERG manage the load. Pause if needed.")
            }
            if slow, let fullCadence {
                cues.append("Your last 30 s averaged \(fullCadence) rpm. " +
                    (target == nil && !ride.mode.isTest ? "An easier gear may feel smoother." : "Take a break if the pedals feel heavy."))
            }
            cues.append("Your ride average is \(ride.meanPower) W. If this feels too demanding, take a break.")
        } else {
            if let target {
                if let focus, focus != .custom, ride.current != nil {
                    let later = upcoming.filter { watts($0) * 4 > ride.rider.ftp * 3 }.count
                    let tip = later > 0 ? "\(later) more \(later == 1 ? "block" : "blocks") above 75% FTP ahead. Save some energy." :
                        "Settle into a comfortable rhythm."
                    cues.append("\(focus.rawValue) · block \(ride.index + 1) of \(ride.blocks.count) at \(target) W. \(tip)")
                }
                cues.append("ERG is set to \(target) W. Let the trainer handle resistance and find a comfortable rhythm.")
                if stable, let recentW {
                    cues.append("Last 30 s at \(recentW) W with ERG set to \(target) W. Relax your grip and let the pedals turn smoothly.")
                }
                if let goal = ride.heartGoal, let heart = ride.heart, (40...240).contains(heart) {
                    cues.append("The plan’s heart rate goal is \(goal) bpm. Keep a steady rhythm as the trainer adjusts.")
                }
                if target * 4 <= ride.rider.ftp * 3 && ride.mode == .workout {
                    cues.append("This lighter block is set to \(target) W. Let your shoulders relax and your breathing settle.")
                }
            } else if let recentW {
                cues.append("Last 30 s at \(recentW) W, compared with \(ride.meanPower) W for the ride. Choose a pace you can sustain.")
            }
            if let block = upcoming.first, block.percent > 0, ride.pulseStatus == nil {
                let action = watts(block) < (target ?? 0) ? "Let your breathing settle." : "Stay smooth through the change."
                cues.append("Next block is \(watts(block)) W for \(WorkoutCallout.span(block.seconds)). \(action)")
            }
            if let fullCadence {
                cues.append("You averaged \(fullCadence) rpm over 30 s. Keep your hips steady and your hands light.")
            }
            if let stats = ride.workoutStats {
                cues.append("Workout complete at \(stats.average) W average. You’re free riding now. Spin easily.")
            }
            if feeling == .tooHard {
                cues.append("You said the effort felt hard. Give yourself room to recover and pause if needed.")
            }
            cues.append("Your ride average is \(ride.meanPower) W. Relax your shoulders and check your breathing.")
        }
        options = cues.count > 1 ? cues.filter { $0 != previous } : cues
    }

    func label(_ index: Int) -> String { String(UnicodeScalar(65 + index)!) }

    var prompt: String {
        let menu = options.indices.map { "\(label($0)). \(options[$0])" }.joined(separator: "\n")
        return """
        <|im_start|>system
        You are an indoor cycling coach. Choose ONE cue for this moment. Output its letter only.
        Respect the full training goal, rider feedback, recent trends, later efforts and recovery.
        ERG automatically sets resistance. Never tell a rider to chase watts, push harder or change gears in ERG.
        Favor rest for difficulty or low cadence. Do not infer fitness, medical status or ease from heart rate or power.
        Do not repeat the last cue. Prefer the most specific useful observation.<|im_end|>
        <|im_start|>user
        \(context)
        \(menu)<|im_end|>
        <|im_start|>assistant

        """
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
