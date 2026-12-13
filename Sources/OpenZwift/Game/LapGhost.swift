import Foundation

struct LapGhostPose: Equatable {
    let distance, speed, cadence, phase: Double
}

/// A single course-aligned lap. Store elapsed time, lap distance and cadence
/// every 40 m, with extra endpoints for stops. No identity or heart data.
struct LapGhost: Codable, Equatable {
    private struct Mark: Codable, Equatable {
        let t, d: Double
        var rpm: Int
        var phase = 0.0
        enum CodingKeys: String, CodingKey { case t, d, rpm }
    }

    private let marks: [Mark]
    var time: Double { marks[marks.count - 1].t }

    var length: Double { marks[marks.count - 1].d }

    init?(points: [RidePoint], world: RideWorld = .azure, routeOffset: Double = 0) {
        guard world.track == nil else { return nil }
        let length = world.length
        guard let best = CourseLapTimes(points: points, length: length, routeOffset: routeOffset).best else { return nil }

        var track: [Mark] = []
        var next = 1
        var stopped = false
        let steps = Int(length / 40)
        var previous = Mark(t: 0, d: 0, rpm: 0)
        for point in points where Double(point.second) > best.start {
            let rpm = min(300, max(0, point.cadence ?? (point.watts > 0 ? 80 : 0)))
            if track.isEmpty {
                previous.rpm = rpm
                track.append(previous)
            }
            let current = Mark(t: min(best.duration, Double(point.second) - best.start),
                               d: min(length, point.distance - best.base), rpm: rpm)
            if stopped != (current.d == previous.d) {
                stopped.toggle()
                previous.rpm = 0
                if track.last?.t == previous.t { track[track.count - 1].rpm = 0 }
                else { track.append(previous) }
            }
            while next <= steps && current.d >= length * Double(next) / Double(steps) {
                let d = length * Double(next) / Double(steps)
                let fraction = (d - previous.d) / (current.d - previous.d)
                let t = next == steps ? best.duration : previous.t + fraction * (current.t - previous.t)
                let rpm = Double(previous.rpm) + fraction * Double(current.rpm - previous.rpm)
                track.append(Mark(t: t, d: d, rpm: Int(rpm.rounded())))
                next += 1
            }
            if next > steps { break }
            previous = current
        }
        self.init(track: track)
    }

    private init?(track: [Mark]) {
        guard track.first?.t == 0, track.first?.d == 0, RideWorld.allCases.contains(where: { $0.length == track.last?.d }) else { return nil }
        var result = track
        for i in track.indices {
            let end = track[i]
            guard end.t.isFinite, (0...300).contains(end.rpm) else { return nil }
            if i == 0 { continue }
            let begin = result[i - 1]
            guard end.t > begin.t, end.d >= begin.d else { return nil }
            // Integrate the linearly interpolated cadence in radians. Rebuild
            // this cache after decoding so seeking never depends on frame rate.
            result[i].phase = begin.phase + Double(begin.rpm + end.rpm) * (end.t - begin.t) * .pi / 60
        }
        marks = result
    }

    init(from decoder: Decoder) throws {
        let data = try decoder.singleValueContainer()
        guard let lap = Self(track: try data.decode([Mark].self)) else {
            throw DecodingError.dataCorruptedError(in: data, debugDescription: "Invalid lap checkpoints")
        }
        self = lap
    }

    func encode(to encoder: Encoder) throws {
        var data = encoder.singleValueContainer()
        try data.encode(marks)
    }

    private func interval(before test: (Mark) -> Bool) -> (Mark, Mark) {
        var low = 0, high = marks.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if test(marks[mid]) { high = mid } else { low = mid }
        }
        return (marks[low], marks[high])
    }

    func pose(lap: Int, elapsed: Double) -> LapGhostPose? {
        guard lap >= 0, elapsed.isFinite, (0...time).contains(elapsed) else { return nil }
        let (a, b) = interval { $0.t > elapsed }
        let speed = (b.d - a.d) / (b.t - a.t)
        let dt = elapsed - a.t
        let rpm = Double(a.rpm) + Double(b.rpm - a.rpm) * dt / (b.t - a.t)
        let angle = a.phase + (Double(a.rpm) + rpm) * dt * .pi / 60
        return LapGhostPose(distance: Double(lap) * length + a.d + speed * dt,
                            speed: speed, cadence: rpm, phase: angle.truncatingRemainder(dividingBy: 2 * .pi))
    }

    /// Compare arrival times at the same lap-local distance. Negative = ahead.
    func delta(distance: Double, elapsed: Double) -> Double {
        guard distance.isFinite, elapsed.isFinite else { return 0 }
        if distance < 0 { return elapsed }
        if distance >= length { return elapsed - time }
        // A stopped ghost occupies one position for a range of times.
        // Report a tie throughout that range instead of a growing deficit.
        let (a, b) = interval { $0.d > distance || ($0.d == distance && $0.t >= elapsed) }
        if a.d == b.d { return elapsed - min(b.t, max(a.t, elapsed)) }
        let arrival = a.t + (distance - a.d) * (b.t - a.t) / (b.d - a.d)
        return elapsed - arrival
    }
}
