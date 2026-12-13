import Foundation
import CryptoKit
import simd

struct TrackHeight: Sendable {
    let at, height: Double
}

struct TrackLine: Sendable {
    let map: TrackMap
    let ids: (forward: String, reverse: String)
    let heightAnchors: [TrackHeight]
    let path: [SIMD2<Double>]
    let length: Double
    let spacing: Double
    let missing: Bool

    init(_ fixes: [TrackFix]) throws {
        guard fixes.count <= 250_000 else { throw RealTrackError.limits }
        guard let start = fixes.first, fixes.count > 1 else { throw RealTrackError.missing }
        guard fixes.allSatisfy({ (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude) &&
            (-500...9000).contains($0.height ?? 0) }) else { throw RealTrackError.coordinates }
        let projection = TrackMap(latitude: start.latitude, longitude: start.longitude)
        map = projection
        var distance = 0.0, heights = [TrackHeight]()
        var positions = [SIMD2<Double>](), offsets = [Double]()
        for fix in fixes {
            let p = projection.project(fix.latitude, fix.longitude)
            if let last = positions.last {
                let d = simd_distance(p, last)
                if d < 0.25 { continue }
                distance += d
            }
            positions.append(p)
            offsets.append(distance)
            if let h = fix.height { heights.append(TrackHeight(at: distance, height: h)) }
        }
        guard (20...500_000).contains(distance) else { throw RealTrackError.distance }
        ids = (Self.fingerprint(fixes), Self.fingerprint(fixes.reversed()))
        missing = heights.count < positions.count
        length = distance
        let count = Int(ceil(distance / 4))
        spacing = distance / Double(count)
        var points = Self.resample(positions, offsets, count: count)
        // Repeated binomial smoothing softens small GPS zigzags without
        // moving either endpoint or rounding off whole switchbacks.
        for _ in 0..<3 {
            var next = points
            for i in 1..<count { next[i] = (points[i-1] + points[i] * 2 + points[i+1]) * 0.25 }
            points = next
        }
        path = points
        heightAnchors = heights
    }

    private static func fingerprint<S: Sequence>(_ fixes: S) -> String where S.Element == TrackFix {
        // Hash normalized source geometry before any DEM request or floating
        // point projection. GPX names, timestamps and other metadata are absent.
        var words = [Int32]()
        words.reserveCapacity(fixes.underestimatedCount * 3)
        for fix in fixes {
            words.append(Int32((fix.latitude * 1e7).rounded()).littleEndian)
            words.append(Int32((fix.longitude * 1e7).rounded()).littleEndian)
            let height = fix.height.map { Int32(($0 * 1000).rounded()) } ?? Int32.min
            words.append(height.littleEndian)
        }
        let digest = words.withUnsafeBytes { SHA256.hash(data: Data($0)) }
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    private static func resample<V: SIMD>(_ points: [V], _ offsets: [Double], count: Int) -> [V] where V.Scalar == Double {
        var result = [points[0]], segment = 1
        let step = offsets.last! / Double(count)
        result.reserveCapacity(count + 1)
        for i in 1..<count {
            let d = Double(i) * step
            while segment + 1 < offsets.count && offsets[segment] < d { segment += 1 }
            let t = (d - offsets[segment-1]) / (offsets[segment] - offsets[segment-1])
            let a = points[segment-1]
            result.append(a + (points[segment] - a) * t)
        }
        result.append(points.last!)
        return result
    }

    private func profileHeights(_ anchors: [TrackHeight]) -> [Double] {
        guard !anchors.isEmpty else { return [Double](repeating: 0, count: path.count) }
        var fixes = anchors
        if anchors.count >= 3 {
            // A single bad altitude at either end should not drag an entire
            // climb toward it when the grade limiter starts working.
            for (end, neighbor) in [(0,1), (anchors.count-1,anchors.count-2)] {
                let a = anchors[end], b = anchors[neighbor]
                if abs(a.height - b.height) > max(10, 0.45 * abs(a.at - b.at)) {
                    fixes[end] = TrackHeight(at: a.at, height: b.height)
                }
            }
        }
        // Replace isolated impossible peaks before interpolating long spans.
        for i in anchors.indices where i > 0 && i < anchors.count - 1 {
            let a = anchors[i-1], b = anchors[i], c = anchors[i+1]
            let left = (b.height - a.height) / (b.at - a.at)
            let right = (c.height - b.height) / (c.at - b.at)
            if left * right < 0, min(abs(left), abs(right)) > 0.45 {
                let expected = a.height + (c.height - a.height) * (b.at - a.at) / (c.at - a.at)
                fixes[i] = TrackHeight(at: b.at, height: expected)
            }
        }
        var heights = [Double](), j = 0
        heights.reserveCapacity(path.count)
        for i in path.indices {
            let d = Double(i) * spacing
            while j + 1 < fixes.count && fixes[j].at < d { j += 1 }
            let a = fixes[max(0, j-1)], b = fixes[j]
            let t = b.at == a.at ? 1 : min(1, max(0, (d - a.at) / (b.at - a.at)))
            heights.append(a.height + (b.height - a.height) * t)
        }
        // Three short box filters approximate a Gaussian in metres. Clamp
        // the slope of bad fixes before they can become trainer targets.
        for i in 1..<heights.count {
            let limit = simd_distance(path[i], path[i-1]) * 0.25
            let h = heights[i-1]
            heights[i] = max(h - limit, min(h + limit, heights[i]))
        }
        for _ in 0..<3 {
            var smoothed = heights
            for i in 1..<(heights.count - 1) {
                let r = min(4, i, heights.count - 1 - i)
                smoothed[i] = heights[(i-r)...(i+r)].reduce(0,+) / Double(2*r+1)
            }
            heights = smoothed
        }
        return heights
    }

    func profile(_ anchors: [TrackHeight]) throws -> (length: Double, samples: [SIMD3<Double>]) {
        let heights = profileHeights(anchors)
        var road = [SIMD3<Double>](), offsets = [Double](), distance = 0.0
        for i in path.indices {
            let p = SIMD3(path[i].x, heights[i], -path[i].y)
            if let last = road.last {
                let d = simd_distance(p, last)
                if d < 0.001 { continue }
                distance += d
            }
            offsets.append(distance)
            road.append(p)
        }
        guard (20...500_000).contains(distance) else { throw RealTrackError.distance }
        let points = Self.resample(road, offsets, count: Int(ceil(distance / 4)))
        return (distance, points)
    }

    func makeTrack(name: String, heights: [TrackHeight], note: String) throws -> RealTrack {
        let geometry = try profile(heights)
        return try RealTrack(name: name, note: note, map: map, ids: ids, length: geometry.length, samples: geometry.samples)
    }
}
