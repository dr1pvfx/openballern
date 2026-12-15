import Foundation
import simd

/// Only these two quality levels belong to the shareable game tile format.
/// Keep the v1 wire value of High for existing imports, bundles and servers.
enum MapStyle: String, Codable, CaseIterable, Sendable {
    case normal = "game", high = "realistic"
}

/// Realistic is deliberately outside MapStyle. It has no Codable or network
/// representation and cannot be passed to the game's tile upload API.
enum RideMapLook: Hashable, Sendable {
    case game(MapStyle)
    case realistic

    var quality: MapStyle? {
        guard case .game(let quality) = self else { return nil }
        return quality
    }
}

/// An enhancement covers one full Web Mercator XYZ tile. Decode into a closed
/// set of primitives so neither an import nor a download can load other assets.
struct MapTile: Codable, Sendable {
    let version: Int
    let style: MapStyle
    let x, y: Int
    let credit: String
    let heights: [Double]
    let objects: [Object]
    let photo: Data?
    var id: RealTileID { RealTileID(z:14,x:x,y:y) }

    static func decode(_ data: Data) throws -> MapTile {
        guard data.count <= 2 * 1024 * 1024 else { throw RealTileError.malformed }
        return try JSONDecoder().decode(Self.self,from:data)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.mapFields(CodingKeys.self)
        version = try c.decode(Int.self,forKey:.version)
        style = try c.decode(MapStyle.self,forKey:.style)
        x = try c.decode(Int.self,forKey:.x)
        y = try c.decode(Int.self,forKey:.y)
        credit = try c.decode(String.self,forKey:.credit)
        guard version == 1, (0..<16384).contains(x), (0..<16384).contains(y),
              (1...240).contains(credit.utf8.count),
              credit == credit.trimmingCharacters(in:.whitespacesAndNewlines),
              credit.rangeOfCharacter(from:.controlCharacters.union(.newlines)) == nil
        else { throw RealTileError.malformed }

        heights = try c.decode([Double].self,forKey:.heights)
        guard heights.count == 65 * 65, heights.allSatisfy({ (-600...9200).contains($0) })
        else { throw RealTileError.malformed }

        photo = try c.decodeIfPresent(Data.self,forKey:.photo)
        guard style == .high ? photo?.count == 256 * 256 * 3 : photo == nil
        else { throw RealTileError.malformed }

        var shapes = try c.nestedUnkeyedContainer(forKey:.objects)
        var decoded = [Object]()
        var remaining = 32_000
        while !shapes.isAtEnd {
            guard decoded.count < 4000 else { throw RealTileError.malformed }
            let item = try shapes.decode(Object.self)
            remaining -= item.points.count
            guard remaining >= 0 else { throw RealTileError.malformed }
            decoded.append(item)
        }
        objects = decoded
    }

    struct Object: Codable, Sendable {
        enum Kind: String, Codable, Sendable {
            case building, water, forest, grass, farm, park
            case road, cycleway, path, river, tree

            var geometry: Int {
                switch self {
                case .tree: return 1
                case .road, .cycleway, .path, .river: return 2
                default: return 3
                }
            }
        }

        let kind: Kind
        let points: [SceneryPoint]
        let height: Double?
        let color: String?

        init(from decoder: Decoder) throws {
            let c = try decoder.mapFields(CodingKeys.self)
            kind = try c.decode(Kind.self,forKey:.kind)
            height = try c.decodeIfPresent(Double.self,forKey:.height)
            color = try c.decodeIfPresent(String.self,forKey:.color)
            if kind == .building {
                guard let height, (1...1000).contains(height) else { throw RealTileError.malformed }
                if let color {
                    guard color.utf8.count == 7, color.first == "#",
                          color.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit })
                    else { throw RealTileError.malformed }
                }
            } else if height != nil || color != nil { throw RealTileError.malformed }

