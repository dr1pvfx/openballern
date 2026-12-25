import Foundation
import simd

/// Original flat-shaded scenery in metres, with approximate sight lines along each lap.
/// Station fractions use the supplied Grand Prix layouts (including the historical
/// variants). Smaller circuits use period architecture or landscape characteristic of
/// the venue. These sketches don't identify individual buildings on the street maps.
///
/// Architectural references include Miró Rivera's COTA observation tower, Dewan's
/// Yas Viceroy hotel, the Silverstone Wing (New Steel Construction), Torrella's
/// Barcelona Rooftop, the Berlin museum's AVUS and Formula 1's Suzuka guide.
/// The placements also use OpenStreetMap landmarks (© OpenStreetMap contributors,
/// https://www.openstreetmap.org/copyright) and bacinger/f1-circuits centre lines.
enum GrandPrixLandmarks {
    private enum Model {
        case wheel(Float), sphere, latticeTower, observation, hotel, fort, pagoda, wing, arch
        case bridge(UInt32), pavilion, yacht, stadium, dome, crane, dunes, horseRail
        case hangar, villa(UInt32), colonnade, skyline(Float), timing(UInt32)
        case stand(UInt32), terrace(UInt32), tents(UInt32), drum(UInt32)
    }

    /// Positive lateral offsets are on the right, zero denotes an overhead structure.
    /// Radius encloses the footprint of the whole model, including its foundations.
    private struct Mark {
        let fraction: Double
        let offset, radius: Float
        let model: Model

        init(_ fraction: Double, _ offset: Float, _ radius: Float, _ model: Model) {
            self.fraction = fraction
            self.offset = offset
            self.radius = radius
            self.model = model
        }
    }

    private static let pearl: UInt32 = 0xf3efe1, zinc: UInt32 = 0xb9c9cd, slate: UInt32 = 0x455366
    private static let glass: UInt32 = 0x315670, sea: UInt32 = 0x60b1bb, tile: UInt32 = 0xb95236
    private static let red: UInt32 = 0xe23333, gold: UInt32 = 0xf4ba34, blue: UInt32 = 0x3172b7

