import Foundation

enum CareerTab: String, CaseIterable {
    case overview = "Overview", badges = "Badges", missions = "Missions", stats = "Stats", garage = "Garage"
    var icon: String {
        switch self {
        case .overview: return "person.crop.circle.fill"
        case .badges: return "medal.fill"
        case .missions: return "scope"
        case .stats: return "chart.bar.fill"
        case .garage: return "tshirt.fill"
        }
    }
}

struct RideRewards {
    let rideXP, badgeXP, missionXP, oldLevel: Int
    var total: Int { rideXP + badgeXP + missionXP }
    let badges, missions: [Progression.Badge]
    let unlocks: [String]
    let records: [String]

    init(before: Progression, after: Progression, ride: RideSummary, history: [RideSummary]) {
        rideXP = after.rideXP - before.rideXP
        badgeXP = after.badgeXP - before.badgeXP
        missionXP = after.challengeXP - before.challengeXP
        oldLevel = before.level
        func newAwards(_ old: [Progression.Badge], _ current: [Progression.Badge]) -> [Progression.Badge] {
            let previous = Set(old.filter(\.earned).map(\.id))
            return current.filter { $0.earned && !previous.contains($0.id) }
        }
        badges = newAwards(before.badges, after.badges)
        missions = newAwards(before.challenges, after.challenges)
        unlocks = before.level < after.level ? ((before.level + 1)...after.level).flatMap(RiderKit.unlocks) : []
        var bests: [String] = []
        let comparable = history.filter { $0.id != ride.id && $0.courseID == ride.courseID && $0.isEligible(for: ride.riderID, now: ride.date) }
        if let sprint = ride.bestSprint, sprint < (comparable.compactMap(\.bestSprint).min() ?? .infinity) {
            bests.append(String(format: "Sprint  ·  %.2f s", sprint))
        }
        if before.rides > 0 {
            if ride.distance > before.longestDistance { bests.append(String(format: "Distance  ·  %.2f km", ride.distance / 1000)) }
            if ride.ascent > before.mostAscent, ride.ascent >= 1 { bests.append("Climbing  ·  \(Int(ride.ascent)) m") }
            if ride.duration > before.longestSeconds { bests.append("Time  ·  " + durationText(ride.duration)) }
            if ride.peak > before.peakWatts { bests.append("Peak  ·  \(ride.peak) W") }
            if let current = ride.analytics {
                let previous = history.filter { $0.id != ride.id && $0.isEligible(for: ride.riderID, now: ride.date) }
                    .compactMap(\.analytics)
                if ride.assisted != true, let time = current.bestLap,
                   let best = comparable.filter({ $0.assisted != true }).compactMap({ $0.analytics?.bestLap }).min(), time < best {
                    bests.append("Lap  ·  " + durationText(Int(time.rounded())))
                }
                func best(_ key: KeyPath<RideAnalytics, Int?>, _ name: String) {
                    if let watts = current[keyPath: key], let last = previous.compactMap({ $0[keyPath: key] }).max(), watts > last {
                        bests.append("\(name)  ·  \(watts) W")
                    }
                }
                best(\.best5s, "5 sec")
                best(\.best1min, "1 min")
                best(\.best5min, "5 min")
                best(\.best20min, "20 min")
            }
        }
        records = bests
    }
}

extension Progression {
    var fraction: Double { Double(levelXP) / Double(nextXP) }
    var collected: [Badge] { badges.filter(\.earned) }
    func featured(for rider: Rider) -> Badge? {
        collected.first { $0.id == rider.featuredBadgeID } ?? collected.last
    }

    /// The HUD previews progress. Only saving the ride grants the award.
    func tracked(for rider: Rider, ride: Ride? = nil) -> Challenge? {
        guard let mission = challenges.first(where: { $0.id == rider.trackedChallengeID }) else { return nil }
        guard let ride, ride.source == .bluetooth, ride.rider.id == rider.id else { return mission }
        switch mission.id {
        case "week.time": return mission.adding(floor(ride.elapsed) / 60)
        case "week.coast": return mission.adding(ride.distance / 1000)
        case "month.time": return mission.adding(floor(ride.elapsed) / 3600)
        case "month.climb": return mission.adding(ride.ascent)
        default: return mission
        }
    }
}

struct LocalStanding: Identifiable {
    var id: UUID { rider.id }
    let rider: Rider
    let level, xp: Int

    static func board(in library: Library, now: Date = Date()) -> [Self] {
        let rides = Dictionary(grouping: library.history, by: \.riderID)
        return library.riders.map { rider in
            let progress = Progression(rider: rider, history: rides[rider.id] ?? [], now: now)
            return Self(rider: rider, level: progress.level, xp: progress.xp)
        }.sorted { a, b in
            a.xp == b.xp ? a.rider.name.localizedStandardCompare(b.rider.name) == .orderedAscending : a.xp > b.xp
        }
    }
}

/// Celebrate volume milestones once on the ride clock. The finish transaction
/// calculates the actual rewards, including time-of-day and calendar changes.
struct RideMilestones {
    private(set) var current: Progression.Badge?
    private var seen = Set<String>()
    private var queue: [Progression.Badge] = []
    private var second = -1
    private var until = 0.0

    mutating func update(ride: Ride, progress: Progression) {
        guard ride.source == .bluetooth, Int(ride.elapsed) > second else { return }
        second = Int(ride.elapsed)
        for badge in progress.badges + progress.challenges where !badge.earned && !seen.contains(badge.id) {
            let value: Double
            switch badge.unit {
            case "min": value = Double(second) / 60
            case "h": value = Double(second) / 3600
            case "km": value = ride.distance / 1000
            case "m": value = ride.ascent
            default: continue
            }
            if badge.value + value >= Double(badge.target) {
                queue.append(badge.adding(value))
                seen.insert(badge.id)
            }
        }
        guard ride.elapsed >= until else { return }
        current = nil
        if ride.previousLap != nil && ride.lapElapsed < 7 { return }
        if !queue.isEmpty {
            current = queue.removeFirst()
            until = ride.elapsed + 6
        }
    }
}
