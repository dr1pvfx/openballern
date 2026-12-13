import Foundation

/// A read-only companion to a map. Kept separate from imported
/// and community tiles so a rider cannot accidentally re-submit the survey.
final class MappedDetails: Decodable, Sendable {
    enum Kind: String, Decodable, Sendable {
        case tree, tree_row, hedge, orchard, vineyard, scrub, wetland, meadow, garden, pitch
        case bench, bicycle_parking, bus_stop, post_box, waste_basket, bollard

        var layer: String {
            switch self {
            case .tree, .bench, .bicycle_parking, .bus_stop, .post_box, .waste_basket, .bollard: return "poi"
            case .tree_row, .hedge: return "vegetation"
            default: return "landuse"
            }
        }

        var dimension: Int {
            switch self {
            case .tree, .bench, .bicycle_parking, .bus_stop, .post_box, .waste_basket, .bollard: return 1
            case .tree_row, .hedge: return 2
            default: return 3
            }
        }
    }

    struct Object: Decodable, Sendable {
        let kind: Kind
        let points: [SceneryPoint]
        let height, diameter_crown: Double?
        let leaf_type, leaf_cycle: String?

        var valid: Bool {
            guard (kind.dimension...256).contains(points.count),
                  kind.dimension != 1 || points.count == 1,
                  points.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) }),
                  !zip(points, points.dropFirst()).contains(where: { $0 == $1 }),
                  kind.dimension < 3 || points.first != points.last else { return false }
            if let height, !(height > 0 && height <= 120) { return false }
            if let diameter_crown, !(diameter_crown > 0 && diameter_crown <= 60) { return false }
            if let leaf_type, !["needleleaved", "broadleaved"].contains(leaf_type) { return false }
            if let leaf_cycle, !["deciduous", "evergreen", "semi_deciduous", "semi_evergreen"].contains(leaf_cycle) {
                return false
            }
            return true
        }

        var tags: [String:String] {
            var values = ["class": kind.rawValue]
            if let height { values["height"] = String(height) }
            if let diameter_crown { values["diameter_crown"] = String(diameter_crown) }
            values["leaf_type"] = leaf_type
            values["leaf_cycle"] = leaf_cycle
            return values
        }
    }

    let version, x, y: Int
    let objects: [Object]

    static func decode(_ data: Data, for id: RealTileID) throws -> MappedDetails {
        guard data.count <= 2_097_152 else { throw RealTileError.malformed }
        let tile = try JSONDecoder().decode(Self.self, from: data)
        guard id.z == 14, tile.version == 1, tile.x == id.x, tile.y == id.y,
              tile.objects.count <= 15_000, tile.objects.reduce(0, { $0 + $1.points.count }) <= 50_000,
              tile.objects.allSatisfy(\.valid) else { throw RealTileError.malformed }
        return tile
    }

    func features(track: RealTrack) -> [RealMapFeature] {
        let tile = RealTileID(z: 14, x: x, y: y)
        return objects.map { object in
            RealMapFeature(layer: object.kind.layer, kind: object.kind.dimension, tags: object.tags,
                           paths: [object.points.map { tile.project($0, track: track) }])
        }
    }
}
