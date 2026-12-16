import Foundation

/// Only used for a long, steady work interval. Decisions run on the ride's
/// one-second clock, separately from trainer spin-up and manual intensity.
struct HeartRateControl {
    static let thresholdRange = 80...220
    static func goal(threshold: Int?, percent: Int?) -> Int? {
        guard let threshold, thresholdRange.contains(threshold), let percent else { return nil }
        return (threshold * percent + 50) / 100
    }

    private(set) var offset = 0
    private(set) var samples = 0
    private var sum = 0
    private var settled = false

    mutating func interrupt() {
        // Dropping the strap must never raise the load.
        offset = min(offset, 0)
        samples = 0
        sum = 0
        settled = false
    }

    mutating func resume(reduction: Int, ftp: Int) {
        interrupt()
        offset = max(-ftp / 10, min(0, reduction))
    }

    mutating func sample(bpm: Int?, goal: Int, ftp: Int, pedalling: Bool) {
        guard let bpm, (40...240).contains(bpm), pedalling else {
            interrupt()
            return
        }
        samples += 1
        sum += bpm
        guard samples == (settled ? 30 : 60) else { return }
        let mean = (sum + samples / 2) / samples
        let step = min(5, max(1, ftp / 50))
        if mean < goal - 3 && bpm < goal - 3 { offset = min(ftp / 10, offset + step) }
        if mean > goal + 3 && bpm > goal + 3 { offset = max(-ftp / 10, offset - step) }
        samples = 0
        sum = 0
        settled = true
    }
}