    private static func marks(venue: String, year: Int) -> [Mark] {
        switch venue {
        case "adelaide": return [Mark(0.13, -40, 26, .horseRail), Mark(0.69, -71, 34, .skyline(44))]
        case "aida": return [Mark(0.16, 37, 17, .timing(red)), Mark(0.81, -52, 33, .stand(blue))]
        case "ain-diab": return [Mark(0.21, 64, 30, .dome), Mark(0.71, -42, 19, .villa(pearl))]
        case "aintree": return [Mark(0.15, 41, 26, .horseRail), Mark(0.85, 51, 33, .stand(0x397252))]
        case "anderstorp": return [Mark(0.36, -52, 32, .hangar), Mark(0.67, -29, 17, .timing(gold))]
        case "austin": return [Mark(0.824, -67, 25, .observation), Mark(0.772, 49, 33, .stand(red))]
        case "avus": return [Mark(0.956, -38, 17, .drum(tile)), Mark(0.12, -48, 33, .stand(zinc))]
        case "bahrain": return [Mark(0.127, 88, 23, .pagoda), Mark(0.114, -56, 32, .tents(pearl))]
        case "baku": return [Mark(0.424, -30, 19, .fort), Mark(0.54, -32, 19, .fort), Mark(0.816, 54, 25, .yacht)]
        case "brands-hatch": return [Mark(0.183, 33, 17, .timing(0x416743)), Mark(0.925, -59, 33, .stand(red))]
        case "bremgarten": return [Mark(0.27, -34, 19, .villa(0x664236)), Mark(0.94, 37, 17, .timing(pearl))]
        case "buddh": return [Mark(0.112, -46, 32, .tents(0xe9893f)), Mark(0.65, -51, 33, .stand(gold))]
        case "buenos-aires": return [Mark(0.72, -54, 33, .stand(sea)), Mark(0.87, -32, 17, .drum(pearl))]
        case "bugatti": return [Mark(0.098, 0, 19, .bridge(gold)), Mark(0.919, -37, 17, .timing(blue))]
        case "caesars-palace": return [Mark(0.372, 58, 31, .colonnade), Mark(0.64, -62, 34, .skyline(51))]
        case "catalunya":
            return [year >= 2024 ? Mark(0.718, 0, 19, .bridge(red)) : Mark(0.125, -51, 33, .stand(red)),
                    Mark(0.84, 37, 17, .drum(0xef992f))]
        case "clermont-ferrand": return [Mark(0.208, -31, 19, .villa(slate)), Mark(0.733, 39, 19, .villa(tile))]
        case "dallas": return [Mark(0.28, 57, 31, .colonnade), Mark(0.731, -42, 32, .tents(gold))]
        case "detroit": return [Mark(0.18, 87, 34, .skyline(114)), Mark(0.64, -63, 25, .yacht)]
        case "dijon": return [Mark(0.38, 39, 19, .villa(0x91593e)), Mark(0.91, -36, 17, .timing(tile))]
        case "donington": return [Mark(0.48, 36, 19, .fort), Mark(0.815, -46, 32, .hangar)]
        case "east-london": return [Mark(0.12, 42, 27, .dunes), Mark(0.87, -31, 17, .timing(sea))]
        case "estoril": return [Mark(0.218, 48, 19, .villa(tile)), Mark(0.907, -53, 33, .stand(blue))]
        case "fuji": return [Mark(0.131, 0, 19, .bridge(red)), Mark(0.81, 50, 33, .stand(zinc))]
        case "hockenheimring": return [Mark(0.815, -46, 33, .stand(blue)), Mark(0.897, 52, 33, .stand(gold))]
        case "hungaroring": return [Mark(0.181, 39, 17, .timing(red)), Mark(0.863, -46, 33, .stand(0x5ca457))]
        case "imola": return [Mark(0.246, 36, 19, .villa(tile)), Mark(0.595, -40, 19, .villa(0x973b27))]
        case "indianapolis":
            return [year < 2000 ? Mark(0.022, -68, 17, .timing(slate)) : Mark(0.005, 67, 23, .pagoda),
                    Mark(0.893, year < 2000 ? 49 : -49, 33, .stand(zinc))]
        case "interlagos": return [Mark(0.129, 66, 34, .skyline(57)), Mark(0.893, 53, 33, .stand(gold))]
        case "istanbul": return [Mark(0.49, -55, 33, .stand(red)), Mark(0.936, -56, 32, .tents(0x99a9c1))]
        case "jacarepagua": return [Mark(0.302, 87, 34, .skyline(38)), Mark(0.923, -41, 17, .timing(gold))]
        case "jarama": return [Mark(0.154, 38, 17, .drum(tile)), Mark(0.73, 35, 19, .villa(gold))]
        case "jeddah": return [Mark(0.41, 94, 30, .dome), Mark(0.524, -48, 25, .yacht)]
        case "jerez": return [Mark(0.155, 43, 17, .drum(blue)), Mark(0.93, 59, 33, .stand(0x369ed0))]
        case "kyalami": return [Mark(0.205, -38, 17, .timing(gold)), Mark(0.85, 46, 33, .stand(tile))]
        case "las-vegas": return [Mark(0.318, -120, 72, .sphere), Mark(0.74, -81, 48, .latticeTower)]
        case "long-beach": return [Mark(0.226, -38, 25, .yacht), Mark(0.575, 64, 34, .skyline(59))]
        case "lusail": return [Mark(0.158, -52, 32, .tents(0xd0b398)), Mark(0.855, -53, 33, .stand(0x973455))]
        case "madring": return [Mark(0.193, -51, 29, .terrace(0xd58543)), Mark(0.621, 53, 33, .stand(red))]
        case "magny-cours": return [Mark(0.208, -46, 33, .stand(blue)), Mark(0.798, 35, 17, .drum(red))]
        case "marina-bay": return [Mark(year >= 2023 ? 0.914 : 0.916, -95, 82, .wheel(75)), Mark(0.625, 81, 34, .skyline(96))]
        case "melbourne": return [Mark(0.22, -45, 25, .yacht), Mark(0.412, 95, 34, .skyline(77))]
        case "mexico-city":
            return year >= 2015
                ? [Mark(0.854, -52, 33, .stand(0x359983)), Mark(0.901, -48, 33, .stand(red)), Mark(0.91, 53, 33, .stand(blue))]
                : [Mark(0.902, -52, 33, .stand(zinc)), Mark(0.103, 37, 17, .timing(0x32764d))]
        case "miami": return [Mark(0.168, 161, 121, .stadium), Mark(0.35, -46, 25, .yacht)]
        case "monaco": return [Mark(0.273, -43, 31, .colonnade), Mark(0.682, -38, 25, .yacht),
                               Mark(0.707, -42, 25, .yacht), Mark(0.799, -41, 25, .yacht)]
        case "monsanto": return [Mark(0.223, 36, 19, .villa(tile)), Mark(0.669, -52, 31, .colonnade)]
        case "montjuic": return [Mark(0.163, 51, 31, .colonnade), Mark(0.594, -36, 19, .fort)]
        case "montreal":
            return [year >= 1993 ? Mark(0.891, 104, 29, .terrace(pearl)) : Mark(0.713, 39, 17, .timing(red)),
                    Mark(0.46, -46, 25, .yacht)]
        case "mont-tremblant": return [Mark(0.077, 48, 19, .villa(red)), Mark(0.681, 39, 19, .villa(0x594336))]
        case "monza":
            // On the combined oval the old north banking is part of the course itself.
            return [year == 1961 ? Mark(0.38, 45, 17, .timing(pearl)) : Mark(0.58, 0, 19, .bridge(0x9b9b81)), Mark(0.845, -56, 33, .stand(red))]
        case "mosport": return [Mark(0.447, 36, 19, .villa(0x734234)), Mark(0.826, -37, 17, .timing(red))]
        case "mugello": return [Mark(0.248, -37, 19, .villa(tile)), Mark(0.882, 54, 33, .stand(red))]
        case "nivelles": return [Mark(0.112, 33, 17, .timing(blue)), Mark(0.645, -53, 32, .tents(pearl))]
        case "nurburgring": return [Mark(year < 1980 ? 0.88 : 0.39, -85, 19, .fort), Mark(0.814, 36, 19, .villa(slate))]
        case "paul-ricard": return [Mark(0.433, -58, 32, .hangar), Mark(0.941, 55, 33, .stand(blue))]
        case "pedralbes": return [Mark(0.24, -45, 31, .colonnade), Mark(0.559, 43, 19, .villa(tile))]
        case "pescara": return [Mark(0.258, -33, 19, .villa(tile)), Mark(0.904, -38, 27, .dunes)]
        case "phoenix": return [Mark(0.19, -67, 34, .skyline(86)), Mark(0.537, 73, 34, .skyline(62))]
        case "portimao": return [Mark(0.108, -57, 33, .stand(red)), Mark(0.859, -57, 29, .terrace(pearl))]
        case "porto": return [Mark(0.161, -48, 25, .yacht), Mark(0.721, 39, 19, .villa(0x5f7893))]
        case "reims": return [Mark(0.022, 64, 17, .timing(blue)), Mark(0.938, -54, 33, .stand(pearl))]
        case "riverside": return [Mark(0.269, -47, 27, .dunes), Mark(0.887, 37, 17, .timing(red))]
        case "rouen": return [Mark(0.339, -36, 19, .villa(slate)), Mark(0.853, 38, 17, .timing(blue))]
        case "sebring": return [Mark(0.361, -57, 32, .hangar), Mark(0.892, 55, 32, .hangar)]
        case "sepang": return [Mark(0.142, -51, 32, .tents(0x80b79d)), Mark(0.912, 58, 32, .tents(0x429974))]
        case "shanghai": return [Mark(0.967, 0, 19, .bridge(red)), Mark(0.038, 0, 19, .bridge(red)), Mark(0.78, -45, 32, .tents(red))]
        case "silverstone":
            return [year >= 2011 ? Mark(0.002, 75, 43, .wing) : Mark(0.286, 47, 32, .hangar),
                    Mark(0.638, -55, 33, .stand(blue))]
        case "sochi": return [Mark(0.196, 66, 29, .terrace(sea)), Mark(0.486, -145, 121, .stadium)]
        case "spa-francorchamps": return [Mark(year < 1980 ? 0.049 : 0.147, 34, 19, .villa(0x554843)), Mark(0.746, -37, 19, .villa(slate))]
        case "spielberg": return [Mark(0.469, 39, 19, .villa(0x7d4134)), Mark(0.828, 68, 25, .arch)]
        case "suzuka": return [Mark(0.949, -88, 29, .wheel(22)), Mark(0.677, -51, 33, .stand(pearl))]
        case "valencia": return [Mark(0.236, 48, 25, .yacht), Mark(0.468, -46, 27, .crane)]
        case "watkins-glen": return [Mark(0.225, 35, 17, .timing(blue)), Mark(0.79, -47, 33, .stand(0x587493))]
        case "yas-marina": return [Mark(year >= 2021 ? 0.817 : 0.82, 0, 64, .hotel), Mark(0.722, -38, 25, .yacht)]
        case "yeongam": return [Mark(0.917, 0, 19, .pavilion), Mark(0.332, 46, 27, .crane)]
        case "zandvoort": return [Mark(0.179, -48, 27, .dunes), Mark(0.48, 43, 27, .dunes), Mark(0.893, -46, 33, .stand(0xeb8335))]
        case "zeltweg": return [Mark(0.151, -53, 32, .hangar), Mark(0.787, -32, 17, .timing(red))]
        case "zolder": return [Mark(0.359, -35, 17, .timing(gold)), Mark(0.83, 49, 33, .stand(blue))]
        default: return []
        }
    }

