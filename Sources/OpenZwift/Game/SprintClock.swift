import Foundation

/// Crossings are interpolated within the simulation step. Pausing mid-segment
/// forfeits this lap's attempt, including a pause during a workout.
struct SprintClock: Codable {
    private(set) var startedAt: Double?
    private(set) var finishedAt: Double?
    private(set) var last: Double?
    private(set) var best: Double?
    private(set) var attempts = 0

    mutating func interrupt() { startedAt = nil }

    mutating func advance(world: RideWorld, from: Double, to: Double, at time: Double, duration: Double) {
        guard to > from, duration > 0 else { return }
        let base = floor(from / world.length) * world.length
        let start = base + world.sprintStart, end = base + world.sprintEnd
        func crossing(_ gate: Double) -> Double { time + duration * (gate - from) / (to - from) }
        if from < start && to >= start { startedAt = crossing(start) }
        if from < end, to >= end, let begin = startedAt {
            let finish = crossing(end)
            startedAt = nil
            finishedAt = finish
            last = finish - begin
            best = min(best ?? .infinity, finish - begin)
            attempts += 1
        }
    }
}