            var path = try c.nestedUnkeyedContainer(forKey:.points)
            var line = [SceneryPoint]()
            while !path.isAtEnd {
                guard line.count < 256 else { throw RealTileError.malformed }
                var coords = try path.nestedUnkeyedContainer()
                let p = SceneryPoint(try coords.decode(Double.self), try coords.decode(Double.self))
                guard coords.isAtEnd, (0...1).contains(p.x), (0...1).contains(p.y), line.last != p
                else { throw RealTileError.malformed }
                line.append(p)
            }
            guard line.count >= kind.geometry, kind != .tree || line.count == 1 else { throw RealTileError.malformed }
            if kind.geometry == 3 {
                var area = 0.0
                for i in line.indices {
                    let a = line[i], b = line[(i+1) % line.count]
                    area += a.x*b.y - b.x*a.y
                }
                guard line.first != line.last, abs(area) > 1e-14 else { throw RealTileError.malformed }
                // Tile y points south. Clockwise outlines give walls the same
                // outward normals as the existing vector tile decoder.
                if area < 0 { line.reverse() }
            }
            points = line
        }
    }

    func features(track: RealTrack, excluding: Set<Object.Kind> = []) -> [RealMapFeature] {
        let tile = id
        return objects.compactMap { object in
            guard !excluding.contains(object.kind) else { return nil }
            var tags = ["class":object.kind.rawValue]
            let layer: String
            switch object.kind {
            case .building:
                layer = "building"
                tags["render_height"] = object.height.map { String($0) }
                tags["colour"] = object.color
            case .water: layer = "water"
            case .forest, .grass, .farm: layer = "landcover"
            case .park: layer = "park"
            case .road:
                layer = "transportation"
                tags["class"] = "minor"
            case .cycleway, .path: layer = "transportation"
            case .river: layer = "waterway"
            case .tree: layer = "poi"
            }
            return RealMapFeature(layer:layer,kind:object.kind.geometry,tags:tags,
                                  paths:[object.points.map { tile.project($0,track:track) }])
        }
    }

    /// Sample by geography so reversed GPX tracks, overlapping routes and
    /// free roam use the same height and image at any given location.
    static func sample(_ p: GeoPoint, in tiles: [RealTileID:MapTile]) -> (height: Double, color: UInt32?)? {
        guard !tiles.isEmpty, abs(p.latitude) <= 85.051128, abs(p.longitude) <= 180 else { return nil }
        let world = RealTileID.position(p,zoom:14)
        let origin = SceneryPoint(floor(world.x),floor(world.y))
        let key = RealTileID(z:14,x:Int(origin.x) & 16383,y:Int(origin.y))
        guard let tile = tiles[key], tile.id == key else { return nil }
        let uv = world-origin
        return (tile.elevation(at:uv),tile.photoColor(at:uv))
    }

    /// The elevation grid includes both edges, unlike the orthophoto whose
    /// pixels cover cells. The north-west corner has UV (0,0) in both.
    func elevation(at uv: SceneryPoint) -> Double {
        let p = uv * 64
        let i = min(63,Int(p.x)), j = min(63,Int(p.y))
        let dx = p.x-Double(i), dy = p.y-Double(j)
        let k = j*65+i
        let a = heights[k] + dx*(heights[k+1]-heights[k])
        let b = heights[k+65] + dx*(heights[k+66]-heights[k+65])
        return a + dy*(b-a)
    }

    func photoColor(at uv: SceneryPoint) -> UInt32? {
        guard let photo else { return nil }
        let p = simd_clamp(uv*256-0.5,.zero,SceneryPoint(repeating:255))
        let i = min(254,Int(p.x)), j = min(254,Int(p.y))
        let dx = p.x-Double(i), dy = p.y-Double(j)
        let k = (j*256+i)*3
        return photo.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            func channel(_ offset: Int) -> UInt32 {
                let n = k + offset
                let a = Double(bytes[n])*(1-dx) + Double(bytes[n+3])*dx
                let b = Double(bytes[n+768])*(1-dx) + Double(bytes[n+771])*dx
                return UInt32((a + dy*(b-a)).rounded())
            }
            return (channel(0) << 16) | (channel(1) << 8) | channel(2)
        }
    }
}

private struct MapField: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init?(intValue: Int) { return nil }
    init(stringValue: String) { self.stringValue = stringValue }
}

private extension Decoder {
    /// Reject unexpected fields, including accidentally embedded GPX metadata.
    func mapFields<Key: CodingKey>(_ key: Key.Type) throws -> KeyedDecodingContainer<Key> {
        let fields = try container(keyedBy:MapField.self)
        guard fields.allKeys.allSatisfy({ Key(stringValue:$0.stringValue) != nil }) else {
            throw RealTileError.malformed
        }
        return try container(keyedBy:key)
    }
}