    /// Site-local x is across the road, y is vertical and z follows the horizontal
    /// tangent. Reversing the axes on the left keeps façades facing the cyclist.
    private struct Site {
        let p, x, z: V3
        let radius: Float

        init(_ road: RoadPoint, _ offset: Float, _ radius: Float) {
            p = road.point(offset)
            x = offset < 0 ? -road.right : road.right
            z = cross(up, x)
            self.radius = radius
        }

        func at(_ a: Float, _ b: Float, _ c: Float = 0) -> V3 {
            let base = p + x * a
            return base + up * b + z * c
        }

        func box(_ mesh: inout WorldMesh, _ a: Float, _ b: Float, _ c: Float,
                 _ w: Float, _ h: Float, _ d: Float, _ color: UInt32) {
            mesh.box(at(a, b, c), V3(w, h, d), color, right: x)
        }
    }

    /// Keep foundations away from other parts of folded circuits. Searching only
    /// on the intended side avoids swapping the waterfront and the city skyline.
    private static func resolve(_ mark: Mark, _ length: Double, _ sample: (Float) -> RoadPoint,
                                _ clear: (V3, Float) -> Bool) -> Site? {
        let road = sample(Float(length * mark.fraction))
        if mark.offset == 0 {
            let site = Site(road, 0, mark.radius)
            for s: Float in [-1, 1] {
                guard clear(site.at(s * 15, 0), 12) else { return nil }
            }
            return site
        }
        let sign: Float = mark.offset < 0 ? -1 : 1
        for extra: Float in [0, 10, 25, 45, 70] {
            let site = Site(road, mark.offset + sign * extra, mark.radius)
            if clear(site.p, mark.radius + 9) { return site }
        }
        return nil
    }

    private static func tunnelRange(_ length: Double, _ year: Int) -> Range<Double> {
        // The short original tunnel was lengthened when the hotel was built.
        let range = year < 1973 ? 0.495..<0.526 : 0.477..<0.557
        return (length * range.lowerBound)..<(length * range.upperBound)
    }

    static func exclusions(venue: String, year: Int, length: Double,
                           sample: (Float) -> RoadPoint,
                           clear: (V3, Float) -> Bool = { _, _ in true }) -> [(center: V3, radius: Float)] {
        var result: [(V3, Float)] = []
        for mark in marks(venue: venue, year: year) {
            if let site = resolve(mark, length, sample, clear) { result.append((site.p, site.radius)) }
        }
        if venue == "monaco" {
            let range = tunnelRange(length, year)
            for station in stride(from: range.lowerBound, to: range.upperBound, by: 14) {
                result.append((sample(Float(station)).p, 16))
            }
            result.append((sample(Float(range.upperBound)).p, 16))
        }
        return result
    }

    static func populate(_ mesh: inout WorldMesh, venue: String, year: Int, length: Double,
                         from: Double, to: Double, sample: (Float) -> RoadPoint, clear: (V3, Float) -> Bool) {
        guard from < to, length > 0 else { return }
        if venue == "monaco" {
            tunnel(&mesh, tunnelRange(length, year), from, to, sample, clear)
        }
        for mark in marks(venue: venue, year: year) {
            let station = mark.fraction * length
            guard from <= station, station < to, let site = resolve(mark, length, sample, clear) else { continue }
            switch mark.model {
            case .wheel(let radius): wheel(&mesh, site, radius)
            case .sphere: sphere(&mesh, site)
            case .latticeTower: latticeTower(&mesh, site)
            case .observation: observation(&mesh, site)
            case .hotel: hotel(&mesh, site, clear)
            case .fort: fort(&mesh, site)
            case .pagoda: pagoda(&mesh, site, indianapolis: venue == "indianapolis")
            case .wing: wing(&mesh, site)
            case .arch: arch(&mesh, site, modern: year >= 2014)
            case .bridge(let color): bridge(&mesh, site, color, venue: venue)
            case .pavilion: bridge(&mesh, site, 0xbf5337, venue: venue)
            case .yacht: yacht(&mesh, site)
            case .stadium: stadium(&mesh, site, miami: venue == "miami")
            case .dome: dome(&mesh, site)
            case .crane: crane(&mesh, site)
            case .dunes: dunes(&mesh, site)
            case .horseRail: horseRail(&mesh, site)
            case .hangar: hangar(&mesh, site)
            case .villa(let color): villa(&mesh, site, color)
            case .colonnade: colonnade(&mesh, site)
            case .skyline(let height): skyline(&mesh, site, height)
            case .timing(let color): timing(&mesh, site, color)
            case .stand(let color): stand(&mesh, site, color)
            case .terrace(let color): terrace(&mesh, site, color)
            case .tents(let color): tents(&mesh, site, color)
            case .drum(let color): drum(&mesh, site, color)
            }
        }
    }

    /// Align cells to the portal, independent of how the renderer slices its blocks.
    /// The eastern (sea) side is a colonnade. The roof follows the tunnel curve.
    private static func tunnel(_ m: inout WorldMesh, _ range: Range<Double>, _ from: Double, _ to: Double,
                               _ sample: (Float) -> RoadPoint, _ clear: (V3, Float) -> Bool) {
        guard from < range.upperBound, to > range.lowerBound else { return }
        let cells = Int(ceil((range.upperBound - range.lowerBound) / 5))
        let step = (range.upperBound - range.lowerBound) / Double(cells)
        for i in 0..<cells {
            let station = range.lowerBound + Double(i) * step
            guard station >= from, station < to else { continue }
            let a = sample(Float(station)), b = sample(Float(station + step))
            let lintel = Site(a, 0, 0)
            m.quad(a.point(-11, 8), b.point(-11, 8), b.point(11, 8), a.point(11, 8), 0x777775, -up)
            m.quad(a.point(-11, 9.5), b.point(-11, 9.5), b.point(11, 9.5), a.point(11, 9.5), zinc)
            for x: Float in [-10.5, 10.5] {
                let left = x < 0
                let base: Float = left ? 8 : -3
                if clear(a.point(x), 9.5) && clear(b.point(x), 9.5) {
                    m.quad(a.point(x, base), b.point(x, base), b.point(x, 9.5), a.point(x, 9.5),
                           left ? pearl : 0xb7af9c, left ? a.right : -a.right)
                    lintel.box(&m, x, 2.4, 0, 1.1, 11.6, 0.84, 0x949795)
                }
                let lamp = x * 0.49
                m.quad(a.point(lamp - 0.18, 7.8), b.point(lamp - 0.18, 7.8),
                       b.point(lamp + 0.18, 7.8), a.point(lamp + 0.18, 7.8), 0xfff5ba, -up)
            }
            if i % 3 == 0 { lintel.box(&m, 0, 7.86, 0, 21, 0.24, 0.4, slate) }
            if i == 0 || i == cells - 1 {
                let portal = Site(i == 0 ? a : b, 0, 0)
                portal.box(&m, 0, 9.15, 0, 22.8, 2.7, 0.8, pearl)
                portal.box(&m, 0, 9.55, 0, 22.9, 0.43, 0.85, red)
            }
        }
    }
}

