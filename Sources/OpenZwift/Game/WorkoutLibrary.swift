import CryptoKit
import Foundation

/// A source describes a published training method. Exact ERG steps, progressions
/// and calendar assignments are OpenBallern's prescriptions within those methods.
enum TrainingSource: String, CaseIterable {
    case levels = "A. Coggan · Power training levels"
    case cycling = "CTS · Key cycling workouts"
    case progression = "CTS · Interval progression"
    case speed = "C. Carmichael · Summer speed"
    case short = "Rønnestad et al. · Interval sets"
    case seiler = "Seiler et al. · Aerobic intervals"
    case little = "Little et al. · One-minute efforts"

    var url: URL {
        switch self {
        case .levels: return URL(string: "https://www.trainingpeaks.com/blog/power-training-levels/")!
        case .cycling: return URL(string: "https://trainright.com/key-cycling-workouts/")!
        case .progression: return URL(string: "https://trainright.com/decoding-interval-workouts-how-many-intervals-and-how-long/")!
        case .speed: return URL(string: "https://trainright.com/4-week-summer-speed-cycling-training-program/")!
        case .seiler: return URL(string: "https://pubmed.ncbi.nlm.nih.gov/21812820/")!
        case .little: return URL(string: "https://pubmed.ncbi.nlm.nih.gov/20100740/")!
        case .short: return URL(string: "https://pubmed.ncbi.nlm.nih.gov/31977120/")!
        }
    }
}

enum WorkoutFocus: String, CaseIterable {
    case aerobic = "Aerobic base"
    case fat = "Fat burn"
    case recovery = "Recovery"
    case pulse = "Heart rate"
    case fixed = "Fixed watts"
    case tempo = "Tempo"
    case sweet = "Sweet spot"
    case threshold = "Threshold"
    case over = "Over-unders"
    case climbing = "Climbing"
    case vo2 = "VO₂ max"
    case short = "Short intervals"
    case anaerobic = "Anaerobic"
    case sprint = "Sprints"
    case race = "Race prep"
    case custom = "Custom"

    var guidance: String {
        switch self {
        case .aerobic: "Keep the pressure light enough to chat. Stay seated through the changes in load."
        case .fat: "Settle into low Zone 2 at a conversational pace. Your personal Fatmax requires a separate measurement."
        case .recovery: "Spin easily with a relaxed grip. Back off if your legs feel heavy."
        case .pulse: "Let your breathing settle. The trainer adjusts power gradually during the main block."
        case .fixed: "The wattage stays fixed when FTP changes. Pick a level that feels conversational."
        case .tempo: "Hold a smooth rhythm above endurance pace. Leave enough in reserve for the last minute."
        case .sweet: "Work just below threshold. Keep the final effort as smooth as the first."
        case .threshold: "Practise even pacing close to FTP. Use the easy minutes to get your breathing back."
        case .over: "Surge above threshold, then settle just under it without coasting."
        case .climbing: "Hold steady pressure over each climb. Stay seated and keep your cadence fluid."
        case .vo2: "Build to a hard, repeatable effort. Ease off if your cadence starts to collapse."
        case .short: "Keep turning the pedals in the short gaps. Spin lightly between sets."
        case .anaerobic: "Make each surge repeatable. Take the entire easy interval before the next one."
        case .sprint: "Accelerate smoothly from a rolling start. These are capped ERG efforts with full recovery."
        case .race: "Build through the gears of each effort. Save your strongest acceleration for the finish."
        case .custom: "Check the intervals and power targets below before starting."
        }
    }
}

enum WorkoutIntensity: String, CaseIterable {
    case easy = "Easy", medium = "Medium", hard = "Hard"
}

struct TrainingSession: Identifiable {
    let workout: Workout
    let focus: WorkoutFocus
    let source: TrainingSource?
    let heartPercent: Int?
    var id: UUID { workout.id }

    // Custom workouts retain the account or Builder IDs, even when names match.
    init(custom workout: Workout) {
        self.workout = workout
        focus = .custom
        source = nil
        heartPercent = nil
    }

