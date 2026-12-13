import Foundation

/// Local profile settings. None of these fields belong to the shared kit,
/// multiplayer messages, or the MCP design catalogue.
struct BodyProfile: Codable, Equatable, Sendable {
    enum Source: String, Codable, CaseIterable {
        case proportions = "Height & weight", estimate = "Estimate", entered = "Enter %"
    }
    enum Sex: String, Codable, CaseIterable {
        case female = "Female", male = "Male"
    }

    var height = 178
    var source = Source.proportions
    var age: Int?
    var sex: Sex?
    var percent: Double?

    var valid: Bool {
        (120...225).contains(height)
            && (age.map { (18...83).contains($0) } ?? true)
            && (percent.map { (1...75).contains($0) } ?? true)
    }

    /// Adult regression, Deurenberg et al. (1991), PMID 2043597. Display
    /// only with both inputs specified and within the model's sample bounds.
    func fatPercent(weight: Double) -> Double? {
        guard valid else { return nil }
        switch source {
        case .proportions: return nil
        case .entered: return percent
        case .estimate:
            guard let age, let sex else { return nil }
            let metres = Double(height) / 100
            let bmi = weight / (metres * metres)
            guard (13.9...40.9).contains(bmi) else { return nil }
            let value = 1.20 * bmi + 0.23 * Double(age) - (sex == .male ? 10.8 : 0) - 5.4
            return (1...75).contains(value) ? value : nil
        }
    }

    func ready(weight: Double) -> Bool {
        valid && (source == .proportions || fatPercent(weight: weight) != nil)
    }

    func model(weight: Double) -> RiderBody {
        RiderBody(height: Double(height), weight: weight, fat: fatPercent(weight: weight))
    }
}

/// Dimensionless, bounded controls for mesh construction and bike fitting.
/// Shape-only mode makes no numerical body fat claim. Fat and lean volume
/// are drawn independently where additional composition data is available.
struct RiderBody: Equatable, Sendable {
    let stature, mass, softness, muscle: Float
    static let standard = RiderBody(height: 178, weight: 75)

    init(height: Double, weight: Double, fat: Double? = nil) {
        let cm = height.isFinite && height > 0 ? height : 178
        let kg = weight.isFinite && weight > 0 ? weight : 75
        let baseline = 75.0 / (1.78 * 1.78)
        let bmi = kg / ((cm / 100) * (cm / 100))
        let delta = bmi - baseline
        stature = Float(min(1.15, max(0.85, cm / 178)))
        mass = Float(tanh(delta / (delta < 0 ? 8 : 13)))
        if let fat, (1...75).contains(fat) {
            let lean = bmi * (1 - fat / 100)
            muscle = Float(tanh((lean - baseline * 0.8) / 5.5))
            softness = Float(tanh((fat - 20) / 17))
        } else {
            softness = mass * 0.76
            muscle = mass * 0.41
        }
    }
}

extension Rider {
    var body: RiderBody { (bodyProfile ?? BodyProfile()).model(weight: weight) }
}
