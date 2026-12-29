import Foundation

/// Compact results saved with a ride. The raw timeline stays in the activity
/// file, so opening Stats doesn't need to read or decode every recorded ride.
struct RideAnalytics: Codable, Equatable {
    let best5s: Int?
    let best1min: Int?
    let best5min: Int?
    let best20min: Int?
    let bestLap: Double?
    let laps: Int

    init(points: [RidePoint], world: RideWorld = .azure, routeOffset: Double = 0, routeLength: Double? = nil) {
        func bestPower(seconds: Int) -> Int? {
            guard points.count >= seconds else { return nil }
            var sum = 0, count = 0
            var best: Int?
            for i in points.indices {
                if i > 0 && points[i].second != points[i - 1].second + 1 {
                    sum = 0
                    count = 0
                }
                sum += points[i].watts
                count += 1
                if count > seconds { sum -= points[i - seconds].watts }
                if count >= seconds { best = max(best ?? 0, sum) }
            }
            return best.map { Int((Double($0) / Double(seconds)).rounded()) }
        }
        best5s = bestPower(seconds: 5)
        best1min = bestPower(seconds: 60)
        best5min = bestPower(seconds: 300)
        best20min = bestPower(seconds: 1200)

        let times = CourseLapTimes(points: points, length: routeLength ?? world.length, routeOffset: routeOffset)
        bestLap = times.best?.duration
        laps = times.count
    }
}

/// Ghosts and records share the same interpolated start-line crossings.
/// The first, incomplete pass after joining a rider is always untimed.
struct CourseLapTimes {
    private(set) var count = 0
    private(set) var best: (start: Double, duration: Double, base: Double)?
    private(set) var lapStart: Double?
    private(set) var previousLap: Double?

    init(points: [RidePoint], length: Double, routeOffset: Double) {
        guard length.isFinite, length > 0, (0..<length).contains(routeOffset) else { return }
        var distance = 0.0, time = 0.0
        lapStart = routeOffset == 0 ? 0 : nil
        for point in points {
            let end = Double(point.second)
            guard point.distance.isFinite, point.distance >= distance, end > time else { break }
            let boundary = (floor((distance + routeOffset) / length) + 1) * length - routeOffset
            if end != time + 1 || point.distance - distance > length {
                lapStart = nil
            } else if point.distance >= boundary, point.distance > distance {
                let crossing = time + (boundary - distance) / (point.distance - distance)
                if let lapStart {
                    let duration = crossing - lapStart
                    previousLap = duration
                    if duration < (best?.duration ?? .infinity) {
                        best = (lapStart, duration, boundary - length)
                    }
                    count += 1
                }
                lapStart = crossing
            }
            distance = point.distance
            time = end
        }
    }
}

struct RiderStats {
    enum Period: Int, CaseIterable {
        case week = 7, month = 30, all = 0
    }

    struct Totals {
        var count = 0
        var meters = 0.0
        var climb = 0.0
        var seconds = 0
        var work = 0
        var estimatedCalories = 0
        var laps = 0
        private var wattSeconds = 0.0
        var average: Double { seconds > 0 ? wattSeconds / Double(seconds) : 0 }

        mutating func add(_ ride: RideSummary) {
            count += 1
            meters += ride.distance
            climb += ride.ascent
            seconds += ride.duration
            work += ride.kilojoules
            estimatedCalories += ride.estimatedCalories
            let length = ride.routeLength ?? ride.world.length
            let offset = ride.routeOffset ?? 0
            let leadIn = offset > 0 ? length - offset : 0
            if length.isFinite, length > 0, (0..<length).contains(offset) {
                laps += Int(exactly: floor(max(0, ride.distance - leadIn) / length)) ?? 0
            }
            wattSeconds += Double(ride.average) * Double(ride.duration)
        }
    }

    struct Bucket {
        let start: Date
        let lastDay: Date
        var totals = Totals()
    }

    let rides: [RideSummary]
    let daysPerBucket: Int
    let activeDays: Int
    private(set) var totals = Totals()
    private(set) var previous = Totals()
    private(set) var buckets: [Bucket]

    init(history: [RideSummary], riderID: UUID, period: Period, now: Date = Date(),
         calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date {
            calendar.date(byAdding: .day, value: offset, to: today) ?? today
        }
        func age(_ date: Date) -> Int {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day ?? 0
        }
        var ids = Set<UUID>()
        rides = history.filter { $0.isEligible(for: riderID, now: now) && ids.insert($0.id).inserted }
        let days = period == .all ? max(7, age(rides.map(\.date).min() ?? today) + 1) : period.rawValue
        // Keep every ride visible. Longer histories use equally sized groups
        // of whole calendar days, with at most 31 bars.
        let width = [1, 7, 28, 91, 365].first(where: { days <= $0 * 31 }) ?? (days + 30) / 31
        daysPerBucket = width
        let count = (days + width - 1) / width
        buckets = (0..<count).map { i in
            let last = (i - count + 1) * width
            return Bucket(start: day(last - width + 1), lastDay: day(last))
        }

        var daysRidden = Set<Int>()
        for ride in rides {
            let offset = age(ride.date)
            if (0..<days).contains(offset) {
                daysRidden.insert(offset)
                totals.add(ride)
                buckets[count - 1 - offset / width].totals.add(ride)
            } else if (days..<(days * 2)).contains(offset) {
                previous.add(ride)
            }
        }
        activeDays = daysRidden.count
    }
}