    // Compare the hardest prescribed interval before ERG rounding or live HR adjustments.
    func intensity(ftp: Int) -> WorkoutIntensity {
        var result = WorkoutIntensity.easy
        for block in workout.blocks {
            let target = block.absolute ? block.percent * 100 : block.percent * ftp
            if target > 95 * ftp { return .hard }
            if target > 75 * ftp { result = .medium }
        }
        return result
    }

    // Content-derived UUIDs keep references stable when the catalogue is reordered.
    // Winter slots use explicit keys so repeats in different weeks stay distinct.
    init(_ name: String, _ focus: WorkoutFocus, _ source: TrainingSource, _ steps: [Interval],
         heartPercent: Int? = nil, key: String? = nil) {
        self.focus = focus
        self.source = source
        self.heartPercent = heartPercent
        let identifier = "openballern.training.v1." + (key ?? name)
        var bytes = Array(SHA256.hash(data: Data(identifier.utf8)).prefix(16))
        bytes[6] = 0x80 | (bytes[6] & 0x0f)
        bytes[8] = 0x80 | (bytes[8] & 0x3f)
        let id = UUID(uuid: bytes.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) })
        var blocks = steps
        for i in blocks.indices {
            bytes[15] = UInt8(i)
            blocks[i].id = UUID(uuid: bytes.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) })
        }
        workout = Workout(id: id, name: name, blocks: blocks)
    }
}

/// Times inside a set are seconds, including the easy gaps. No extra recovery
/// follows the last repeat. The cool-down starts as soon as the set ends.
enum TrainingSet {
    static func repeats(_ count: Int, rest: Int, _ effort: (Int) -> [Interval]) -> [Interval] {
        (1...count).flatMap { rep in
            (rep == 1 || rest == 0 ? [] : [Interval("Recover", rest, 48)]) + effort(rep)
        }
    }

    static func steady(_ count: Int, seconds: Int, power: Int, rest: Int) -> [Interval] {
        repeats(count, rest: rest) { [.init("Effort \($0)", seconds, power)] }
    }

    static func overUnders(_ count: Int, cycles: Int, under: Int, over: Int) -> [Interval] {
        repeats(count, rest: cycles * (under + over) / 2) { rep in
            repeats(cycles, rest: 0) { _ in
                [.init("Under \(rep)", under, 96), .init("Over \(rep)", over, 105)]
            }
        }
    }

    static func bursts(_ sets: Int, count: Int, on: Int, off: Int, power: Int, rest: Int) -> [Interval] {
        repeats(sets, rest: rest) { set in
            repeats(count, rest: off) { [.init("Set \(set) · \($0)", on, power)] }
        }
    }

    static func leadouts(_ count: Int, peak: Int) -> [Interval] {
        repeats(count, rest: 360) { rep in
            [.init("Lead-out \(rep)", 60, 82), .init("Hold", 60, 96), .init("Lift", 60, 103),
             .init("Attack", 45, 112), .init("Finish", 15, peak)]
        }
    }

    static func ride(_ work: [Interval], hard: Bool = false, total: Int? = nil) -> [Interval] {
        let warm = hard ? [Interval("Warm up", 300, 50), Interval("Build", 240, 68),
                           Interval("Prime", 120, 85), Interval("Settle", 60, 55)] :
                          [Interval("Warm up", 300, 50), Interval("Build", 180, 65)]
        let blocks = warm + work
        let extra = (total ?? 0) - 300 - blocks.reduce(0) { $0 + $1.seconds }
        let base = extra >= 5 ? [Interval("Ride steady", extra, 62)] : []
        return blocks + base + [.init("Cool down", 300, 45)]
    }

    static func cruise(minutes: Int, powers: [Int]) -> [Interval] {
        let perStep = (minutes - 10) * 60 / powers.count
        return [Interval("Warm up", 300, 45)] + powers.enumerated().map { index, power in
            Interval("Cruise \(index + 1)", perStep, power)
        } + [Interval("Cool down", 300, 40)]
    }
}

