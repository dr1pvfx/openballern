import Foundation

/// User-facing values use percent grade, seconds and the FTMS drag units shown
/// by the editor. The fixed unload command and transport timeouts stay outside
/// the profile so a calibration cannot weaken them.
struct ShiftingTuning: Codable, Equatable {
    struct Field: Identifiable {
        let id: String
        let label: String
        let range: ClosedRange<Double>
        let initial: Double
        let step: Double

        init(_ id: String, _ label: String, _ range: ClosedRange<Double>, _ initial: Double, _ step: Double) {
            self.id = id
            self.label = label
            self.range = range
            self.initial = initial
            self.step = step
        }
    }

    static let curve: [Field] = [
        .init("base", "Gear 12 offset (% grade)", -2...4, 0.9, 0.05),
        .init("spread", "Gear curve scale", 0...7, 3.65, 0.05),
        .init("progression", "Gear curve multiplier per gear", 1...1.2, 1.12, 0.001),
        .init("gain", "Positive gear offset gain", 0.25...1.5, 1, 0.01),
        .init("uphill", "Uphill grade gain", 0...1, 0.55, 0.01),
        .init("uphillProgression", "Uphill multiplier per gear", 1...1.08, 1.032, 0.001),
        .init("downhill", "Downhill grade gain", 0...0.6, 0.25, 0.01),
        .init("taper", "Gears over which low-load taper fades", 1...12, 8, 1),
        .init("relief", "Low-gear relief (% grade)", 0...4, 2, 0.05),
        .init("minimum", "Minimum load (% grade)", -3.9...0, -3.9, 0.05),
        .init("maximum", "Maximum load (% grade)", 0...14, 14, 0.05)
    ]
    static let response: [Field] = [
        .init("shiftStep", "First shift rise limit (% grade)", 0.05...2, 2, 0.05),
        .init("rampStep", "Subsequent rise limit (% grade)", 0.05...0.5, 0.5, 0.05),
        .init("shiftInterval", "First shift write interval (s)", 0.075...1, 0.075, 0.005),
        .init("rampInterval", "Subsequent write interval (s)", 0.4...1.5, 0.4, 0.05),
        .init("rolling", "Rolling resistance (×0.0001)", 0...40, 40, 1),
        .init("windDrag", "Air drag (×0.01 kg/m)", 0...20, 20, 1)
    ]
    static let gears = (2...24).map { Field("gear\($0)", "Gear \($0) correction (% grade)", -4...4, 0, 0.05) }
    static let fields = curve + response + gears
    private static let byID = Dictionary(uniqueKeysWithValues: fields.map { ($0.id, $0) })
    static let standard = Self()

    private(set) var changes: [String: Double] = [:]
    var values: [String: Double] {
        Dictionary(uniqueKeysWithValues: Self.fields.map { ($0.id, self[$0.id]) })
    }
    subscript(_ id: String) -> Double { changes[id] ?? Self.byID[id]!.initial }

    func updating(_ patch: [String: Double]) -> Self? {
        var next = self
        for (id, value) in patch {
            guard let field = Self.byID[id], field.range.contains(value) else { return nil }
            let scaled = ((value - field.range.lowerBound) / field.step).rounded() * field.step
            let rounded = min(field.range.upperBound, (1000 * (field.range.lowerBound + scaled)).rounded() / 1000)
            next.changes[id] = rounded == field.initial ? nil : rounded
        }
        guard next["shiftInterval"] <= next["rampInterval"] else { return nil }
        return next
    }

    var shiftInterval: TimeInterval { self["shiftInterval"] }
    var rampInterval: TimeInterval { self["rampInterval"] }
    var shiftRise: Int { Int((self["shiftStep"] * 100).rounded()) }
    var rampRise: Int { Int((self["rampStep"] * 100).rounded()) }

    func grade(_ gradePercent: Double, gear: Int, strength: Double?) -> Int {
        let gear = min(24, gear)
        guard gear > 1 else { return -400 }
        let slope = gradePercent.isFinite ? gradePercent : 0
        let gain = strength.map { min(1.25, max(0.65, $0)) } ?? self["gain"]
        func load(_ gear: Int) -> Double {
            let step = Double(gear - 12)
            let terrain = slope > 0 ? self["uphill"] * slope * pow(self["uphillProgression"], step) : self["downhill"] * slope
            let offset = self["base"] + self["spread"] * (pow(self["progression"], step) - 1)
            let low = min(1, Double(gear - 1) / self["taper"])
            return terrain * low + (offset > 0 ? offset * gain : offset) - (1 - low) * self["relief"] + self["gear\(gear)"]
        }
        // Keep custom gear tables progressive, even if an individual correction
        // would otherwise cause a downshift to request more resistance.
        let requested = strength != nil ? load(gear) : (2...gear).lazy.map(load).max()!
        let clamped = min(self["maximum"], max(self["minimum"], requested))
        return Int((clamped * 20).rounded()) * 5
    }
}