// MARK: - Observation decks and rides

extension GrandPrixLandmarks {
    private static func wheel(_ m: inout WorldMesh, _ s: Site, _ r: Float) {
        let flyer = r > 30
        let hub = flyer ? r + 12 : r + 6
        let cabins = flyer ? 28 : 32
        let rim: UInt32 = flyer ? zinc : 0xe94139
        let scale: Float = flyer ? 2 : 1
        let width = 2 * scale
        for sign: Float in [-1, 1] {
            for z: Float in [-1, 1] {
                m.tube(s.at(sign * width * 2.4, -5, z * r * 0.45), s.at(sign * width, hub), scale * 0.84, pearl, n: 6)
            }
        }
        m.tube(s.at(-width * 2, hub), s.at(width * 2, hub), scale * 1.65, rim, n: 12, caps: true)
        for i in 0..<cabins {
            let a = 2 * Float.pi * Float(i) / Float(cabins)
            let b = 2 * Float.pi * Float(i + 1) / Float(cabins)
            let y = hub + sin(a) * r, z = cos(a) * r
            let ny = hub + sin(b) * r, nz = cos(b) * r
            for sign: Float in [-1, 1] {
                let p = s.at(sign * width, y, z)
                m.tube(p, s.at(sign * width, ny, nz), 0.31 * scale, rim, n: 4)
                m.tube(p, s.at(sign * width * 1.32, hub), 0.095 * scale, pearl, n: 3)
                m.tube(p, s.at(-sign * width, ny, nz), 0.12 * scale, rim, n: 3)
            }
            m.tube(s.at(-width, y, z), s.at(width, y, z), scale * 0.23, zinc, n: 4)
            let color: UInt32 = flyer ? pearl : [red, gold, sea, blue][i % 4]
            let base = y - 1.1 * scale
            s.box(&m, 0, base, z, 2.9 * scale, 1.4 * scale, 1.8 * scale, glass)
            s.box(&m, 0, base - 0.73 * scale, z, 3 * scale, 0.7 * scale, 1.95 * scale, color)
            s.box(&m, 0, base + 0.74 * scale, z, 3 * scale, 0.2 * scale, 1.95 * scale, color)
        }
    }

    /// An original amber and indigo sunburst rendered with triangular LED panels.
    private static func sphere(_ m: inout WorldMesh, _ s: Site) {
        m.tube(s.at(0, -6), s.at(0, 3), 55, 0x313347, n: 24)
        let palette: [UInt32] = [0x273271, 0x5050a9, 0xa64697, 0xe05974, 0xfc9239, 0xffc33f, 0xffed96]
        func point(_ i: Int, _ j: Int) -> V3 {
            let a = Float(i % 40) * .pi / 20
            let b = Float(j) * .pi / 24
            let r = 69 * cos(b)
            return s.at(r * cos(a), 43 + 69 * sin(b), r * sin(a))
        }
        for j in -5..<12 {
            for i in 0..<40 {
                let a = point(i, j), b = point(i + 1, j), c = point(i + 1, j + 1), d = point(i, j + 1)
                let wave = sin(Float(i) * .pi / 5 + Float(j) * 0.47)
                let index = min(6, max(0, Int(2.2 + wave * 2.1 + Float(j) * 0.39)))
                let normal = a - s.at(0, 43)
                m.face(a, b, d, palette[index], normal)
                m.face(b, c, d, palette[min(6, index + (j % 2 == 0 ? 1 : 0))], normal)
            }
        }
    }

    /// Austin's 251-foot tower. The red pipes turn back over the glass deck.
    private static func observation(_ m: inout WorldMesh, _ s: Site) {
        s.box(&m, 0, 30, 0, 4.8, 70, 5, slate)
        for sign: Float in [-1, 1] {
            for x: Float in [-1, 1] {
                m.tube(s.at(6 * x, -5, 6 * sign), s.at(3 * x, 66, 3 * sign), 0.54, pearl)
            }
            for i in 0..<12 {
                let y = Float(i) * 5.5, width = 5.8 - Float(i) * 0.23
                let a = s.at(width, y, width * sign), b = s.at(0.23 - width, y + 5.5, (width - 0.23) * sign)
                m.tube(a, b, 0.34, pearl, n: 4)
                m.tube(a, s.at(-width, y, width * sign), 0.2, pearl, n: 4)
                m.tube(s.at(-width, y, -width * sign), b, 0.32, pearl, n: 4)
            }
        }
        s.box(&m, -3, 66, 0, 19, 1.3, 15, zinc)
        s.box(&m, -2.9, 68.2, 0, 18.3, 3.2, 14.3, glass)
        s.box(&m, -3, 69.99, 0, 19, 0.55, 15, pearl)
        for i in -8...8 {
            let z = Float(i) * 0.87
            let ribbon: [V3] = [s.at(21, 4, z), s.at(13, 7, z), s.at(9, 11, z),
                                s.at(7.5, 17, z), s.at(7.5, 66, z), s.at(6, 71, z),
                                s.at(3, 74, z), s.at(-1, 75.5, z), s.at(-7, 75, z), s.at(-13, 72.5, z)]
            for (p, q) in zip(ribbon, ribbon.dropFirst()) { m.tube(p, q, 0.33, red, n: 4) }
        }
        s.box(&m, 18, -0.5, 0, 7, 10, 15.5, slate)
    }

    private static func arch(_ m: inout WorldMesh, _ s: Site, modern: Bool) {
        // A timber barn for the old Österreichring and an open steel ring for the
        // modern circuit. The ring is deliberately left free of brand sculpture.
        guard modern else { villa(&m, s, 0x634538); return }
        var a = s.at(0, 0, -19)
        for i in 1...20 {
            let t = Float(i) * .pi / 20
            let b = s.at(0, 19 * sin(t), -19 * cos(t))
            m.tube(a, b, 1.15, zinc, n: 8)
            a = b
        }
        for sign: Float in [-1, 1] {
            s.box(&m, 0, -2, sign * 19, 6, 7, 5, slate)
        }
    }
}

// MARK: - Circuit architecture

