import Foundation
import ImageIO
import simd

/// A web-Mercator tile key. The network only sees these indices. No GPX
/// data, account fields, track name or local filename go into a request.
struct RealTileID: Hashable, Sendable {
    let z, x, y: Int

    static func position(_ p: GeoPoint, zoom: Int) -> SIMD2<Double> {
        let lat = max(-85.051128,min(85.051128,p.latitude)) * .pi / 180
        return SIMD2((p.longitude+180)/360,(1-asinh(tan(lat)) / .pi)/2)*Double(1<<zoom)
    }

    static func width(at latitude: Double, zoom: Int) -> Double {
        40_075_016.686*cos(max(-85,min(85,latitude)) * .pi/180)/Double(1<<zoom)
    }

    /// The central tile, plus only its neighbours needed to cover the
    /// active view. Even near the poles a refresh requests at most four.
    static func nearby(_ p: GeoPoint, zoom: Int, meters: Double) -> [RealTileID] {
        let c = position(p,zoom:zoom)
        let margin = min(0.499,meters/width(at:p.latitude,zoom:zoom))
        let maxIndex = (1<<zoom)-1
        var result = [RealTileID]()
        for x in Int(floor(c.x-margin))...Int(floor(c.x+margin)) {
            for y in Int(floor(c.y-margin))...Int(floor(c.y+margin)) where (0...maxIndex).contains(y) {
                result.append(Self(z:zoom,x:x & maxIndex,y:y))
            }
        }
        let center = Self(z:zoom,x:Int(floor(c.x)) & maxIndex,y:Int(floor(c.y)))
        return result.sorted { $0 == center && $1 != center }
    }

    func project(_ point: SIMD2<Double>,track: RealTrack) -> SIMD2<Double> {
        let world = (SIMD2(Double(x),Double(y))+point)/Double(1<<z)
        let lat = atan(sinh(.pi*(1-2*world.y)))*180 / .pi
        return track.project(latitude:lat,longitude:world.x*360-180)
    }
}

/// Mapzen Terrarium. Decode the PNG into unscaled RGB8 without interpolation.
struct RealHeightTile: Sendable {
    let heights: [Float]

    init(data: Data) throws {
        guard data.starts(with:[137,80,78,71,13,10,26,10]),
              let source = CGImageSourceCreateWithData(data as CFData,nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              props[kCGImagePropertyPixelWidth] as? Int == 256,
              props[kCGImagePropertyPixelHeight] as? Int == 256,
              let img = CGImageSourceCreateImageAtIndex(source,0,nil),
              let context = CGContext(data:nil,width:256,height:256,bitsPerComponent:8,bytesPerRow:1024,
                                      space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue),
              let bytes = context.data?.assumingMemoryBound(to:UInt8.self) else { throw RealTileError.malformed }
        context.interpolationQuality = .none
        context.draw(img,in:CGRect(x:0,y:0,width:256,height:256))
        var values = [Float]()
        values.reserveCapacity(65536)
        for i in stride(from:0,to:262144,by:4) {
            let integer = Int(bytes[i])*256+Int(bytes[i+1])-32768
            values.append(Float(integer)+Float(bytes[i+2])/256)
        }
        heights = values
    }
}

enum RealTileError: Error { case malformed, unavailable }

struct RealMapFeature: Sendable {
    let layer: String
    let kind: Int
    var tags: [String:String]
    let paths: [[SIMD2<Double>]]
    let lo, hi: SIMD2<Double>
    var atlas: (RealTileID, AtlasTile.Solid)?
    var surveyRoof: SurveyDetails.Roof?
    var category: String { tags["class"] ?? "" }
    var isMappedTree: Bool {
        layer == "poi" && kind == 1 && (category == "tree" || tags["subclass"] == "tree")
    }

    init(layer: String, kind: Int, tags: [String:String], paths: [[SIMD2<Double>]]) {
        self.layer = layer
        self.kind = kind
        self.tags = tags
        self.paths = paths
        var low = SIMD2<Double>(repeating:.infinity), high = -low
        for line in paths {
            for p in line {
                low = simd_min(low,p)
                high = simd_max(high,p)
            }
        }
        lo = low
        hi = high
    }
}

/// Bounded protobuf reader for Mapbox Vector Tile v2. Values and geometry
/// are packed independently and may precede their dictionaries in a layer.
private struct TileReader {
    typealias Bytes = ArraySlice<UInt8>
    let bytes: Bytes
    var i: Int
    var more: Bool { i < bytes.endIndex }

