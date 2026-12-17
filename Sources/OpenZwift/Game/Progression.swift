import Foundation

/// A snapshot rebuilt from saved rides. There is no separate XP ledger to drift
/// out of sync when the app restarts, an export is retried or a week rolls over.
struct Progression: Equatable {
    struct Badge: Identifiable, Equatable {
        let id, name, icon, detail, period: String
        let xp, target: Int
        let value: Double
        let unit: String
        var earned: Bool { value >= Double(target) }
        var progress: Double { value / Double(target) }

        var progressText: String {
            // Truncate instead of rounding a near miss up to the target.
            let shown = unit == "km" || unit == "h" ? floor(value * 10) / 10 : floor(value)
            let current = shown == floor(shown) ? String(Int(shown)) : String(format: "%.1f", shown)
            return "\(current) / \(target)" + (unit.isEmpty ? "" : " \(unit)")
        }

        /// Live previews use the displayed unit and never affect saved XP.
        func adding(_ value: Double) -> Self {
            guard value.isFinite, value > 0 else { return self }
            return Self(id, name, icon, detail, self.value + value, target, unit, xp, period: period)
        }

        fileprivate init(_ id: String, _ name: String, _ icon: String, _ detail: String,
                         _ value: Double, _ target: Int, _ unit: String, _ xp: Int,
                         period: String = "Lifetime") {
            self.id = id
            self.name = name
            self.icon = icon
            self.detail = detail
            self.period = period
            self.xp = xp
            self.value = min(value, Double(target))
            self.target = target
            self.unit = unit
        }
    }

    typealias Challenge = Badge
    let level, xp: Int
    let levelDistance, nextLevelDistance: Double
    static let maxLevel = 100

    // Lifetime distance in kilometres. Small early increments let several
    // short rides unlock parts before the longer season milestones.
    private static let anchors = [
        (1, 0), (2, 10), (5, 46), (10, 150), (15, 350), (20, 650),
        (30, 1800), (40, 3500), (50, 6000), (60, 9000), (70, 13000),
        (80, 17600), (90, 23300), (100, 30000)
    ]
    private static let thresholds: [Double] = {
        zip(anchors, anchors.dropFirst()).flatMap { lo, hi in
            (lo.0..<hi.0).map { level in
                let t = Double(level - lo.0) / Double(hi.0 - lo.0)
                return (Double(lo.1) + t * Double(hi.1 - lo.1)).rounded() * 1000
            }
        } + anchors.suffix(1).map { Double($0.1) * 1000 }
    }()

    static func distanceRequired(for level: Int) -> Double {
        thresholds[min(maxLevel, max(1, level)) - 1]
    }

    var nextLevelText: String {
        guard level < Self.maxLevel else { return "Max level" }
        let remaining = nextLevelDistance - distance
        if remaining < 1000 { return "\(Int(remaining.rounded(.up))) m to Lv \(level + 1)" }
        return "\(Int((remaining / 1000).rounded(.up)).formatted()) km to Lv \(level + 1)"
    }

    func fraction(adding metres: Double = 0) -> Double {
        guard level < Self.maxLevel else { return 1 }
        return min(1, max(0, (distance + metres - levelDistance) / (nextLevelDistance - levelDistance)))
    }

    let title: String
    let badges: [Badge]
    let challenges: [Challenge]
    let winter: WinterPlan.Progress
    private(set) var workoutCompletions = [UUID: Int]()
    let rideXP, badgeXP, challengeXP: Int
    let rides, seconds, streak, bestStreak, longestSeconds, peakWatts, bestFTP: Int
    let distance, ascent, longestDistance, mostAscent: Double
    let weeklySeconds: Int
    let weeklyDistance, weeklyAscent: Double

    // Whole units per ride. Neither peak watts nor a streak changes the rate.
    static func baseXP(seconds: Int, distance: Double, ascent: Double) -> Int {
        let time = max(0, seconds) / 30
        let road = Int(exactly: floor(max(0, distance) / 500)) ?? 0
        let climb = Int(exactly: floor(max(0, ascent) / 20)) ?? 0
        return time + road + climb
    }