extension GrandPrixLandmarks {
    private static func bridge(_ m: inout WorldMesh, _ s: Site, _ color: UInt32, venue: String) {
        let tall = venue == "shanghai"
        let deck: Float = tall ? 18 : 10
        for sign: Float in [-1, 1] {
            s.box(&m, sign * 15, (deck - 6) / 2, 0, 3.4, deck + 6, 4, zinc)
            m.tube(s.at(sign * 15, 2), s.at(sign * 9, deck), 0.72, pearl)
        }
        s.box(&m, 0, deck, 0, 34, 1.8, 7, color)
        switch venue {
        case "yeongam":
            // Painted wooden balustrades, exposed rafters and swept tiled eaves.
            s.box(&m, 0, deck + 1.35, 0, 32, 1.3, 5, color)
            for x in stride(from: -15, through: 15, by: 3) {
                for sign: Float in [-1, 1] {
                    s.box(&m, Float(x), deck + 3, 2.45 * sign, 0.42, 4, 0.42, color)
                    s.box(&m, Float(x), deck + 5, 2.45 * sign, 1.1, 0.6, 1.6, 0x32715a)
                }
            }
            for sign: Float in [-1, 1] {
                for x in -18..<18 {
                    let a = Float(x), b = a + 1
                    let h = deck + 5.3
                    let p = s.at(a, h + pow(a / 18, 8), 4.5 * sign)
                    let q = s.at(b, h + pow(b / 18, 8), 4.5 * sign)
                    let r = s.at(b, h + 2.3, 0), t = s.at(a, h + 2.3, 0)
                    m.quad(p, q, r, t, slate)
                    m.tube(p, t, 0.12, zinc, n: 4)
                }
            }
        case "monza":
            s.box(&m, 0, deck + 1.34, 0, 34, 1.45, 7.3, 0xd1c9b3)
            for sign: Float in [-1, 1] {
                for x in -8...8 { s.box(&m, Float(x) * 2, deck + 2.65, sign * 3.5, 0.17, 1.3, 0.17, slate) }
                s.box(&m, 0, deck + 3.33, sign * 3.5, 33, 0.15, 0.15, slate)
            }
        default:
            s.box(&m, 0, deck + 2.25, 0, 33.6, 3.6, 6.7, glass)
            s.box(&m, 0, deck + 4.4, 0, 34.6, 1.2, 7.2, color)
            for x in -8...8 { s.box(&m, Float(x) * 2, deck + 2.32, 0, 0.11, 3.1, 6.8, zinc) }
            if tall {
                s.box(&m, 0, deck + 6, 0, 31, 2.3, 6, glass)
                s.box(&m, 0, deck + 7.5, 0, 34, 0.72, 7.2, pearl)
            }
        }
    }

    /// The two ovoid envelopes are gridded with intersecting diagonal ribs. Test
    /// clearance along their long axes separately to fit the tight marina turn.
    private static func hotel(_ m: inout WorldMesh, _ s: Site, _ clear: (V3, Float) -> Bool) {
        bridge(&m, s, pearl, venue: "yas-marina")
        for sign: Float in [-1, 1] {
            let x = sign * 37
            guard [-14, 0, 14].allSatisfy({ clear(s.at(x, 0, $0), 26) }) else { continue }
            s.box(&m, sign * 25, 11, 0, 18, 6, 8, glass)
            s.box(&m, sign * 25, 14.3, 0, 18, 0.6, 8.6, pearl)
            let base = s.at(x, -6), roof = s.at(x, 32)
            m.solid(base, roof, 0x5d75b6, [V3(0, 13, 23), V3(0.42, 16, 27), V3(0.8, 14, 24),
                                          V3(0.94, 9.5, 17), V3(1, 0, 0)], n: 24, right: s.x)
            for i in 0..<7 {
                let y = Float(i) * 5
                let t = (y - 10) / 23
                let r = sqrt(1 - t * t)
                let next = sqrt(max(0, 1 - pow(t + 5 / 23, 2)))
                for j in 0..<24 {
                    let a = Float(j) * .pi / 12
                    let p = s.at(x + 17 * r * cos(a), y, 28 * r * sin(a))
                    for turn: Float in [-1, 1] {
                        let b = a + turn * .pi / 12
                        let q = s.at(x + 17 * next * cos(b), y + 5, 28 * next * sin(b))
                        m.tube(p, q, 0.18, pearl, n: 3)
                    }
                }
            }
        }
    }

    private static func pagoda(_ m: inout WorldMesh, _ s: Site, indianapolis: Bool) {
        if indianapolis {
            s.box(&m, 1, 12, 0, 11, 36, 22, pearl)
            for i in 0..<8 {
                let y = 9 + Float(i) * 4.2
                let d = 30 - Float(i) * 1.5
                s.box(&m, -1, y + 1.7, 0, 14, 3.5, d, glass)
                s.box(&m, -2, y + 3.74, 0, 17, 0.8, d + 2, zinc)
                for z in -2...2 { s.box(&m, -8, y + 1.8, Float(z) * 4, 0.25, 3.7, 0.25, pearl) }
            }
            m.tube(s.at(0, 42), s.at(0, 48), 0.27, slate)
        } else {
            m.tube(s.at(0, -6), s.at(0, 43), 9, 0xceb68e, n: 18)
            for i in 0..<8 {
                let y = 7 + Float(i) * 4.5
                let r = 11 + Float(i) * 0.53
                m.tube(s.at(0, y), s.at(0, y + 4.1), r, glass, n: 20)
                m.tube(s.at(0, y + 4), s.at(0, y + 4.5), r + 2, pearl, n: 20, caps: true)
                m.tube(s.at(0, y + 3.65), s.at(0, y + 4), r + 1, red, n: 20)
            }
            m.solid(s.at(0, 43), s.at(0, 48), pearl, [V3(0, 17, 17), V3(1, 0, 0)], n: 20)
        }
    }

    private static func wing(_ m: inout WorldMesh, _ s: Site) {
        s.box(&m, 1, 1, 0, 23, 14, 74, zinc)
        s.box(&m, 0, 9.2, 0, 23, 5.2, 74.2, glass)
        for i in -8...8 {
            let z = Float(i) * 4.15
            s.box(&m, -10.6, 2.5, z, 0.4, 5.4, 3.85, slate)
            s.box(&m, -11.6, 9.2, z, 0.4, 5.2, 0.21, pearl)
        }
        for i in -3..<3 {
            let z = Float(i) * 13
            let a = s.at(-15, 12.4, z), b = s.at(-15, 21, z + 10), c = s.at(-15, 12.4, z + 13)
            let d = s.at(13, 12.4, z), e = s.at(13, 13.8, z + 10), f = s.at(13, 12.4, z + 13)
            m.quad(a, b, e, d, pearl)
            m.quad(b, c, f, e, zinc)
            m.face(a, b, c, slate, -s.x)
            m.tube(a, b, 0.39, pearl, n: 4)
            m.tube(b, c, 0.39, pearl, n: 4)
        }
    }

