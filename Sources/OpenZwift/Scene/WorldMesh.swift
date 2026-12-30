import simd
import Foundation

typealias V3 = SIMD3<Float>
let east = V3(1, 0, 0)
let up = V3(0, 1, 0)
let south = V3(0, 0, 1)

/// Matches PackedVertex in the Metal shader. Most of the scene consists of
/// flat-shaded triangles. Packing the normal and albedo keeps streaming cheap.
struct WorldVertex {
    var x, y, z: Float
    var rgb: UInt32
    var normal: SIMD4<Int8>

    init(_ p: V3, _ color: UInt32, _ n: V3, _ joint: Int8) {
        (x, y, z) = (p.x, p.y, p.z)
        rgb = color
        normal = .init(Int8(n.x * 126), Int8(n.y * 126), Int8(n.z * 126), joint)
    }
}

struct LandscapeRandom {
    var state: UInt64

    init(_ index: Int) {
        state = UInt64(bitPattern: Int64(index)) &* 0x9E3779B97F4A7C15 &+ 117
    }

    mutating func next() -> Float {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Float(state >> 40) / 16777216
    }

    mutating func between(_ a: Float, _ b: Float) -> Float { a + next() * (b - a) }
    mutating func pick(_ colors: [UInt32]) -> UInt32 { colors[Int(next() * Float(colors.count))] }
}

/// A tiny triangle builder shared by the road, scenery and articulated rider.
/// Joint 0 is fixed in world space, 1–3 are for the background, and 4+ ride.
struct WorldMesh {
    var vertices = [WorldVertex]()
    var joint: Int8 = 0
    // Opt in only when exporting a single rider for the close-range camera.
    var closeUp = false
    // Keep tree placement metadata for scenery checks in debug builds.
    struct Planting {
        var root: V3
        let height, radius: Float
        let fir: Bool
        let range: Range<Int>
    }
    var plantings: [Planting] = []

    mutating func recordTree(from first: Int, at p: V3, height: Float, radius: Float, fir: Bool) {
        #if DEBUG
        guard first < vertices.count else { return }
        plantings.append(Planting(root: p, height: height, radius: radius, fir: fir, range: first..<vertices.count))
        #endif
    }

    mutating func face(_ a: V3, _ b: V3, _ c: V3, _ tint: UInt32, _ hint: V3 = up) {
        var n = cross(b - a, c - a)
        let l = length_squared(n)
        if l < 1e-16 { return }
        n /= sqrt(l)
        if dot(n, hint) < 0 { n = -n }
        vertices.append(.init(a, tint, n, joint))
        vertices.append(.init(b, tint, n, joint))
        vertices.append(.init(c, tint, n, joint))
    }

    mutating func quad(_ a: V3, _ b: V3, _ c: V3, _ d: V3, _ color: UInt32, _ hint: V3 = up) {
        face(a, b, c, color, hint)
        face(a, c, d, color, hint)
    }

    mutating func box(_ p: V3, _ size: V3, _ color: UInt32, right: V3 = east) {
        let dx = right * (size.x * 0.5)
        let dz = cross(right, up) * (size.z * 0.5)
        let y = up * (size.y * 0.5)
        let a = p-dx-dz, b = p+dx-dz, c = p+dx+dz, d = p-dx+dz
        quad(a+y, b+y, c+y, d+y, color)
        quad(a-y, b-y, c-y, d-y, color, -up)
        quad(a-y, b-y, b+y, a+y, color, -dz)
        quad(b-y, c-y, c+y, b+y, color, dx)
        quad(c-y, d-y, d+y, c+y, color, dz)
        quad(d-y, a-y, a+y, d+y, color, -dx)
    }

    private static let circles: [[SIMD2<Float>]] = (0...64).map { count in
        (0..<count).map {
            let t = Float($0) * (2 * .pi / Float(count))
            return SIMD2(cos(t), sin(t))
        }
    }

    /// Ring sweep around a span. Stations are (distance fraction, width, depth).
    mutating func solid(_ a: V3, _ b: V3, _ color: UInt32, _ stations: [V3],
                        n: Int = 8, right: V3 = east) {
        if closeUp && distance_squared(a,b) < 1e-14 { return }
        let n = closeUp ? min(64, n * 3) : n
        let t = normalize(b - a)
        let z = normalize(cross(abs(dot(t, right)) > 0.99 ? south : right, t))
        let x = cross(t, z)
        let circle = Self.circles[n]
        var s1 = stations[0]
        for s2 in stations.dropFirst() {
            let c1 = a + s1.x * (b-a), c2 = a + s2.x * (b-a)
            if closeUp && s1.y > 0 && s1.z > 0 && s2.y > 0 && s2.z > 0 && abs(s2.x-s1.x) > 1e-5 {
                // Use analytic normals around each tapered ellipse. Retain
                // hard edges at tube ends and changes in profile.
                func pair(_ v: SIMD2<Float>) -> (WorldVertex, WorldVertex) {
                    let p = c1 + x*(v.x*s1.y) + z*(v.y*s1.z)
                    let q = c2 + x*(v.x*s2.y) + z*(v.y*s2.z)
                    let along = (q-p) * (s2.x > s1.x ? 1 : -1)
                    let n1 = normalize(cross(along, z*(v.x*s1.z) - x*(v.y*s1.y)))
                    let n2 = normalize(cross(along, z*(v.x*s2.z) - x*(v.y*s2.y)))
                    return (WorldVertex(p, color, n1, joint), WorldVertex(q, color, n2, joint))
                }
                var last = pair(circle[0])
                for i in 1...n {
                    let next = pair(circle[i % n])
                    vertices += [last.0, last.1, next.1, last.0, next.1, next.0]
                    last = next
                }
                s1 = s2
                continue
            }
            var d1 = c1 + x*s1.y, d2 = c2 + x*s2.y
            for i in 1...n {
                let v = circle[i % n]
                let r1 = c1 + x*(v.x*s1.y) + z*(v.y*s1.z)
                let r2 = c2 + x*(v.x*s2.y) + z*(v.y*s2.z)
                var hint: V3 = (d1-c1) + (r1-c1)
                hint += (d2-c2) + (r2-c2)
                if abs(s2.x-s1.x) < 1e-5 { hint = t*(s1.y-s2.y) }
                quad(d1, d2, r2, r1, color, hint)
                d1 = r1
                d2 = r2
            }
            s1 = s2
        }
    }

    mutating func tube(_ a: V3, _ b: V3, _ radius: Float, _ color: UInt32, n: Int = 6, caps: Bool = false) {
        var rings = [V3(0, radius, radius), V3(1, radius, radius)]
        if caps {
            rings = [.zero] + rings + [V3(1,0,0)]
        }
        solid(a, b, color, rings, n: n)
    }

    mutating func ball(_ center: V3, _ radii: V3, _ color: UInt32, n: Int = 7, rings: Int = 4) {
        let rings = closeUp ? rings * 2 : rings
        var profile = [V3.zero]
        for i in 1..<rings {
            let t = Float(i) / Float(rings) * .pi
            profile.append(V3((1-cos(t))/2, radii.x*sin(t), radii.z*sin(t)))
        }
        profile.append(V3(1,0,0))
        solid(center - up*radii.y, center + up*radii.y, color, profile, n: n)
    }
}

func pose(_ p: V3, x: V3 = east, y: V3 = up, z: V3 = south) -> simd_float4x4 {
    .init(.init(x, 0), .init(y, 0), .init(z, 0), .init(p, 1))
}

func spin(_ angle: Float, _ axis: V3) -> simd_float4x4 {
    simd_float4x4(simd_quatf(angle: angle, axis: axis))
}