    init(rider: Rider, history: [RideSummary], now: Date = Date(), timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = timeZone
        func start(_ unit: Calendar.Component, _ date: Date) -> Date {
            calendar.dateInterval(of: unit, for: date)?.start ?? calendar.startOfDay(for: date)
        }
        let thisWeek = start(.weekOfYear, now)
        let thisMonth = start(.month, now)
        var weeks = [Date: Volume]()
        var months = [Date: Volume]()
        var lifetime = Volume()
        var winter = WinterPlan.Progress()
        let winterCalendar = WinterPlan.calendar(timeZone)
        var ids = Set<UUID>()
        var timeRecord = 0, powerRecord = 0, ftpRecord = 0
        var distanceRecord = 0.0, climbRecord = 0.0
        var workouts = 0, tests = 0, freeRides = 0
        var base = 0

        // Use the same accumulation order even when history is supplied in
        // reverse. Prefer the newest saved copy of a repeated activity ID.
        let eligible = history.filter { $0.isEligible(for: rider.id, now: now) }.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            if $0.duration != $1.duration { return $0.duration > $1.duration }
            return $0.id.uuidString < $1.id.uuidString
        }
        for ride in eligible {
            guard ids.insert(ride.id).inserted else { continue }

            // Before mode was stored, only ERG workouts used a plan name for
            // the ride title. Explicit metadata always wins on newer rides.
            let mode = Mode(rawValue: ride.mode ?? ride.title) ?? .workout
            let completed = mode == .workout && (ride.workoutCompleted ?? (ride.mode == nil))
            let custom = completed && (ride.customWorkout ?? !Workout.presets.contains { $0.name == ride.title })
            if completed {
                workouts += 1
                if ride.workoutCompleted == true, !custom, let id = ride.workoutID, WinterPlan.slots[id] == nil {
                    workoutCompletions[id, default: 0] += 1
                }
                winter.record(ride, calendar: winterCalendar)
            }
            if mode == .free { freeRides += 1 }
            if mode.isTest, let result = ride.ftp, result > 0 {
                tests += 1
                ftpRecord = max(ftpRecord, result)
            }
            timeRecord = max(timeRecord, ride.duration)
            powerRecord = max(powerRecord, ride.peak)
            distanceRecord = max(distanceRecord, ride.distance)
            climbRecord = max(climbRecord, ride.ascent)
            base += Self.baseXP(seconds: ride.duration, distance: ride.distance, ascent: ride.ascent) + ride.trafficXP
            let day = calendar.startOfDay(for: ride.date)
            lifetime.add(ride, custom: custom, day: day)
            weeks[start(.weekOfYear, day), default: Volume()].add(ride, custom: custom, day: day)
            months[start(.month, day), default: Volume()].add(ride, custom: custom, day: day)
        }

        rides = ids.count
        seconds = lifetime.seconds
        distance = lifetime.metres
        ascent = lifetime.climb
        longestSeconds = timeRecord
        longestDistance = distanceRecord
        mostAscent = climbRecord
        peakWatts = powerRecord
        bestFTP = ftpRecord

        // Calendar arithmetic keeps consecutive Mondays adjacent across DST
        // changes. This week may still be in progress, so it has a grace period.
        var last: Date?
        var run = 0, longest = 0
        for monday in weeks.keys.sorted() {
            let previous = calendar.date(byAdding: .weekOfYear, value: -1, to: monday)
            run = last != nil && previous == last ? run + 1 : 1
            longest = max(longest, run)
            last = monday
        }
        bestStreak = longest
        let lastWeek = calendar.date(byAdding: .weekOfYear, value: -1, to: thisWeek)
        streak = last == thisWeek || last == lastWeek ? run : 0

        let goal = min(7 * 24 * 60, max(1, rider.weeklyMinutes ?? 90))
        let week = weeks[thisWeek] ?? Volume()
        weeklySeconds = week.seconds
        weeklyDistance = week.metres
        weeklyAscent = week.climb
        challenges = week.weekly(goal: goal) + (months[thisMonth] ?? Volume()).monthly
        // Sum completed missions once per period, including older periods.
        // Adjusting the rider's personal time goal never re-prices history.
        challengeXP = weeks.values.reduce(0) { $0 + Self.reward($1.weekly(goal: goal)) }
            + months.values.reduce(0) { $0 + Self.reward($1.monthly) }

