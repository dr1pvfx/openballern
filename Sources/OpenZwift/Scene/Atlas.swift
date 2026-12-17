import Foundation
import simd

/// Private companion to the world builder. Only the base map has a wire
/// format. The scene and its imagery never enter the map submission store.
final class AtlasTile: Decodable, Sendable {
    let version: Int
    let tile: MapTile
    let credits: [String]
    let look: [String]
    let trees: [SIMD4<Double>]
    let lamps: [SceneryPoint]
    let ways: [Way]
    let solids: [Solid]
    let ground: Data?
    let pro: Pro?

    // Explicit Game styles remain available for comparisons. In automatic
    // mode use the PRO orthophoto wherever the pack supplies one.
    func wantsPhoto(_ style: MapStyle?) -> Bool {
        style == .high || (style == nil && pro != nil && ground != nil)
    }

    func base(_ style: MapStyle?) -> MapTile {
        wantsPhoto(style) ? MapLibrary.textured(self) ?? tile : tile
    }

    /// Optional survey overlay. Version 1 files keep the same base objects,
    /// ways and credits so older readers can still load those layers.
    struct Pro: Decodable, Sendable {
        struct Street: Decodable, Sendable {
            let index: Int
            let name, surface: String?
            let bridge: Bool?
        }
        struct Point: Decodable, Sendable {
            let kind: String
            let xy: SceneryPoint
            let name: String?
        }
        struct Area: Decodable, Sendable {
            let kind: String
            let path: [SceneryPoint]
        }
        struct Facade: Decodable, Sendable {
            let index: Int
            let material, paint: String?
        }
        let version: Int
        let streets: [Street]
        let points: [Point]
        let areas: [Area]
        let roofs: [SurveyDetails.Roof]
        let facades: [Facade]
        // Optional per-survey overrides. Indices address solids, not base objects.
        let solidFacades: [Facade]?

        func validate(tile: MapTile, ways: [Way], solids: [Solid]) throws {
            func label(_ name: String?) -> Bool {
                guard let name else { return true }
                return name.utf8.count <= 192 && name.rangeOfCharacter(from:.controlCharacters) == nil
            }
            func building(_ i: Int) -> Bool {
                tile.objects.indices.contains(i) && tile.objects[i].kind == .building
            }
            let styles = solidFacades ?? []
            guard styles.count <= solids.count, Set(styles.map(\.index)).count == styles.count,
                  styles.allSatisfy({ solids.indices.contains($0.index) && ($0.material?.utf8.count ?? 0) <= 16
                      && ($0.paint?.utf8.count ?? 0) <= 7 }),
                  version == 1, streets.count <= ways.count, points.count <= 4000,
                  areas.count <= 2000, areas.reduce(0, { $0 + $1.path.count }) <= 32000,
                  roofs.count <= tile.objects.count, facades.count <= tile.objects.count,
                  Set(streets.map(\.index)).count == streets.count,
                  streets.allSatisfy({ ways.indices.contains($0.index) && label($0.name)
                      && [nil,"paved","unpaved"].contains($0.surface) }),
                  points.allSatisfy({ AtlasTile.valid($0.xy) && label($0.name) &&
                      ["place","bench","bus_stop","bicycle_parking","waste_basket","bollard","post_box"].contains($0.kind) }),
                  areas.allSatisfy({ $0.kind.utf8.count <= 32 && (3...256).contains($0.path.count)
                      && $0.path.allSatisfy(AtlasTile.valid) }),
                  roofs.allSatisfy({ building($0.index) }),
                  facades.allSatisfy({ building($0.index) && ($0.material?.utf8.count ?? 0) <= 16
                      && ($0.paint?.utf8.count ?? 0) <= 7 })
            else { throw RealTileError.malformed }
        }
    }

    private static func valid(_ p: SceneryPoint) -> Bool {
        (0...1).contains(p.x) && (0...1).contains(p.y)
    }

