import Foundation

/// A measured custom bike carries its own loaded weight. Profile calibration
/// can still override it, and choosing a different frame clears the build.
struct MeasuredBuild: Equatable {
    let tyreMM: Int
    let crankMM: Int
    let grams: Int

    var kg: Double { Double(grams) / 1000 }
    var crankMetres: Float { Float(crankMM) / 1000 }
    var summary: String {
        "\(tyreMM) mm tyres · \(crankMM) mm cranks · \(kg.formatted()) kg"
    }

    // A compact spec plate fits Companion's existing top-tube decal field.
    // Require explicit units and the exact opt-in format. Ordinary labels,
    // component names and rider identity never determine the fit.
    static let field = "topTubeName"
    var record: String { "@\(tyreMM)mm/\(crankMM)mm/\(grams)g" }

    init?(record: String) {
        guard record.utf8.count <= DesignCatalog.textLimit, record.first == "@" else { return nil }
        let parts = record.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let tyre = Int(parts[0].dropLast(2)), (23...55).contains(tyre),
              let crank = Int(parts[1].dropLast(2)), (145...175).contains(crank),
              let mass = Int(parts[2].dropLast()), SpeedSettings.bikeRange.contains(Double(mass) / 1000) else { return nil }
        tyreMM = tyre
        crankMM = crank
        grams = mass
        guard self.record == record else { return nil }
    }
}

extension RiderKit {
    var measuredBuild: MeasuredBuild? {
        guard catalogueBike == nil, bonusBike == nil, let clubBike, clubBike != .kubikes, clubBike != .zwiftRide,
              let record = design?[MeasuredBuild.field] else { return nil }
        return MeasuredBuild(record: record)
    }
    var crankLength: Float { measuredBuild?.crankMetres ?? model.fit.crankLength }
}