        let variety = [freeRides, workouts, tests].filter { $0 > 0 }.count
        self.winter = winter
        badges = lifetime.badges(rides: rides, workouts: workouts, tests: tests,
                                 variety: variety, bestStreak: bestStreak) + [
            Badge(WinterPlan.badgeID, "Winter Madness", "snowflake",
                  "Finish all four 45-minute plan rides each week for 13 weeks in one winter.",
                  Double(winter.bestSeason), 13, "weeks", 520)
        ]
        rideXP = base
        badgeXP = Self.reward(badges)
        xp = rideXP + badgeXP + challengeXP
        let rank = (Self.thresholds.lastIndex { $0 <= lifetime.metres } ?? 0) + 1
        level = rank
        levelDistance = Self.distanceRequired(for: rank)
        nextLevelDistance = Self.distanceRequired(for: rank + 1)
        switch rank {
        case 1: title = "New rider"
        case 2...4: title = "Coast explorer"
        case 5...9: title = "Club rider"
        case 10...14: title = "Rouleur"
        case 15...19: title = "Hill climber"
        case 20...29: title = "Road captain"
        case 30...39: title = "Stage racer"
        case 40...59: title = "Tour veteran"
        default: title = "Coastal legend"
        }
    }

    private static func reward(_ awards: [Badge]) -> Int {
        awards.reduce(0) { $0 + ($1.earned ? $1.xp : 0) }
    }

    private struct Volume {
        var seconds = 0, custom = 0
        var metres = 0.0, climb = 0.0
        var days = Set<Date>()
        var km: Double { metres / 1000 }
        var hours: Double { Double(seconds) / 3600 }

        mutating func add(_ ride: RideSummary, custom: Bool, day: Date) {
            seconds += ride.duration
            metres += ride.distance
            climb += ride.ascent
            if custom { self.custom += 1 }
            days.insert(day)
        }

        func weekly(goal: Int) -> [Challenge] {
            [
                Challenge("week.time", "Your weekly goal", "timer", "Ride for \(goal) minutes this week.",
                          Double(seconds) / 60, goal, "min", 0, period: "Weekly"),
                Challenge("week.coast", "Coastal loop", "water.waves", "Cover 20 km across your rides.",
                          km, 20, "km", 35, period: "Weekly"),
                Challenge("week.days", "Back in the saddle", "calendar", "Ride on two different days.",
                          Double(days.count), 2, "days", 25, period: "Weekly")
            ]
        }

        var monthly: [Challenge] {
            [
                Challenge("month.time", "Time on the bike", "clock.fill", "Spend four hours riding.",
                          hours, 4, "h", 80, period: "Monthly"),
                Challenge("month.climb", "Above the bay", "mountain.2.fill", "Climb 500 m in total.",
                          climb, 500, "m", 60, period: "Monthly"),
                Challenge("month.custom", "Your own plan", "slider.horizontal.3", "Finish two custom workouts.",
                          Double(custom), 2, "rides", 50, period: "Monthly")
            ]
        }

        func badges(rides: Int, workouts: Int, tests: Int, variety: Int, bestStreak: Int) -> [Badge] {
            let count = Double(rides), weeks = Double(bestStreak)
            return [
                Badge("rides.1", "First spin", "bicycle", "Save your first trainer ride.", count, 1, "", 20),
                Badge("rides.10", "Regular", "checkmark.seal.fill", "Complete 10 rides.", count, 10, "", 60),
                Badge("rides.50", "Fifty starts", "flag.fill", "Complete 50 rides.", count, 50, "", 150),
                Badge("rides.100", "Century club", "trophy.fill", "Complete 100 rides.", count, 100, "", 300),
                Badge("km.25", "Harbor tour", "sailboat.fill", "Ride 25 km in total.", km, 25, "km", 35),
                Badge("km.100", "Coast to coast", "water.waves", "Ride 100 km in total.", km, 100, "km", 75),
                Badge("km.500", "Open roads", "road.lanes", "Ride 500 km in total.", km, 500, "km", 160),
                Badge("km.1000", "Grand tour", "globe.europe.africa.fill", "Ride 1,000 km in total.", km, 1000, "km", 300),
                Badge("km.5000", "World traveler", "globe.americas.fill", "Ride 5,000 km in total.", km, 5000, "km", 600),
                Badge("climb.250", "Overlook", "binoculars.fill", "Climb 250 m in total.", climb, 250, "m", 35),
                Badge("climb.1000", "Ridgeline", "mountain.2.fill", "Climb 1,000 m in total.", climb, 1000, "m", 80),
                Badge("climb.5000", "Cloud level", "cloud.fill", "Climb 5,000 m in total.", climb, 5000, "m", 200),
                Badge("climb.10000", "High country", "bird.fill", "Climb 10,000 m in total.", climb, 10000, "m", 360),
                Badge("hours.1", "Golden hour", "sun.max.fill", "Ride for one hour in total.", hours, 1, "h", 35),
                Badge("hours.10", "Clockwork", "clock.fill", "Ride for 10 hours in total.", hours, 10, "h", 100),
                Badge("hours.24", "Around the clock", "moon.stars.fill", "Ride for 24 hours in total.", hours, 24, "h", 200),
                Badge("hours.100", "Time traveler", "hourglass", "Ride for 100 hours in total.", hours, 100, "h", 500),
                Badge("weeks.2", "Return ticket", "ticket.fill", "Ride two weeks in a row.", weeks, 2, "wk", 40),
                Badge("weeks.4", "In rhythm", "metronome.fill", "Ride four weeks in a row.", weeks, 4, "wk", 80),
                Badge("weeks.12", "Full season", "calendar.badge.checkmark", "Ride 12 weeks in a row.", weeks, 12, "wk", 250),
                Badge("workout.custom", "Made to measure", "slider.horizontal.3", "Finish a custom workout.", Double(custom), 1, "", 40),
                Badge("workout.10", "Interval artist", "chart.bar.fill", "Finish 10 workouts.", Double(workouts), 10, "", 100),
                Badge("test.1", "Benchmark", "gauge.with.dots.needle.67percent", "Record an FTP test result.", Double(tests), 1, "", 40),
                Badge("variety.3", "All-rounder", "square.grid.2x2.fill", "Try free ride, finish a workout and record an FTP test.", Double(variety), 3, "", 80)
            ]
        }
    }
}