    private static func stand(_ m: inout WorldMesh, _ s: Site, _ color: UInt32) {
        // Tier steps and alternating seat rows remain legible at riding height.
        for i in 0..<12 {
            let h = 2 + Float(i) * 0.91
            let x = Float(i) * 1.6 - 8.8
            s.box(&m, x, (h - 5) / 2, 0, 1.6, h + 5, 56, slate)
            for j in -2...2 {
                let shade = (i + j) % 4 == 0 ? pearl : color
                s.box(&m, x + 0.3, h + 0.22, Float(j) * 11.2, 0.68, 0.44, 9.7, shade)
            }
        }
        for z in stride(from: -27, through: 27, by: 9) {
            let p = Float(z)
            s.box(&m, 9, 13, p, 0.51, 8, 0.51, zinc)
            m.tube(s.at(9, 13, p), s.at(-8, 18, p), 0.25, zinc, n: 4)
            m.tube(s.at(9, 16, p), s.at(-8, 18, p), 0.26, pearl, n: 4)
        }
        m.quad(s.at(-9, 18, -29), s.at(10, 16, -29), s.at(10, 16, 29), s.at(-9, 18, 29), pearl)
        s.box(&m, -9, 18, 0, 0.41, 0.87, 58, color)
    }

    private static func tents(_ m: inout WorldMesh, _ s: Site, _ color: UInt32) {
        for j in -1...1 {
            let z = Float(j) * 19
            s.box(&m, 0, -2, z, 16, 6, 18.9, zinc)
            let top = s.at(1, 17, z)
            m.tube(s.at(1, 0, z), top + up, 0.24, slate)
            for sign: Float in [-1, 1] {
                let a = s.at(-9 * sign, 8, z + 9.5 * sign)
                let b = s.at(9 * sign, 8, z + 9.5 * sign)
                let c = s.at(9 * sign, 8, z - 9.5 * sign)
                let mid = s.at(9 * sign, 6.6, z)
                m.face(a, b, top, zinc)
                m.face(b, mid, top, color)
                m.face(mid, c, top, pearl)
                m.tube(b, b - 11 * up, 0.16, slate)
                m.tube(c, c - 11 * up, 0.16, slate)
            }
        }
    }
}

// MARK: - Waterfront and city

extension GrandPrixLandmarks {
    private static func yacht(_ m: inout WorldMesh, _ s: Site) {
        // Shallow stepped berth and individually flared hull, flying bridge and mast.
        s.box(&m, 0, -3.1, 0, 22, 5.2, 42, 0x318eac)
        s.box(&m, -9.5, -2.35, 0, 3.2, 6, 42, zinc)
        s.box(&m, -8, 0, 0, 0.6, 0.8, 42, slate)
        for i in -3...3 {
            let z = Float(i) * 5.7
            m.tube(s.at(-8.6, 0.4, z), s.at(-8.6, 1, z), 0.28, slate, caps: true)
            s.box(&m, 6, -0.46, z, 0.16, 0.12, 3.3, sea)
        }
        let stations: [(Float, Float)] = [(-15, 2.6), (-12, 3.9), (6, 3.9), (11, 3), (16, 0.12)]
        for sign: Float in [-1, 1] {
            for ((z, w), (end, width)) in zip(stations, stations.dropFirst()) {
                let a = s.at(sign * w, 2.3, z), b = s.at(sign * width, 2.3, end)
                let c = s.at(sign * width * 0.75, -1.5, end), d = s.at(sign * w * 0.75, -1.5, z)
                m.quad(a, b, c, d, 0xe9eef1, sign * s.x)
                m.quad(a, b, s.at(0, 2.3, end), s.at(0, 2.3, z), 0xc89268)
                m.tube(a + up * 0.64, b + up * 0.64, 0.062, pearl, n: 4)
                m.tube(a, a + up * 0.64, 0.062, zinc, n: 4)
            }
            for i in -3...2 {
                let p = s.at(sign * 3.72, 1.65, Float(i) * 2.8)
                m.ball(p, V3(0.26, 0.26, 0.26), glass)
            }
        }
        for i in 0..<3 {
            let y = 3.26 + Float(i) * 2.05, z = -0.55 - Float(i) * 1.5
            let width = 6.3 - Float(i) * 0.84, depth = 18 - Float(i) * 5.2
            s.box(&m, 0, y, z, width, 1.96, depth, glass)
            s.box(&m, 0, y - 0.62, z, width + 0.23, 0.84, depth + 0.24, pearl)
            s.box(&m, 0, y + 0.94, z, width + 0.54, 0.31, depth + 1.91, pearl)
        }
        m.tube(s.at(0, 8, -4), s.at(0, 12, -6), 0.23, zinc)
        m.tube(s.at(-2, 11, -5.5), s.at(2, 11, -5.5), 0.11, slate)
        m.ball(s.at(0, 12, -6), V3(0.61, 0.61, 0.61), pearl)
    }

    private static func fort(_ m: inout WorldMesh, _ s: Site) {
        let stone: UInt32 = 0xc49b63, cap: UInt32 = 0xeaca91
        s.box(&m, 3, 3, 0, 5.5, 16, 33, stone)
        for i in -8...8 { s.box(&m, 3, 11.6, Float(i) * 2, 5.6, 1.35, 1.13, cap) }
        m.tube(s.at(-2, -6), s.at(-2, 17), 6.2, stone, n: 16, caps: true)
        for y: Float in [3, 12.5, 15.6, 16.7] {
            m.tube(s.at(-2, y), s.at(-2, y + 0.38), 6.64, cap, n: 16, caps: true)
        }
        for i in 0..<16 {
            let a = Float(i) * .pi / 8, x = cos(a), z = sin(a)
            let radial = s.x * x + s.z * z
            m.box(s.at(-2, 17.9) + radial * 5.89, V3(1.63, 1.85, 1.45), cap, right: radial)
            if i % 2 == 0 { m.box(s.at(-2, 10) + radial * 6.2, V3(0.27, 2.7, 0.43), slate, right: radial) }
        }
    }

    private static func stadium(_ m: inout WorldMesh, _ s: Site, miami: Bool) {
        let color: UInt32 = miami ? 0x189394 : 0x4a82aa
        let seats = [V3(0, 74, 87), V3(0.78, 82, 88), V3(1, 80, 89), V3(1, 54, 65)]
        m.solid(s.at(0, -6), s.at(0, 34), color, seats, n: 24, right: s.x)
        for i in 0..<24 {
            let a = Float(i) * .pi / 12, b = Float(i + 1) * .pi / 12
            let h: Float = miami ? 41 : 49 + 9 * cos(a * 2)
            let k: Float = miami ? 41 : 49 + 9 * cos(b * 2)
            let p = s.at(cos(a) * 91, h, sin(a) * 100), q = s.at(cos(b) * 91, k, sin(b) * 100)
            let r = s.at(cos(b) * 49, k - 4, sin(b) * 62), t = s.at(cos(a) * 49, h - 4, sin(a) * 62)
            m.quad(p, q, r, t, i % 2 == 0 ? pearl : zinc)
            m.tube(p, q, 1.5, pearl)
            m.tube(s.at(cos(a) * 78, 1, sin(a) * 89), p, 1.1, pearl)
        }
        if miami {
            for x: Float in [-1, 1] {
                for z: Float in [-1, 1] {
                    let head = s.at(x * 61, 65, z * 65)
                    m.tube(s.at(x * 61, -6, z * 65), head, 2.2, pearl, caps: true)
                    m.tube(head, s.at(x * 87, 41, z * 25), 0.68, zinc)
                    m.tube(head, s.at(x * 22, 41, z * 95), 0.68, zinc)
                }
            }
        }
    }