    struct Way: Decodable, Sendable {
        let kind: String
        let width: Double
        let path: [SceneryPoint]
        var barrier: Bool { ["hedge","wall","fence"].contains(kind) }

        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            kind = try c.decode(String.self)
            width = try c.decode(Double.self)
            path = try c.decode([SceneryPoint].self)
            guard c.isAtEnd, kind.utf8.count <= 32, barrier ? width == 0.6 : (0.7...25).contains(width),
                  (2...1024).contains(path.count), path.allSatisfy(AtlasTile.valid) else {
                throw RealTileError.malformed
            }
        }
    }

    /// The survey owns whole buildings by centroid. A roof can extend
    /// beyond the tile edge. Keep its original coordinates and holes.
    final class Solid: Decodable, Sendable {
        typealias Vertex = SIMD3<Int32>
        typealias Polygon = [[Vertex]]
        let outline: [SceneryPoint]
        let roofs, walls: [Polygon]
        let tint: String?
        let height, eave: Double

        static func uv(_ p: Vertex) -> SceneryPoint {
            SceneryPoint(Double(p.x), Double(p.y)) / 100_000
        }

        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            let ring = try c.decode([Vertex].self)
            roofs = try c.decode([Polygon].self)
            walls = try c.decode([Polygon].self)
            tint = try c.decodeIfPresent(String.self)
            // Large courtyard blocks can have hundreds of short walls. The
            // outline is not triangulated as a face. Keep each drawn face
            // bounded separately and charge the outline to the same budget.
            guard c.isAtEnd, (3...512).contains(ring.count), (1...256).contains(roofs.count),
                  (1...512).contains(walls.count), (tint?.utf8.count ?? 0) <= 7 else {
                throw RealTileError.malformed
            }
            var budget = 8192
            for (index, polygon) in ([[ring]] + roofs + walls).enumerated() {
                let count = polygon.reduce(0) { $0 + $1.count }
                budget -= count
                guard !polygon.isEmpty, index == 0 || count <= 256, budget >= 0 else {
                    throw RealTileError.malformed
                }
                for line in polygon {
                    guard line.count >= 3, line.allSatisfy({
                        (-25000...125000).contains($0.x) && (-25000...125000).contains($0.y)
                            && (-1000...100000).contains($0.z)
                    }) else { throw RealTileError.malformed }
                }
            }
            var points = ring.map(Self.uv)
            var area = 0.0
            for i in points.indices {
                let a = points[i], b = points[(i+1) % points.count]
                area += a.x*b.y - b.x*a.y
            }
            if area < 0 { points.reverse() }
            outline = points
            let levels = roofs.flatMap { $0[0].map(\.z) }
            height = Double(levels.max() ?? 0) / 100
            eave = Double(levels.min() ?? 0) / 100
        }
    }

    static func decode(_ data: Data, for id: RealTileID) throws -> AtlasTile {
        guard data.count <= 8 << 20 else { throw RealTileError.malformed }
        let a = try JSONDecoder().decode(Self.self, from: AtlasGeometry.expand(data))
        guard a.version == 1, a.tile.id == id, a.tile.style == .normal, a.credits.count <= 4,
              a.credits.allSatisfy({ (1...2048).contains($0.utf8.count) &&
                  $0.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil }),
              a.look.isEmpty || (a.look.count == 4 && a.look.allSatisfy({ $0.utf8.count <= 16 })),
              (a.ground?.count ?? 0) <= 1 << 20,
              a.solids.count <= 5000, a.ways.count <= 5000, a.ways.reduce(0, { $0 + $1.path.count }) <= 64_000,
              a.lamps.count <= 4000, a.lamps.allSatisfy(valid), a.trees.count <= 20_000,
              a.trees.allSatisfy({ valid(SceneryPoint($0.x,$0.y)) && (0...85).contains($0.z)
                  && (0...32).contains($0.w) }) else { throw RealTileError.malformed }
        try a.pro?.validate(tile:a.tile,ways:a.ways,solids:a.solids)
        return a
    }

    func features(track: RealTrack, near fix: GeoPoint) -> [RealMapFeature] {
        let id = tile.id
        var center = RealTileID.position(fix,zoom:14) - SceneryPoint(Double(id.x),Double(id.y))
        center.x = center.x.remainder(dividingBy:16384)
        let scale = RealTileID.width(at:fix.latitude,zoom:14)
        func project(_ p: SceneryPoint) -> SceneryPoint { id.project(p,track:track) }
        func material(_ p: SceneryPoint) -> String? {
            look.isEmpty ? nil : look[(p.x >= 0.5 ? 1 : 0) + (p.y >= 0.5 ? 2 : 0)]
        }
        var skip = Set<MapTile.Object.Kind>()
        if ways.contains(where:{ !$0.barrier }) { skip.formUnion([.road,.path,.cycleway]) }
        if !solids.isEmpty { skip.insert(.building) }
        if !trees.isEmpty { skip.insert(.tree) }
        var result = tile.features(track:track, excluding:skip)
        for i in result.indices where result[i].layer == "building" {
            let item = result[i]
            let p = track.map.unproject((item.lo+item.hi)*0.5,elevation:0)
            let uv = RealTileID.position(p,zoom:14) - SceneryPoint(Double(id.x),Double(id.y))
            result[i].tags["atlasMaterial"] = material(uv) ?? "mixed"
        }
        if let pro, solids.isEmpty {
            // Map original indices past the base features suppressed above.
            var indices = [Int:Int]()
            for (i,object) in tile.objects.enumerated() where !skip.contains(object.kind) {
                indices[i] = indices.count
            }
            for roof in pro.roofs {
                if let i = indices[roof.index] { result[i].surveyRoof = roof }
            }
            for facade in pro.facades {
                guard let i = indices[facade.index] else { continue }
                if let material = facade.material { result[i].tags["atlasMaterial"] = material }
                if let paint = facade.paint { result[i].tags["atlasPaint"] = paint }
            }
        }
        let styles = Dictionary(uniqueKeysWithValues: (pro?.solidFacades ?? []).map { ($0.index, $0) })
        for (index, solid) in solids.enumerated() {
            let p = solid.outline.reduce(.zero,+) / Double(solid.outline.count)
            var tags = ["render_height":String(solid.height)]
            tags["colour"] = solid.tint
            tags["atlasMaterial"] = styles[index]?.material ?? material(p) ?? "mixed"
            tags["atlasPaint"] = styles[index]?.paint
            var feature = RealMapFeature(layer:"building",kind:3,tags:tags,paths:[solid.outline.map(project)])
            feature.atlas = (id,solid)
            result.append(feature)
        }
        let streets = Dictionary(uniqueKeysWithValues:(pro?.streets ?? []).map { ($0.index, $0) })
        for (i,way) in ways.enumerated() {
            let layer = way.barrier ? "vegetation" : "transportation"
            var tags = ["class":way.kind,"atlasWidth":String(way.width)]
            let street = streets[i]
            tags["surface"] = street?.surface
            if street?.bridge == true { tags["brunnel"] = "bridge" }
            let path = way.path.map(project)
            result.append(RealMapFeature(layer:layer,kind:2,tags:tags,paths:[path]))
            if let name = street?.name {
                tags["name"] = name
                result.append(RealMapFeature(layer:"transportation_name",kind:2,tags:tags,paths:[path]))
            }
        }
        if let pro {
            for area in pro.areas {
                result.append(RealMapFeature(layer:"landuse",kind:3,tags:["class":area.kind],
                                             paths:[area.path.map(project)]))
            }
            for point in pro.points {
                var tags = ["class":point.kind, "atlasPoint":"1"]
                tags["name"] = point.name
                let layer = point.kind == "place" ? "place" : "poi"
                result.append(RealMapFeature(layer:layer,kind:1,tags:tags,paths:[[project(point.xy)]]))
            }
        }
        for p in lamps {
            result.append(RealMapFeature(layer:"poi",kind:1,tags:["class":"street_lamp"],paths:[[project(p)]]))
        }
        // The scenery window is centred up to 90 m ahead of the rider.
        let radius = 360 / scale
        for tree in trees {
            let p = SceneryPoint(tree.x,tree.y)
            guard length_squared(p-center) < radius*radius else { continue }
            var tags = ["class":"tree"]
            if tree.z > 0 { tags["height"] = String(tree.z) }
            if tree.w > 0 { tags["diameter_crown"] = String(tree.w) }
            result.append(RealMapFeature(layer:"poi",kind:1,tags:tags,paths:[[project(p)]]))
        }
        return result
    }
}