    init(_ bytes: Bytes) { self.bytes = bytes; i = bytes.startIndex }

    mutating func number() throws -> UInt64 {
        var result: UInt64 = 0
        for shift in stride(from:0,through:63,by:7) {
            guard more else { throw RealTileError.malformed }
            let byte = bytes[i]
            i += 1
            if shift == 63 && byte > 1 { throw RealTileError.malformed }
            result |= UInt64(byte & 127) << shift
            if byte < 128 { return result }
        }
        throw RealTileError.malformed
    }

    mutating func integer() throws -> Int {
        let n = try number()
        guard n <= UInt32.max else { throw RealTileError.malformed }
        return Int(n)
    }

    struct Field {
        let key: Int
        var n: UInt64 = 0
        var data: Bytes = []
        var string: String { String(decoding:data.prefix(512),as:UTF8.self) }
    }

    mutating func field() throws -> Field {
        let tag = try integer()
        guard tag > 7 else { throw RealTileError.malformed }
        var result = Field(key:tag>>3)
        switch tag & 7 {
        case 0: result.n = try number()
        case 1,5:
            let size = tag & 7 == 1 ? 8 : 4
            guard i+size <= bytes.endIndex else { throw RealTileError.malformed }
            for j in 0..<size { result.n |= UInt64(bytes[i+j]) << (8*j) }
            i += size
        case 2:
            let size = try integer()
            guard size <= bytes.endIndex-i else { throw RealTileError.malformed }
            result.data = bytes[i..<(i+size)]
            i += size
        default: throw RealTileError.malformed
        }
        return result
    }

    static func value(_ bytes: Bytes) throws -> String {
        var reader = TileReader(bytes)
        guard reader.more else { return "" }
        let field = try reader.field()
        switch field.key {
        case 1: return field.string
        case 2: return String(Float(bitPattern:UInt32(truncatingIfNeeded:field.n)))
        case 3: return String(Double(bitPattern:field.n))
        case 4: return String(Int64(bitPattern:field.n))
        case 6: return String(Int64(field.n>>1) ^ -Int64(field.n&1))
        case 7: return field.n == 0 ? "false" : "true"
        default: return String(field.n)
        }
    }

    mutating func geometry(extent: Int, tile: RealTileID, track: RealTrack,
                           budget: inout Int) throws -> [[SIMD2<Double>]] {
        var x = 0, y = 0
        var paths = [[SIMD2<Double>]](), current = [SIMD2<Double>]()
        while more {
            let command = try integer(), count = command>>3
            guard count > 0 else { throw RealTileError.malformed }
            if command & 7 == 7 {
                if !current.isEmpty { paths.append(current); current = [] }
                continue
            }
            guard (command & 7 == 1 || command & 7 == 2), count <= budget else { throw RealTileError.malformed }
            budget -= count
            for _ in 0..<count {
                let dx = try integer(), dy = try integer()
                x += (dx>>1) ^ -(dx&1)
                y += (dy>>1) ^ -(dy&1)
                guard abs(x) < extent*8, abs(y) < extent*8 else { throw RealTileError.malformed }
                if command & 7 == 1 && !current.isEmpty { paths.append(current); current = [] }
                let normalized = SIMD2(Double(x),Double(y))/Double(extent)
                current.append(tile.project(normalized,track:track))
            }
        }
        if !current.isEmpty { paths.append(current) }
        return paths
    }
}

enum RealVectorTile {
    private static let layers: Set<String> = [
        "building","transportation","transportation_name","water","waterway","landcover","landuse","park","place","poi",
        "vegetation","barrier"
    ]
    private static let keys: Set<String> = [
        "render_height","render_min_height","colour","hide_3d","class","subclass","name","brunnel","surface","indoor",
        "leaf_type","leaf_cycle","height","diameter_crown"
    ]
    private static let streetObjects: Set<String> = [
        "tree","bench","bicycle_parking","bus_stop","waste_basket","post_box","subway_entrance","bollard"
    ]

