import Foundation

enum WinterPlan {
    static let title = "OpenBallern Winter Improvement Plan"
    static let badgeID = "winter.madness"
    static let seconds = 45 * 60
    static let phases = [
        "Find your rhythm", "Build endurance", "Extend the effort", "Reset",
        "Raise the tempo", "Climb at threshold", "Change pace", "Consolidate",
        "Build VO₂ max", "Repeat attacks", "Race sharpness", "Freshen up", "Finish strong"
    ]

    // Days 1 and 5 carry the main load. Day 7 stays easy because day 1
    // follows immediately. Weeks 4, 8 and 12 reduce intensity at the same duration.
    static let sessions: [TrainingSession] = {
        var list = [TrainingSession]()
        func append(_ name: String, _ focus: WorkoutFocus, _ source: TrainingSource, _ steps: [Interval]) {
            let slot = list.count
            let label = "W\(slot / 4 + 1).\(slot % 4 + 1) · \(name)"
            list.append(TrainingSession(label, focus, source, steps, key: "winter.\(slot)"))
        }
        func effort(_ name: String, _ focus: WorkoutFocus, _ work: [Interval],
                    source: TrainingSource = .progression) {
            append(name, focus, source, TrainingSet.ride(work, hard: true, total: seconds))
        }
        func steady(_ name: String, _ focus: WorkoutFocus, _ count: Int, _ minutes: Int, _ power: Int, _ rest: Int) {
            effort(name, focus, TrainingSet.steady(count, seconds: minutes * 60, power: power, rest: rest * 60))
        }
        func base(_ powers: [Int]) {
            append("Aerobic base", .aerobic, .levels, TrainingSet.cruise(minutes: 45, powers: powers))
        }
        func easy(_ peak: Int) {
            append("Easy spin", .recovery, .levels, TrainingSet.cruise(minutes: 45, powers: [45, peak, 48, 45]))
        }
        func reset(_ power: Int) {
            base([58, power, 58])
            easy(50)
            base([60, power, 62, 58])
            easy(48)
        }

        steady("Tempo pairs", .tempo, 2, 8, 80, 4)
        base([60, 65, 68, 62])
        steady("Sweet spot introduction", .sweet, 2, 6, 88, 3)
        easy(50)

        steady("Tempo extension", .tempo, 2, 10, 82, 5)
        base([62, 67, 70, 65])
        steady("Sweet spot pairs", .sweet, 2, 8, 90, 4)
        easy(52)

        steady("Tempo cruise", .tempo, 1, 25, 82, 0)
        base([65, 70, 73, 68])
        steady("Sweet spot triple", .sweet, 3, 6, 92, 3)
        easy(52)
        reset(63)

        steady("Long sweet spot", .sweet, 2, 10, 92, 5)
        base([65, 68, 72, 65])
        steady("First threshold", .threshold, 2, 8, 96, 4)
        easy(51)

        steady("Threshold pairs", .threshold, 2, 10, 97, 5)
        base([65, 70, 74, 68])
        steady("Three climbs", .climbing, 3, 6, 101, 3)
        easy(52)

        effort("Over-under pairs", .over, TrainingSet.overUnders(2, cycles: 3, under: 120, over: 60), source: .cycling)
        base([66, 72, 70, 74])
        steady("Five hard starts", .vo2, 5, 2, 113, 2)
        easy(51)
        reset(65)

        steady("Four by three", .vo2, 4, 3, 113, 3)
        base([65, 70, 74, 68])
        effort("Rolling jumps", .sprint, TrainingSet.steady(5, seconds: 10, power: 170, rest: 300), source: .cycling)
        easy(50)

        steady("Four by four", .vo2, 4, 4, 110, 4)
        base([65, 72, 68, 72])
        effort("Short attacks", .short, TrainingSet.bursts(3, count: 8, on: 30, off: 15,
                                                        power: 120, rest: 180), source: .short)
        easy(50)

        effort("Threshold changes", .over, TrainingSet.overUnders(2, cycles: 5, under: 60, over: 60), source: .cycling)
        base([68, 73, 70, 74])
        effort("Three lead-outs", .race, TrainingSet.leadouts(3, peak: 165), source: .speed)
        easy(50)
        reset(62)

        steady("Hold the line", .threshold, 1, 20, 98, 0)
        base([62, 68, 72, 66])
        effort("Finish line", .race, TrainingSet.leadouts(3, peak: 175), source: .speed)
        easy(52)
        return list
    }()

    static let slots = Dictionary(uniqueKeysWithValues: sessions.enumerated().map { ($1.id, $0) })

    static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    static func week(at date: Date, calendar: Calendar) -> Int? {
        let month = calendar.component(.month, from: date)
        guard month < 4 || (month == 4 && calendar.component(.day, from: date) == 1),
              let ordinal = calendar.ordinality(of: .day, in: .year, for: date) else { return nil }
        return min(12, (ordinal - 1) / 7)
    }

    static func date(slot: Int, year: Int, calendar: Calendar) -> Date {
        if slot == 51 { return calendar.date(from: DateComponents(year: year, month: 4, day: 1))! }
        let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1))!
        return calendar.date(byAdding: .day, value: slot / 4 * 7 + slot % 4 * 2, to: start)!
    }

    /// The progression pass has already removed demos, empty, future,
    /// duplicate and other riders' activities. Dates refer to local ride starts.
    struct Progress: Equatable {
        private(set) var completed = [Int: Set<Int>]()
        mutating func record(_ ride: RideSummary, calendar: Calendar) {
            let date = ride.fitStartedAt ?? ride.date
            guard let id = ride.workoutID, let slot = slots[id], ride.mode == Mode.workout.rawValue,
                  ride.workoutCompleted == true, ride.customWorkout == false,
                  (ride.workoutStats?.duration ?? ride.duration) == seconds,
                  date <= ride.date, week(at: date, calendar: calendar) == slot / 4 else { return }
            completed[calendar.component(.year, from: date), default: []].insert(slot)
        }

        func weeks(in year: Int) -> Int {
            guard let slots = completed[year] else { return 0 }
            return Dictionary(grouping: slots, by: { $0 / 4 }).values.filter { $0.count == 4 }.count
        }

        var bestSeason: Int { completed.keys.map(weeks(in:)).max() ?? 0 }
    }
}
