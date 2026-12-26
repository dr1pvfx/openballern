/// The recording clock runs only while riding. Reuse its one-second samples
/// for the bike computer, without keeping a second timeline or timer.
struct RideMetrics {
    private struct Mean {
        private var sum = 0, count = 0
        var value: Int? { count == 0 ? nil : (sum + count / 2) / count }

        mutating func add(_ sample: Int) {
            sum += sample
            count += 1
        }
    }

    private var heart = Mean(), cadence = Mean()
    private(set) var peakHeart: Int?
    var averageHeart: Int? { heart.value }
    var averageCadence: Int? { cadence.value }

    mutating func record(_ point: RidePoint) {
        if let bpm = point.heart, bpm > 0 {
            heart.add(bpm)
            peakHeart = max(peakHeart ?? 0, bpm)
        }
        // Zero rpm is coasting. Only absent readings are gaps.
        if let rpm = point.cadence, rpm >= 0 { cadence.add(rpm) }
    }
}

extension Ride {
    /// Until the window fills, the computer labels the exact span collected.
    var lastFiveMinutes: RideMetrics {
        points.suffix(300).reduce(into: RideMetrics()) { $0.record($1) }
    }

    func recentPower(seconds: Int, allowPartial: Bool = false) -> Int? {
        guard seconds > 0, !points.isEmpty, allowPartial || points.count >= seconds else { return nil }
        let recent = points.suffix(seconds)
        return (recent.reduce(0) { $0 + $1.watts } + recent.count / 2) / recent.count
    }

    /// The endpoints are 60 active seconds apart. Do not infer a rate
    /// across a disconnected sensor or while waiting for a full minute.
    var heartChangePerMinute: Int? {
        let recent = points.suffix(61)
        guard recent.count == 61, let first = recent.first, let last = recent.last,
              last.second - first.second == 60,
              let start = first.heart, let end = last.heart,
              recent.allSatisfy({ ($0.heart ?? 0) > 0 }) else { return nil }
        return end - start
    }
}