    private static func dome(_ m: inout WorldMesh, _ s: Site) {
        s.box(&m, 0, 2.3, 0, 26, 15, 34, pearl)
        m.tube(s.at(0, 9.5), s.at(0, 14), 11.6, zinc, n: 16)
        m.solid(s.at(0, 14), s.at(0, 26), sea,
                [V3(0, 12, 12), V3(0.32, 11.4, 11.4), V3(0.66, 8.6, 8.6), V3(0.91, 4, 4), V3(1, 0, 0)], n: 16)
        m.tube(s.at(0, 25), s.at(0, 29), 0.17, gold)
        for i in -3...3 {
            s.box(&m, -13, 3.6, Float(i) * 4.5, 0.35, 7.5, 2.7, glass)
            s.box(&m, -13, 7.77, Float(i) * 4.5, 0.35, 1.12, 1.8, glass)
        }
        let base = s.at(-10, -5, 18)
        m.tube(base, base + up * 39, 2.29, pearl, n: 10)
        for y: Float in [28, 36] { m.tube(base + up * y, base + up * (y + 1.4), 3.54, zinc, n: 10, caps: true) }
        m.solid(base + up * 39, base + up * 48, sea, [V3(0, 2.5, 2.5), V3(1, 0, 0)])
    }

    private static func colonnade(_ m: inout WorldMesh, _ s: Site) {
        s.box(&m, 3, 5, 0, 18, 20, 48, 0xd8bc98)
        s.box(&m, -1, -2, 0, 26, 6, 50, zinc)
        s.box(&m, -1, 15, 0, 26, 2.3, 50, pearl)
        for i in -5...5 {
            let z = Float(i) * 4.4
            s.box(&m, -6, 6.5, z, 1, 11, 2.4, glass)
            m.tube(s.at(-11, 0, z), s.at(-11, 14, z), 0.89, pearl, n: 10)
            for y: Float in [1.47, 13.41] { s.box(&m, -11, y, z, 2.4, 1, 2.4, zinc) }
        }
        let a = s.at(-14, 16, -25), b = s.at(-14, 22), c = s.at(-14, 16, 25)
        m.face(a, b, c, 0xd8bc98, -s.x)
        m.quad(a, b, b + s.x * 26, a + s.x * 26, tile)
        m.quad(b, c, c + s.x * 26, b + s.x * 26, tile)
        m.tube(a, b, 0.62, pearl)
        m.tube(b, c, 0.62, pearl)
    }

    private static func skyline(_ m: inout WorldMesh, _ s: Site, _ height: Float) {
        for i in -1...1 {
            let h: Float = i == 0 ? height : height * (i < 0 ? 0.72 : 0.51)
            let x = i == 0 ? Float(8) : Float(-6)
            let z = Float(i) * 19
            let color: UInt32 = i == 0 ? 0x37637e : 0x57839a
            s.box(&m, x, (h - 6) / 2, z, 17, h + 6, 17, color)
            s.box(&m, x, h, z, 12, 4, 12, slate)
            for y in stride(from: Float(3), to: h, by: 3.5) { s.box(&m, x, y, z, 17.3, 0.86, 17.3, zinc) }
            for j in -2...2 { s.box(&m, x - 8.63, h / 2, z + Float(j) * 4, 0.34, h, 0.32, pearl) }
            if i == 0 { m.tube(s.at(x, h, z), s.at(x, h + 12, z), 0.32, pearl) }
        }
    }

    private static func terrace(_ m: inout WorldMesh, _ s: Site, _ color: UInt32) {
        s.box(&m, 0, 10.5, 0, 16, 31, 22, slate)
        for i in 0..<6 {
            let y = 4.4 * Float(i)
            let width = 18 + Float(i) * 2
            let depth = 23 + Float(i) * 4
            s.box(&m, 0, y + 2.6, 0, width, 3.9, depth, glass)
            s.box(&m, 0, y + 4.6, 0, width + 2.8, 1.58, depth + 2.8, color)
            s.box(&m, -width / 2, y + 1.79, 0, 1.3, 0.64, depth + 0.5, zinc)
        }
    }

    private static func crane(_ m: inout WorldMesh, _ s: Site) {
        for sign: Float in [-1, 1] {
            m.tube(s.at(6 * sign, -5, -8), s.at(2 * sign, 24), 0.83, tile)
            m.tube(s.at(6 * sign, -5, 8), s.at(2 * sign, 24), 0.83, tile)
            m.tube(s.at(2 * sign, 24), s.at(0, 32, -6), 0.62, tile)
        }
        s.box(&m, 0, 24, -2, 6, 4, 9, tile)
        s.box(&m, 0, 27, -2, 5, 2.6, 6, glass)
        s.box(&m, 0, 25, 4, 3, 1.4, 40, gold)
        m.tube(s.at(0, 32, -6), s.at(0, 25, 23), 0.2, slate, n: 4)
        m.tube(s.at(0, 25, 20), s.at(0, 9, 20), 0.23, slate, n: 4)
        s.box(&m, 0, 7.5, 20, 3.6, 3, 9.5, blue)
    }
}

// MARK: - Heritage and countryside

extension GrandPrixLandmarks {
    private static func villa(_ m: inout WorldMesh, _ s: Site, _ roof: UInt32) {
        s.box(&m, 0, 1, 0, 14, 12, 24, 0xf0d4a0)
        let a = s.at(-8.2, 6.9, -13), b = s.at(0, 12, -13), c = s.at(8.2, 6.9, -13)
        m.quad(a, b, b + s.z * 26, a + s.z * 26, roof)
        m.quad(b, c, c + s.z * 26, b + s.z * 26, roof)
        for side: Float in [-1, 1] {
            m.face(s.at(-7, 7, side * 12), s.at(0, 11.6, side * 12), s.at(7, 7, side * 12), 0xf0d4a0, side * s.z)
        }
        s.box(&m, 2, 11.4, -7, 1.7, 5.3, 1.7, tile)
        s.box(&m, 2, 14.19, -7, 2.1, 0.39, 2.1, pearl)
        for y: Float in [1.4, 5] {
            for j in -2...2 {
                let z = Float(j) * 4.5
                s.box(&m, -7.08, y, z, 0.28, 2.19, 1.7, glass)
                for side: Float in [-1, 1] { s.box(&m, -7.12, y, z + side * 1.31, 0.28, 2.3, 0.84, 0x436a55) }
            }
        }
        s.box(&m, -8, 3.75, 0, 2.25, 0.22, 23, 0x674433)
        s.box(&m, -9, 4.28, 0, 0.29, 0.97, 23, 0x876044)
    }

