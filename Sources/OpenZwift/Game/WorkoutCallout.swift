import Foundation

/// Local visual cues. Read the workout clock, never a wall timer or the trainer control loop.
struct WorkoutCallout: Equatable {
    enum Kind { case effort, easy, next, form, praise, drink, pulse }
    let kind: Kind
    let title: String
    let message: String
    var countdown: Int?

    init(_ kind: Kind, _ title: String, _ message: String, countdown: Int? = nil) {
        self.kind = kind
        self.title = title
        self.message = message
        self.countdown = countdown
    }

    static func span(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) s" }
        if seconds % 60 == 0 { return "\(seconds / 60) min" }
        return "\(seconds / 60) min \(seconds % 60) s"
    }
}

extension Ride {
    /// Called once per recorded second. Defer a due reminder until there is room
    /// between the start cue and the next countdown in an easier interval.
    mutating func checkDrinkBreak() {
        guard elapsed - (lastDrinkBreak ?? 0) >= 720, !mode.isTest, let block = current,
              let target, target * 4 <= rider.ftp * 3, blockElapsed >= 15,
              Double(block.seconds) - blockElapsed >= 30 else { return }
        let offset = (Int(blockElapsed.rounded()) + 90 - 40) % 90
        if (14...76).contains(offset) { lastDrinkBreak = elapsed }
    }

    var workoutCallout: WorkoutCallout? {
        guard let block = current, !finished, !testInterrupted else { return nil }
        let time = Int(floor(blockElapsed + 1e-7))
        let left = block.seconds - time
        let last = index == blocks.count - 1
        if block.seconds >= 25, left <= 8 {
            if last {
                return .init(.easy, "Almost there", "Finish smoothly at your own rhythm.", countdown: left)
            }
            let next = blocks[index + 1]
            let span = WorkoutCallout.span(next.seconds)
            if next.percent == 0 {
                return .init(.next, "Up next", "Choose a pace you can hold for \(span).", countdown: left)
            }
            let watts = next.watts(ftp: rider.ftp, bias: bias)
            let verb = target.map { watts > $0 ? "Build to" : watts < $0 ? "Ease to" : "Hold" } ?? "Settle at"
            return .init(.next, "Up next", "\(verb) \(watts) W for \(span).", countdown: left)
        }

        if time < min(7, max(3, block.seconds / 4)) {
            guard var cue = startCue(block, last: last) else { return nil }
            if mode == .workout, cue.kind == .effort, let target, target * 4 > rider.ftp * 3 {
                let repeats = blocks.indices.filter {
                    blocks[$0].seconds == block.seconds && blocks[$0].absolute == block.absolute &&
                    blocks[$0].percent == block.percent
                }
                if repeats.count > 1, let rep = repeats.firstIndex(of: index) {
                    cue = .init(.effort, "\(cue.title) · \(rep + 1) of \(repeats.count)", cue.message)
                }
            }
            return cue
        }
        if time >= 15, let at = lastDrinkBreak, elapsed - at < 7 {
            return .init(.drink, "Drink break", "Take a sip if you’re thirsty.")
        }

        // Lock each check-in to the ten samples before it appeared. A single
        // new reading must not flip the message back and forth while visible.
        guard time >= 40 else { return nil }
        let age = (time - 40) % 90
        guard age < 7, left + age >= 22 else { return nil }
        let window = points.dropLast(age).suffix(10)
        guard window.count == 10 else { return nil }
        return checkIn(window, round: (time - 40) / 90)
    }

    private func startCue(_ block: Interval, last: Bool) -> WorkoutCallout? {
        let span = WorkoutCallout.span(block.seconds)
        if let goal = heartGoal {
            return .init(.pulse, "Heart rate · \(goal) bpm", "Keep a steady spin as the target settles.")
        }
        guard let target else {
            return .init(.effort, "Self-paced", "Find a sustainable rhythm for \(span).")
        }
        let watts = "\(target) W"
        let prev = index > 0 ? blocks[index - 1].watts(ftp: rider.ftp, bias: bias) : nil
        // Leave quiet gaps between fast repeats, including custom workouts.
        if index > 0, block.seconds < 20, let prev, target <= prev { return nil }
        if index == 0, target * 4 <= rider.ftp * 3 {
            return .init(.easy, "Get moving", "Start smoothly at \(watts) for \(span).")
        }
        if last, index > 0, target * 3 <= rider.ftp * 2 {
            return .init(.easy, "Cool down", "Spin lightly at \(watts). Relax your grip.")
        }
        if mode == .ramp {
            return .init(.effort, "Ramp step", "Keep your cadence steady at \(watts).")
        }
        if block.seconds <= 20, target > rider.ftp {
            return .init(.effort, "Quick effort", "Accelerate smoothly to \(watts).")
        }
        if let prev, target < prev {
            if target * 4 <= rider.ftp * 3 {
                return .init(.easy, "Recover", "Ease back to \(watts). Let your breathing settle.")
            }
            return .init(.effort, "Settle in", "Ease to \(watts) and keep the pressure on.")
        }
        if target > rider.ftp, let prev, prev >= rider.ftp * 9 / 10, prev <= rider.ftp {
            return .init(.effort, "Surge", "Lift to \(watts) for \(span) without bouncing.")
        }
        if target > rider.ftp {
            return .init(.effort, "Hard effort", "Aim for \(watts) for \(span). Stay smooth.")
        }
        if target >= rider.ftp * 9 / 10 {
            return .init(.effort, "Steady pressure", "Hold \(watts) for \(span). Pace it evenly.")
        }
        return .init(.effort, "Find your rhythm", "Settle at \(watts) for \(span).")
    }

    private func checkIn(_ samples: ArraySlice<RidePoint>, round: Int) -> WorkoutCallout {
        if samples.contains(where: { $0.watts == 0 || ($0.cadence ?? 90) < 55 }) {
            return .init(.form, "Reset", "Ease the load if you need to find your rhythm.")
        }
        if let goal = heartGoal {
            let beats = samples.compactMap(\.heart).filter { (40...240).contains($0) }
            guard beats.count == samples.count else {
                return .init(.pulse, "Check heart rate", "Check your sensor when it’s convenient.")
            }
            if beats.allSatisfy({ abs($0 - goal) <= 3 }) {
                return .init(.praise, "On target", "Right around \(goal) bpm. Nice pacing!")
            }
            return .init(.pulse, "Heart rate · \(goal) bpm", "Pedal evenly. Give your heart rate time to settle.")
        }
        if inTest { return .init(.form, "Check your form", "Relax your shoulders and keep a steady rhythm.") }
        let errors = samples.compactMap { point in point.erg.map { Double(point.watts - $0) / Double($0) } }
        if errors.count == samples.count {
            let mean = errors.reduce(0, +) / Double(errors.count)
            if mean > 0.08 { return .init(.form, "Above target", "Ease the pressure on the pedals a little.") }
            if mean < -0.08 { return .init(.form, "Below target", "Find a smooth spin. Lower the target if needed.") }
            if round % 2 == 0, errors.allSatisfy({ abs($0) <= 0.08 }) {
                let praise = ["Great pacing. Keep that rhythm!", "Nice work keeping the power steady!",
                              "You’re right on it. Smooth and steady!"]
                return .init(.praise, "On target", praise[(index + round / 2) % praise.count])
            }
        }
        let tips = ["Soften your elbows and relax your grip.", "Drop your shoulders and look ahead.",
                    "Keep your hips still and pedal in smooth circles.", "Take a moment to settle your breathing."]
        return .init(.form, "Check your form", tips[(index + round / 2) % tips.count])
    }
}