enum WorkoutLibrary {
    static let sessions: [TrainingSession] = {
        var list = [TrainingSession]()
        func add(_ name: String, _ focus: WorkoutFocus, _ source: TrainingSource, _ work: [Interval],
                 hard: Bool = false) {
            list.append(TrainingSession(name, focus, source, TrainingSet.ride(work, hard: hard)))
        }

        // Continuous, progressive and rolling profiles share a goal but change
        // time in zone. Easy rides get a shorter, lower-intensity warm-up.
        func cruise(_ focus: WorkoutFocus, _ minutes: [Int], _ profiles: [(String, [Int])]) {
            for length in minutes {
                for (title, powers) in profiles {
                    list.append(TrainingSession("\(title) · \(length) min", focus, .levels,
                                                TrainingSet.cruise(minutes: length, powers: powers)))
                }
            }
        }
        cruise(.recovery, [15, 20, 25, 30, 35, 40, 45], [
            ("Soft pedal", [48]), ("Leg reset", [45, 50, 52, 48]), ("Unwind", [52, 50, 46])
        ])
        cruise(.fat, [30, 40, 45, 50, 60, 75, 90, 105, 120, 150], [
            ("Low cruise", [58]), ("Flatlands", [62]), ("Slow tide", [56, 60, 64, 60, 56])
        ])
        cruise(.aerobic, [30, 40, 45, 50, 60, 75, 90, 105, 120, 150, 180], [
            ("Base miles", [68]), ("Long rise", [60, 64, 68, 72]), ("Ridgeline", [66, 73, 66, 73, 66]),
            ("High endurance", [70, 74, 72]), ("Valley loop", [62, 70, 74, 68, 60])
        ])
        for length in [30, 40, 45, 50, 60, 75, 90, 105, 120] {
            for (name, power, heart) in [("Easy pulse", 60, 73), ("Aerobic pulse", 68, 79), ("Tempo pulse", 80, 87)] {
                let blocks = TrainingSet.ride([Interval("Heart rate", (length - 13) * 60, power)])
                list.append(TrainingSession("\(name) · \(length) min", .pulse, .levels, blocks, heartPercent: heart))
            }
        }
        for watts in [60, 80, 100, 120, 140, 160, 180] {
            for length in [20, 30, 45, 60, 75, 90] {
                let blocks = [Interval("Warm up", 300, watts * 2 / 3, absolute: true),
                              Interval("Hold", (length - 10) * 60, watts, absolute: true),
                              Interval("Cool down", 300, watts * 3 / 5, absolute: true)]
                list.append(TrainingSession("Steady \(watts) W · \(length) min", .fixed, .levels, blocks))
            }
        }

        // Time-limited progressions for riders building up to the longer
        // sessions. Add endurance minutes after the last rep, never trim rest.
        for (index, length) in [30, 35, 40, 45].enumerated() {
            func compact(_ name: String, _ focus: WorkoutFocus, _ work: [Interval]) {
                let blocks = TrainingSet.ride(work, hard: focus == .vo2, total: length * 60)
                list.append(TrainingSession("\(name) · \(length) min", focus, .progression, blocks))
            }
            let minutes = 6 + 2 * index
            compact("Tempo express", .tempo, TrainingSet.steady(1, seconds: (length - 15) * 60, power: 81, rest: 0))
            compact("Sweet pairs", .sweet, TrainingSet.steady(2, seconds: minutes * 60, power: 90, rest: minutes * 30))
            compact("FTP pairs", .threshold, TrainingSet.steady(2, seconds: minutes * 60, power: 97, rest: minutes * 30))
            compact("Short over-unders", .over, TrainingSet.overUnders(2, cycles: minutes / 2, under: 90, over: 30))
            let seconds = index < 2 ? 120 : 180
            compact("VO₂ sampler", .vo2, TrainingSet.steady([3, 4, 4, 5][index], seconds: seconds,
                                                          power: 114, rest: seconds))
        }

        // Longer work at lower power, shorter work at higher power, or a
        // controlled build across repeats. Recovery is half of each effort.
        func sustained(_ focus: WorkoutFocus, _ names: [String], _ low: Int, _ high: Int,
                       _ prescriptions: [(Int, [Int])]) {
            for (count, lengths) in prescriptions {
                for minutes in lengths {
                    let tag = "\(count) × \(minutes) min"
                    for (i, watts) in [low, high].enumerated() {
                        add("\(names[i]) · \(tag)", focus, .cycling,
                            TrainingSet.steady(count, seconds: minutes * 60, power: watts, rest: minutes * 30))
                    }
                    add("\(names[2]) · \(tag)", focus, .cycling, TrainingSet.repeats(count, rest: minutes * 30) { _ in
                        [.init("Settle", minutes * 30, low), .init("Lift", minutes * 30, high)]
                    })
                }
            }
        }
        sustained(.tempo, ["Cruising speed", "Fast tempo", "Tempo lift"], 77, 84,
                  [(1, [30, 35, 40, 45, 50, 60, 75, 90]), (2, [30, 35, 40, 45]), (3, [30])])
        sustained(.sweet, ["Sweet spot", "High sweet spot", "Sweet split"], 93, 95,
                  [(1, [40, 45, 50]), (2, [20, 22, 24, 25, 28, 30]), (3, [20, 22, 24])])
        sustained(.threshold, ["Sub-threshold", "On the line", "Threshold lift"], 96, 100,
                  [(2, [15, 16, 18, 20, 22, 24, 25]), (3, [10, 12, 14, 15, 16]), (4, [10, 12]), (5, [10])])
        sustained(.climbing, ["Steady climb", "Summit push", "Steeper finish"], 101, 103,
                  [(2, [12, 14, 15]), (3, [8, 9, 10, 12]), (4, [6, 7, 8, 9]), (5, [6, 7])])

        for (under, over) in [(120, 60), (60, 60), (180, 60), (90, 30)] {
            let period = under + over
            for count in 2...5 {
                for cycles in 2...10 {
                    let seconds = period * cycles
                    guard (480...1200).contains(seconds), (1800...2880).contains(count * seconds) else { continue }
                    add("Over-under \(under)/\(over) · \(count) × \(seconds / 60)m", .over, .cycling,
                        TrainingSet.overUnders(count, cycles: cycles, under: under, over: over))
                }
            }
        }
        for (count, lengths) in [(3, [8, 9, 10]), (4, [6, 7, 8]), (5, [5, 6]), (6, [4, 5])] {
            for minutes in lengths {
                for kick in [30, 60] {
                    add("Crest · \(count) × \(minutes)m · \(kick)s finish", .climbing, .cycling,
                        TrainingSet.repeats(count, rest: minutes * 30) { _ in
                            [.init("Climb", minutes * 60 - kick, 101), .init("Over the top", kick, 120)]
                        }, hard: true)
                }
            }
        }

        for (minutes, counts, power) in [(2, 5...10, 118), (3, 4...6, 115), (4, 3...5, 112), (5, 3...4, 109)] {
            for count in counts {
                let seconds = minutes * 60
                let tag = " · \(count) × \(minutes) min"
                for (name, target) in [("Oxygen", power - 3), ("VO₂ max", power)] {
                    add(name + tag, .vo2, .progression, TrainingSet.steady(count, seconds: seconds,
                        power: target, rest: seconds), hard: true)
                }
                add("Fast start" + tag, .vo2, .progression, TrainingSet.repeats(count, rest: seconds) { _ in
                    [.init("Launch", 30, 120), .init("Sustain", seconds - 30, power - 2)]
                }, hard: true)
            }
        }
        for (on, off, power) in [(20, 10, 130), (30, 15, 125), (40, 20, 122)] {
            for sets in 2...4 {
                for count in 4...16 {
                    let span = (on + off) * count
                    guard (240...480).contains(span), (900...1200).contains(span * sets) else { continue }
                    for rest in [180, 300] {
                        add("\(on)/\(off) · \(sets) × \(count) · \(rest / 60)m reset", .short, .cycling,
                            TrainingSet.bursts(sets, count: count, on: on, off: off, power: power, rest: rest), hard: true)
                    }
                }
            }
        }
        add("30/15 · 3 × 13", .short, .short,
            TrainingSet.bursts(3, count: 13, on: 30, off: 15, power: 120, rest: 180), hard: true)
        add("Long intervals · 4 × 5 min", .vo2, .short,
            TrainingSet.steady(4, seconds: 300, power: 108, rest: 150), hard: true)
        for count in 8...12 {
            add("One-minute repeats · \(count) × 60/75", .short, .little,
                TrainingSet.steady(count, seconds: 60, power: 120, rest: 75), hard: true)
        }
        for (minutes, power, rest, focus) in [(4, 112, 120, WorkoutFocus.vo2), (8, 102, 120, .threshold),
                                             (16, 90, 180, .sweet)] {
            add("Seiler · 4 × \(minutes) min", focus, .seiler,
                TrainingSet.steady(4, seconds: minutes * 60, power: power, rest: rest), hard: true)
        }
        for (seconds, power) in [(30, 150), (40, 145), (45, 140), (60, 130), (75, 125)] {
            for count in 4...min(8, 300 / seconds) {
                for rest in [300, 420] {
                    add("Breakaway · \(count) × \(seconds)s · \(rest / 60)m reset", .anaerobic, .cycling,
                        TrainingSet.steady(count, seconds: seconds, power: power, rest: rest), hard: true)
                }
            }
        }
        for seconds in [8, 10, 12, 15] {
            for count in 5...8 {
                for (title, power, rest) in [("Jump", 165, 300), ("Power sprint", 190, 360)] {
                    add("\(title) · \(count) × \(seconds)s", .sprint, seconds <= 10 ? .cycling : .speed,
                        TrainingSet.steady(count, seconds: seconds, power: power, rest: rest), hard: true)
                }
            }
        }
        for count in 2...5 {
            for peak in [155, 180] {
                add("Lead-out · \(count) × 4m · \(peak)% kick", .race, .speed,
                    TrainingSet.leadouts(count, peak: peak), hard: true)
            }
            for seconds in [15, 20, 30] {
                add("Crit · \(count) sets of \(seconds)/\(60 - seconds)", .race, .speed,
                    TrainingSet.bursts(count, count: 4, on: seconds, off: 60 - seconds, power: 130, rest: 240), hard: true)
            }
        }
        return list
    }()