    private static func timing(_ m: inout WorldMesh, _ s: Site, _ stripe: UInt32) {
        s.box(&m, 0, 2.5, 0, 8, 16, 22, pearl)
        for i in -3...3 {
            let z = Float(i) * 3
            s.box(&m, -4, 2.3, z, 0.26, 4.9, 2.6, slate)
            s.box(&m, -4, 8.2, z, 0.32, 2, 2.56, glass)
            s.box(&m, -4.5, 6, z, 2.7, 0.68, 3, stripe)
        }
        s.box(&m, -1, 12, 4, 9.5, 4, 10, glass)
        s.box(&m, -1, 14, 4, 11, 0.62, 11.5, stripe)
        let clock = s.at(-4.4, 12.6, -6.4)
        m.tube(clock, clock - s.x * 0.51, 2.78, slate, n: 16, caps: true)
        m.tube(clock, clock - s.x * 0.58, 2.54, pearl, n: 16, caps: true)
        let face = clock - s.x * 0.7
        m.tube(face, face + up * 2.21, 0.14, slate, n: 4)
        m.tube(face, face + s.z * 1.32 + up * 0.61, 0.16, red, n: 4)
        m.tube(s.at(-4, 9, -6.4), s.at(-4, 14, -6.4), 0.41, slate)
        for z: Float in [0, 8] {
            m.tube(s.at(0, 14, z), s.at(0, 20, z), 0.13, slate)
            s.box(&m, 0, 19, z + 1.3, 0.11, 1.7, 2.6, stripe)
        }
    }

    private static func drum(_ m: inout WorldMesh, _ s: Site, _ color: UInt32) {
        m.tube(s.at(0, -6), s.at(0, 18), 6.8, 0xd5c6a9, n: 16)
        for y: Float in [8, 13, 18] {
            let radius: Float = y == 18 ? 12 : 9
            m.tube(s.at(0, y), s.at(0, y + 4.2), radius, glass, n: 16)
            m.tube(s.at(0, y + 3.8), s.at(0, y + 5), radius + 1.34, color, n: 16, caps: true)
            for i in 0..<16 {
                let a = Float(i) * .pi / 8
                let base = s.at(cos(a) * radius, y, sin(a) * radius)
                m.tube(base, base + up * 4, 0.19, pearl, n: 4)
            }
        }
        m.tube(s.at(0, 23), s.at(0, 31), 0.24, slate)
    }

    private static func hangar(_ m: inout WorldMesh, _ s: Site) {
        s.box(&m, 2, 1.3, 0, 26, 14, 40, 0x8c9788)
        m.solid(s.at(-11, 8), s.at(15, 8), zinc, [V3.zero, V3(0, 5, 20), V3(1, 5, 20), V3(1, 0, 0)],
                n: 18, right: up)
        for i in -3...3 {
            let z = Float(i) * 5
            s.box(&m, -11.2, 3.2, z, 0.56, 8, 4.78, slate)
            s.box(&m, -11.6, 5.6, z, 0.24, 1.4, 4.41, sea)
        }
        m.tube(s.at(-13, -5, -20), s.at(-13, 13, -20), 0.24, pearl)
        for i in 0..<5 {
            let t = Float(i)
            m.solid(s.at(-13, 13 - t * 0.27, -20 + t), s.at(-13, 12.73 - t * 0.27, -19 + t),
                    i % 2 == 0 ? red : pearl, [V3(0, 0.96 - t * 0.13, 0.96 - t * 0.13),
                                               V3(1, 0.83 - t * 0.13, 0.83 - t * 0.13)])
        }
    }

    private static func horseRail(_ m: inout WorldMesh, _ s: Site) {
        s.box(&m, 0, -2.6, 0, 16, 4.8, 47, 0x739650)
        for x: Float in [-7, 7] {
            for z in -5...5 { s.box(&m, x, 0.61, Float(z) * 4.5, 0.24, 1.9, 0.24, pearl) }
            s.box(&m, x, 1.48, 0, 0.24, 0.27, 47, pearl)
            s.box(&m, x, 0.65, 0, 0.24, 0.21, 47, pearl)
        }
        for z: Float in [-11, 11] {
            s.box(&m, 0, 0.63, z, 13, 1.9, 2.3, 0x365534)
            s.box(&m, 0, 1.51, z, 13, 0.24, 1.99, 0x4d713e)
            for x: Float in [-6, 6] { s.box(&m, x, 1.32, z, 0.3, 3.2, 0.31, red) }
        }
    }

    private static func dunes(_ m: inout WorldMesh, _ s: Site) {
        var random = LandscapeRandom(447)
        for i in -1...1 {
            let z = Float(i) * 11
            let y = random.between(6, 12)
            m.solid(s.at(0, -6, z), s.at(0, y, z), 0xe3c68d, [V3(0, 15, 14), V3(0.65, 10, 9),
                                                              V3(0.91, 4, 4), V3(1, 0, 0)], n: 9, right: s.x)
            for _ in 0..<12 {
                let p = s.at(random.between(-3, 3), y - 2, z + random.between(-3, 3))
                m.solid(p, p + up * 3, 0x899751, [V3(0, 0.9, 0.9), V3(1, 0, 0)], n: 4)
            }
        }
    }
}

extension GrandPrixLandmarks {
    /// The half-scale Eiffel Tower on the Las Vegas Strip.
    private static func latticeTower(_ m: inout WorldMesh, _ s: Site) {
        let bronze: UInt32 = 0xb3784f
        let tiers: [(Float, Float)] = [(-5, 29), (10, 23), (20, 18), (30, 14), (43, 10), (57, 8),
                                       (71, 6), (86, 5), (101, 4), (117, 3.5), (132, 3), (143, 2.5)]
        for ((y, w), (top, width)) in zip(tiers, tiers.dropFirst()) {
            for sign: Float in [-1, 1] {
                for side: Float in [-1, 1] {
                    let p = s.at(w * sign, y, w * side)
                    let q = s.at(width * sign, top, width * side)
                    m.tube(p, q, max(0.52, w * 0.1), bronze, n: 5)
                    m.tube(p, s.at(-w * sign, y, w * side), 0.49, gold, n: 4)
                    if y >= 20 {
                        m.tube(p, s.at(width * sign, top, -width * side), 0.32, bronze, n: 4)
                        m.tube(p, s.at(-width * sign, top, width * side), 0.32, bronze, n: 4)
                    }
                }
            }
        }
        for (y, width): (Float, Float) in [(30, 37), (57, 23), (143, 12)] {
            s.box(&m, 0, y, 0, width, 3.2, width, bronze)
            s.box(&m, 0, y + 1.6, 0, width + 1, 0.65, width + 1, gold)
        }
        m.tube(s.at(0, 144), s.at(0, 164), 0.81, bronze, n: 6)
    }
}