    static func decode(_ data: Data, tile: RealTileID, track: RealTrack) throws -> [RealMapFeature] {
        guard !data.isEmpty, data.count <= 6_000_000 else { throw RealTileError.malformed }
        var source = TileReader(Array(data)[...]), result = [RealMapFeature]()
        var budget = 320_000
        while source.more {
            try Task.checkCancellation()
            let section = try source.field()
            guard section.key == 3 else { continue }
            var layer = TileReader(section.data), name = "", extent = 4096
            var fields = [String](), values = [String](), items = [TileReader.Bytes]()
            while layer.more {
                let item = try layer.field()
                switch item.key {
                case 1: name = item.string
                case 2: items.append(item.data)
                case 3: fields.append(item.string)
                case 4: values.append(try TileReader.value(item.data))
                case 5: extent = Int(clamping:item.n)
                default: break
                }
                guard items.count <= 60_000, fields.count <= 2048, values.count <= 80_000 else {
                    throw RealTileError.malformed
                }
                if !name.isEmpty && !layers.contains(name) { break }
            }
            guard layers.contains(name), (1...65536).contains(extent) else { continue }
            for (i,item) in items.enumerated() {
                if i.isMultiple(of:128) { try Task.checkCancellation() }
                var feature = TileReader(item), kind = 0
                var tags = [String:String](), commands = TileReader.Bytes()
                while feature.more {
                    let field = try feature.field()
                    switch field.key {
                    case 2:
                        var pairs = TileReader(field.data)
                        while pairs.more {
                            let k = try pairs.integer(), v = try pairs.integer()
                            guard fields.indices.contains(k), values.indices.contains(v) else { throw RealTileError.malformed }
                            if keys.contains(fields[k]) { tags[fields[k]] = values[v] }
                        }
                    case 3: kind = Int(clamping:field.n)
                    case 4: commands = field.data
                    default: break
                    }
                }
                guard (1...3).contains(kind),tags["brunnel"] != "tunnel" else { continue }
                var output = name
                let category = tags["subclass"] ?? tags["class"] ?? ""
                if name == "poi" || name == "vegetation" || name == "barrier" ||
                    ((name == "landcover" || name == "landuse") && kind != 3) {
                    guard tags["indoor"] != "1", tags["indoor"] != "true" else { continue }
                    if kind == 2 && (category == "tree_row" || category == "hedge") {
                        output = "vegetation"
                        tags["class"] = category
                    } else if kind == 1 && (category == "tree" || tags["class"] == "tree" ||
                                             (name == "poi" && streetObjects.contains(category))) {
                        output = "poi"
                    } else { continue }
                    tags.removeValue(forKey:"name")
                }
                if name == "transportation_name" && (kind != 2 || tags["name"] == nil) { continue }
                if name == "building" && ["1","true"].contains(tags["hide_3d"]) { continue }
                var geometry = TileReader(commands)
                let paths = try geometry.geometry(extent:extent,tile:tile,track:track,budget:&budget)
                guard !paths.isEmpty else { continue }
                // OpenFreeMap packs many unrelated buildings of equal height
                // into a single feature. Keep each exterior with its holes.
                if kind == 3 {
                    var rings = [[SIMD2<Double>]]()
                    for ring in paths where ring.count >= 3 {
                        var area = 0.0
                        for k in ring.indices {
                            let a = ring[k], b = ring[(k+1)%ring.count]
                            area += a.x*b.y-b.x*a.y
                        }
                        if area < 0 && !rings.isEmpty {
                            result.append(RealMapFeature(layer:name,kind:kind,tags:tags,paths:rings))
                            rings.removeAll(keepingCapacity:true)
                        }
                        rings.append(ring)
                    }
                    if !rings.isEmpty {
                        result.append(RealMapFeature(layer:name,kind:kind,tags:tags,paths:rings))
                    }
                } else {
                    for line in paths {
                        result.append(RealMapFeature(layer:output,kind:kind,tags:tags,paths:[line]))
                    }
                }
                guard result.count < 90_000 else { throw RealTileError.malformed }
            }
        }
        return result
    }
}
