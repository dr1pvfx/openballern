import Foundation

/// Gameplay approximations for an in-line wake. Distances are measured between
/// bike centres (about 1.8 m apart at wheel contact) or from bumper to wheel.
/// See Spoelstra et al. (2021), doi:10.1016/j.jweia.2021.104797 and
/// Blocken et al. (2023), "Impact of a nearby car on the drag of a cyclist".
enum Drafting {
    static let lane = 1.48

    static func rider(gap: Double, offset: Double) -> Double {
        guard gap > 1.8, gap < 18 else { return 0 }
        let clear = gap - 1.8
        let width = 0.55 + 0.04 * clear
        let aligned = exp(-pow(offset / width, 2))
        return 0.38 * aligned / (1 + clear / 3) * min(1, clear / 0.2, (18 - gap) / 4)
    }

    static func car(clearance: Double) -> Double {
        guard clearance > 0, clearance < 50 else { return 0 }
        return 0.6 / (1 + clearance / 5) * min(1, (50 - clearance) / 10)
    }

    /// The centred wake is lost in a crosswind or a faster tailwind.
    static func sheltered(_ reduction: Double, speed: Double, air: RoadAir) -> Double {
        let axial = speed + air.head
        guard axial > 0, reduction > 0 else { return 0 }
        return reduction / (1 + pow(3 * air.cross / axial, 2))
    }
}

/// Weight by active riding time, trimming even a fractional oldest slice.
/// Constant CdA (including the entire solo ride) costs just one entry.
struct DragAverage {
    private var slices: [(area: Double, seconds: Double)] = []
    private var duration = 0.0
    private var integral = 0.0
    var value: Double? { duration > 0 ? integral / duration : nil }

    mutating func record(_ area: Double, seconds: Double) {
        guard seconds > 0 else { return }
        if slices.last?.area == area {
            slices[slices.count - 1].seconds += seconds
        } else {
            slices.append((area, seconds))
        }
        duration += seconds
        integral += area * seconds
        while duration > 3, let first = slices.first {
            let removed = min(duration - 3, first.seconds)
            duration -= removed
            integral -= first.area * removed
            if removed == first.seconds { slices.removeFirst() }
            else { slices[0].seconds -= removed }
        }
    }
}
