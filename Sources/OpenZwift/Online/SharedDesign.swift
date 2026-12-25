import Foundation

/// Only explicitly selected cosmetics travel online. No profile names, local
/// look names, photos or files. The wire value is bounded and treated as
/// untrusted even when it comes from our own server.
enum SharedDesign {
    static func encode(_ kit: RiderKit) -> String? {
        var values = DesignCatalog.values(kit)
        // The private Garage keeps measured dimensions. Nearby riders get cosmetics only.
        removeMeasurements(from: &values)
        guard (try? DesignCatalog.applying(values,to:.standard)) != nil else { return nil }
        // Earlier clients can render the new mark through the existing mask format.
        for field in DesignCatalog.fields where field.kind == .logo && values[field.key] == KitDecal.openballern {
            values[field.key] = KitDecal.openballernMask
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
        guard let data = try? encoder.encode(values), data.count <= 4608 else { return nil }
        return data.base64EncodedString()
    }

    static func decode(_ text: String, bike: String) -> RiderKit? {
        guard !text.isEmpty, text.utf8.count <= 6144, let data = Data(base64Encoded:text),
              var values = try? JSONDecoder().decode([String:String].self,from:data),
              values["clubBike"] == bike, values.count <= DesignCatalog.fields.count else { return nil }
        removeMeasurements(from: &values)
        return try? DesignCatalog.applying(values,to:.standard)
    }

    private static func removeMeasurements(from values: inout [String:String]) {
        if let record = values[MeasuredBuild.field], MeasuredBuild(record: record) != nil {
            values[MeasuredBuild.field] = nil
        }
    }
}

/// A missing design is unchanged. An empty string explicitly withdraws
/// the last one. WebSocket ordering preserves deltas within a connection.
struct DesignSender {
    private var sent: RiderKit?
    mutating func update(_ rider: Rider) -> String? {
        let next: RiderKit? = rider.shareDesign == true ? (rider.kit ?? .standard) : nil
        guard next != sent else { return nil }
        sent = next
        return next.flatMap(SharedDesign.encode) ?? ""
    }
}