extension AtlasTile.Solid {
    /// Project only visible buildings. Flatten each planar CityGML face in
    /// its own plane so the game's even/odd fill preserves courtyard holes.
    func draw(_ faces: [Polygon], wall: Bool, id: RealTileID, land: RealSceneryTerrain,
              base: Double, tint: UInt32, into mesh: inout WorldMesh) {
        typealias Point = SIMD3<Double>
        let limit = mesh.vertices.count + 12_000
        for face in faces {
            let rings = face.map { line in
                line.map { v -> Point in
                    let p = id.project(Self.uv(v),track:land.track)
                    let y = wall && v.z <= 5 ? min(base,land.ground(p))-0.52 : base+Double(v.z)/100
                    return Point(p.x,y,-p.y)
                }
            }
            let outer = rings[0], a = outer[0]
            var n = Point.zero
            for i in 2..<outer.count {
                n += cross(outer[i-1]-a,outer[i]-a)
            }
            guard length_squared(n) > 1e-10 else { continue }
            let normal = normalize(n)
            let hint = wall ? V3(normal) : up
            if rings.count == 1 && outer.count == 3 {
                mesh.face(V3(a),V3(outer[1]),V3(outer[2]),tint,hint)
                continue
            }
            let axis = abs(normal.y) > 0.9 ? Point(1,0,0) : Point(0,1,0)
            let right = normalize(cross(axis,normal)), vertical = cross(normal,right)
            let flat = rings.map { ring in ring.map { SceneryPoint(dot($0-a,right),dot($0-a,vertical)) } }
            func vertex(_ p: SceneryPoint) -> V3 { V3(a + right*p.x + vertical*p.y) }
            RealSceneryMesh.roofCells(flat) { p,q,r,s in
                guard mesh.vertices.count < limit else { return }
                mesh.quad(vertex(p),vertex(q),vertex(r),vertex(s),tint,hint)
            }
            if mesh.vertices.count >= limit { return }
        }
    }
}