    static let byID = Dictionary(uniqueKeysWithValues: (sessions + WinterPlan.sessions).map { ($0.id, $0) })

    // Shared tie-breaker for the native and portable libraries. Start with
    // representative formats, then prefer sessions close to 45 minutes.
    static let classicPicks = [
        "Base miles · 45 min", "Sweet pairs · 45 min", "VO₂ max · 4 × 4 min",
        "Tempo express · 30 min", "Soft pedal · 30 min", "VO₂ sampler · 30 min",
        "Low cruise · 45 min", "Aerobic pulse · 45 min", "Steady 120 W · 45 min",
        "Seiler · 4 × 8 min", "Short over-unders · 45 min", "Crest · 3 × 8m · 30s finish",
        "30/15 · 3 × 13", "Breakaway · 5 × 30s · 5m reset", "Jump · 6 × 10s",
        "Crit · 3 sets of 20/40"
    ]
    static let featuredOrder: [UUID: Int] = {
        let priority = Dictionary(uniqueKeysWithValues: classicPicks.enumerated().map { ($1, $0) })
        let ranked = sessions.map { item in
            let name = item.workout.name
            return (item.id, (priority[name] ?? priority.count, abs(item.workout.duration - 2700), name))
        }.sorted { $0.1 < $1.1 }
        return Dictionary(uniqueKeysWithValues: ranked.enumerated().map { ($1.0, $0) })
    }()
}
