import Foundation
import simd

/// Local, read-only measurements paired with the bundled z14 footprints.
/// Never turn a source survey into an editable or publishable map tile.
final class SurveyDetails: Decodable, Sendable {
    enum Shape: Int, Decodable, Sendable { case unknown = -1, flat, gabled, hipped, pyramidal }

    final class Roof: Decodable, Sendable {
        let index: Int
        let midpoint: SceneryPoint
        let shape: Shape
        let height: Double?
        let rise: Double
        let color: UInt32?

        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            index = try c.decode(Int.self)
            midpoint = try SurveyDetails.position(&c)
            shape = try c.decode(Shape.self)
            let top = try c.decode(Double.self)
            rise = try c.decode(Double.self)
            let rgb = try c.decode(Int.self)
            guard c.isAtEnd, (0..<4000).contains(index), top == 0 || (1...1000).contains(top),
                  (0...1000).contains(rise), (-1...0xffffff).contains(rgb) else { throw RealTileError.malformed }
            height = top == 0 ? nil : top
            color = UInt32(exactly:rgb)
        }
    }

    struct Canopy: Decodable, Sendable {
        let position: SceneryPoint
        let height, diameter: Float

        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            position = try SurveyDetails.position(&c)
            height = try c.decode(Float.self)
            diameter = try c.decode(Float.self)
            guard c.isAtEnd, (1...85).contains(height), (0.5...32).contains(diameter) else {
                throw RealTileError.malformed
            }
        }
    }

    private static func position(_ c: inout UnkeyedDecodingContainer) throws -> SceneryPoint {
        let p = SceneryPoint(try c.decode(Double.self), try c.decode(Double.self))
        guard (0...1).contains(p.x), (0...1).contains(p.y) else { throw RealTileError.malformed }
        return p
    }

    let id: RealTileID
    let credit: String
    let roofs: [Roof]
    let trees: [Canopy]

    private enum Keys: CodingKey { case version, x, y, credit, roofs, trees }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy:Keys.self)
        id = RealTileID(z:14,x:try c.decode(Int.self,forKey:.x),y:try c.decode(Int.self,forKey:.y))
        credit = try c.decode(String.self,forKey:.credit)
        guard try c.decode(Int.self,forKey:.version) == 1, (0..<16384).contains(id.x), (0..<16384).contains(id.y),
              (1...512).contains(credit.utf8.count), credit == credit.trimmingCharacters(in:.whitespacesAndNewlines),
              credit.rangeOfCharacter(from:.controlCharacters.union(.newlines)) == nil else { throw RealTileError.malformed }
        var r = try c.nestedUnkeyedContainer(forKey:.roofs)
        var t = try c.nestedUnkeyedContainer(forKey:.trees)
        guard (r.count ?? 0) <= 4000, (t.count ?? 0) <= 20_000 else { throw RealTileError.malformed }
        var measured = [Roof](), seen = Set<Int>()
        while !r.isAtEnd {
            let item = try r.decode(Roof.self)
            guard seen.insert(item.index).inserted else { throw RealTileError.malformed }
            measured.append(item)
        }
        roofs = measured
        var canopy = [Canopy]()
        while !t.isAtEnd {
            guard canopy.count < 20_000 else { throw RealTileError.malformed }
            canopy.append(try t.decode(Canopy.self))
        }
        trees = canopy
    }

    static func decode(_ data: Data, for id: RealTileID) throws -> SurveyDetails {
        guard data.count <= 4_194_304 else { throw RealTileError.malformed }
        let details = try JSONDecoder().decode(Self.self,from:data)
        guard details.id == id else { throw RealTileError.malformed }
        return details
    }

    /// Check the normalized bounds as well as the object index. An older
    /// survey must not give a different building the wrong roof.
    func apply(to features: inout [RealMapFeature], from tile: MapTile) {
        guard tile.id == id, features.count == tile.objects.count else { return }
        for roof in roofs where tile.objects.indices.contains(roof.index) {
            let item = tile.objects[roof.index]
            guard item.kind == .building else { continue }
            var lo = SceneryPoint(repeating:1), hi = SceneryPoint.zero
            for p in item.points {
                lo = simd_min(lo,p)
                hi = simd_max(hi,p)
            }
            if length_squared((lo+hi)*0.5-roof.midpoint) < 1e-8 {
                features[roof.index].surveyRoof = roof
            }
        }
    }
}
