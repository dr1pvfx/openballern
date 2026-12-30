#if os(macOS) && arch(arm64)
import Foundation

/// Only labels from this list can re-enter a prompt. In particular "relax"
/// is an action, not the subject of every relaxation cue.
enum CoachTopic: String, CaseIterable {
    case rest, shoulders, grip, breathing, elbows, hips, jaw, posture, pedaling

    private var vocabulary: Set<String> {
        switch self {
        case .rest: ["rest", "pause", "break"]
        case .shoulders: ["shoulders", "shoulder", "neck"]
        case .grip: ["hands", "hand", "grip", "bars", "handlebars", "fingers"]
        case .breathing: ["breathing", "breathe", "breath", "breaths", "inhale", "exhale", "exhaling"]
        case .elbows: ["elbow", "elbows", "arms"]
        case .hips: ["hips", "hip", "torso", "pelvis"]
        case .jaw: ["jaw", "teeth"]
        case .posture: ["posture", "form", "spine"]
        case .pedaling: ["pedal", "pedals", "pedaling", "pedalling", "stroke", "strokes", "cadence", "rhythm", "spin"]
        }
    }

    static func subjects(_ words: [String]) -> [Self] {
        let terms = Set(words)
        return allCases.filter { !$0.vocabulary.isDisjoint(with: terms) }
    }
}

struct CoachMemory {
    private struct Entry {
        let words: [String]
        let subjects: [CoachTopic]
    }
    private var recent = [Entry]()
    private(set) var previous: String?
    var past: CoachHistory?
    private(set) var acknowledgedChange: WorkoutIntensityChange?

    func pendingChange(in ride: Ride) -> WorkoutIntensityChange? {
        guard ride.mode == .workout, let change = ride.intensityChanges.last,
              change.source == .manual, change != acknowledgedChange,
              change.step == ride.index, change.toBias == ride.bias, let target = ride.target,
              (30...150).contains(Int(ride.elapsed) - change.second),
              ride.points.count >= 30, ride.points.suffix(30).allSatisfy({ $0.erg == target }) else { return nil }
        return change
    }

    init(previous: String? = nil, past: CoachHistory? = nil) {
        self.past = past
        if let previous { record(previous) }
    }

    /// Called only when a final tip reaches the rider, including a basic cue.
    mutating func record(_ cue: String, change: WorkoutIntensityChange? = nil) {
        if let change { acknowledgedChange = change }
        let words = CoachMessage.words(cue)
        recent.append(Entry(words: words, subjects: CoachTopic.subjects(words)))
        if recent.count > 6 { recent.removeFirst() }
        previous = cue
    }

    func choose(_ preferences: [CoachTopic]) -> CoachTopic {
        // Keep the order of preference for equally fresh techniques.
        preferences.min { lhs, rhs in
            (recent.lastIndex { $0.subjects.contains(lhs) } ?? -1) <
                (recent.lastIndex { $0.subjects.contains(rhs) } ?? -1)
        } ?? .posture
    }

    var reminder: String {
        guard let last = recent.last else { return "" }
        var lines = [String]()
        if let topic = last.subjects.first {
            lines.append("Change focus from the last tip about \(topic.rawValue).")
        }
        let older = Set(recent.dropLast().flatMap(\.subjects)).subtracting(last.subjects)
        if !older.isEmpty {
            lines.append("Already covered: \(older.map(\.rawValue).sorted().joined(separator: ", ")).")
        }
        return lines.joined(separator: " ")
    }

    func repeats(_ cue: CoachMessage, resting: Bool) -> Bool {
        let words = CoachMessage.words(cue.text)
        if recent.contains(where: { $0.words == words }) { return true }
        // A rider asking for relief should still get rest advice, even twice.
        guard !resting else { return false }
        let subjects = CoachTopic.subjects(words)
        if !subjects.isEmpty && recent.suffix(2).contains(where: { Set(subjects).isSubset(of: $0.subjects) }) {
            return true
        }
        return recent.suffix(2).contains { $0.words.prefix(3) == words.prefix(3) }
    }
}

/// A snapshot of local, completed Bluetooth rides for this rider. No activity
/// titles, route information, identifiers or raw sensor traces enter a prompt.
struct CoachHistory {
    let count, typicalSeconds, typicalWatts, reduced: Int
    let sameWorkout: Bool

    init?(ride: Ride, library: Library, before: Date, excluding: UUID? = nil) {
        guard ride.source == .bluetooth, !ride.mode.isTest, ride.rider.id == library.active,
              library.riders.contains(where: { $0.id == ride.rider.id }) else { return nil }
        let workout = ride.mode == .workout || ride.workoutStats != nil
        let planned = ride.blocks.reduce(0) { $0 + $1.seconds }
        let cutoff = before.addingTimeInterval(-90 * 86400)
        var seen = Set<UUID>()
        let rides = library.history.filter { item in
            guard item.id != excluding, item.isEligible(for: ride.rider.id, now: before),
                  item.date >= cutoff, item.date < before, item.assisted != true,
                  item.mode == (workout ? Mode.workout : .free).rawValue else { return false }
            if workout && (item.workoutCompleted != true || item.workoutStats == nil) { return false }
            let seconds = item.workoutStats?.duration ?? item.duration
            let watts = item.workoutStats?.average ?? item.average
            return seconds >= 300 && (1...4000).contains(watts)
        }.sorted { $0.date > $1.date }.filter { seen.insert($0.id).inserted }
        guard !rides.isEmpty else { return nil }
        let matching = rides.filter { item in
            guard workout, !ride.customWorkout, item.customWorkout == false,
                  item.workoutStats?.duration == planned else { return false }
            if let id = ride.workoutID { return item.workoutID == id }
            return item.workoutID == nil && item.title == ride.title && Workout.presets.contains { $0.name == ride.title }
        }
        sameWorkout = !matching.isEmpty
        let sample = (matching.isEmpty ? rides : matching).prefix(5)
        count = sample.count
        typicalSeconds = sample.map { $0.workoutStats?.duration ?? $0.duration }.sorted()[sample.count / 2]
        typicalWatts = sample.map { $0.workoutStats?.average ?? $0.average }.sorted()[sample.count / 2]
        reduced = sample.filter { $0.intensityChanges?.contains { $0.source == .manual && $0.lowered } == true }.count
    }

    var context: String {
        "Prior \(sameWorkout ? "same workout" : "similar rides"): \(count), typical \(typicalSeconds)s, \(typicalWatts) W. " +
            "Prior sessions with recorded manual reductions: \(reduced). Historical context only, never a target."
    }
}
#endif
