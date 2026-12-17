import Foundation
import CryptoKit
import simd

struct GeoPoint: Codable, Equatable, Sendable {
    let latitude, longitude, elevation: Double
}

enum RealTrackError: LocalizedError {
    case format, limits, coordinates, distance, missing, storage
    var errorDescription: String? {
        switch self {
        case .format: return "Choose a UTF-8 GPX track or route without an XML document type."
        case .limits: return "Use a GPX file up to 32 MB and 250,000 points."
        case .coordinates: return "The route contains invalid latitude or longitude values."
        case .distance: return "Choose a continuous route between 20 m and 500 km."
        case .missing: return "No connected track or route points found in this GPX."
        case .storage: return "This saved route could not be read."
        }
    }
}

/// A spherical azimuthal equidistant projection around the first fix. This
/// keeps bearings and distances continuous across the antimeridian.
struct TrackMap: Sendable {
    private static let radians = Double.pi / 180
    private static let radius = 6_371_008.8
    let latE7, lonE7: Int32
    private let longitude0, sin0, cos0: Double

    init(latitude: Double, longitude: Double) {
        latE7 = Int32((latitude * 1e7).rounded())
        lonE7 = Int32((longitude * 1e7).rounded())
        longitude0 = Double(lonE7) / 1e7 * Self.radians
        let lat = Double(latE7) / 1e7 * Self.radians
        sin0 = sin(lat)
        cos0 = cos(lat)
    }

    func project(_ latitude: Double, _ longitude: Double) -> SIMD2<Double> {
        let lat = latitude * Self.radians, delta = longitude * Self.radians - longitude0
        let x = cos(lat) * sin(delta)
        let y = cos0 * sin(lat) - sin0 * cos(lat) * cos(delta)
        let z = sin0 * sin(lat) + cos0 * cos(lat) * cos(delta)
        let s = hypot(x, y)
        guard s > 0 else { return .zero }
        return SIMD2(x, y) * (Self.radius * atan2(s, z) / s)
    }

    func unproject(_ p: SIMD2<Double>, elevation: Double) -> GeoPoint {
        let r = hypot(p.x, p.y)
        if r < 1e-8 {
            return GeoPoint(latitude: Double(latE7) / 1e7, longitude: Double(lonE7) / 1e7, elevation: elevation)
        }
        let c = r / Self.radius, s = sin(c), a = cos(c)
        let lat = asin(max(-1, min(1, a * sin0 + p.y * s * cos0 / r)))
        let lon = longitude0 + atan2(p.x * s, r * cos0 * a - p.y * sin0 * s)
        return GeoPoint(latitude: lat / Self.radians, longitude: (lon / Self.radians).remainder(dividingBy: 360),
                        elevation: elevation)
    }
}

/// Immutable geometry, sampled at equal distance along the smoothed 3D road.
/// The current ride can keep using this object after the disk library changes.
final class RealTrack: Hashable, Identifiable, Sendable {
    let id, reverseID, name, elevationNote: String
    let length, minElevation, maxElevation: Double
    let ascent: Int
    let map: TrackMap
    let samples: [SIMD3<Double>]
    private let spacing: Double
    // A return trip reuses the same physical road. Only the course clock and
    // direction change, so scenery, exports and recovery share one set of fixes.
    let outbound: RealTrack?
    var sourceRoute: RealTrack { outbound ?? self }
    let isLoop: Bool
    // Direction is a property of the road, independent of the return leg.
    let isReversed: Bool
    static let reverseSuffix = " · Reverse"
    var routeTitle: String {
        if let outbound { return outbound.routeTitle }
        guard isReversed, name.hasSuffix(Self.reverseSuffix) else { return name }
        return String(name.dropLast(Self.reverseSuffix.count))
    }
    static let turnLength = Double.pi * Drafting.lane

    static func returnID(for id: String) -> String {
        let digest = SHA256.hash(data: Data(("return-v1/" + id).utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    private init(returningOn route: RealTrack) {
        outbound = route
        isReversed = route.isReversed
        isLoop = false
        roamStart = nil
        id = Self.returnID(for: route.id)
        reverseID = Self.returnID(for: route.reverseID)
        name = String(route.name.prefix(66)) + " · Out & back"
        elevationNote = route.elevationNote
        length = 2 * route.length + Self.turnLength
        minElevation = route.minElevation
        maxElevation = route.maxElevation
        ascent = route.roundTripAscent
        roundTripAscent = ascent
        map = route.map
        samples = route.samples
        spacing = route.spacing
    }

    private let roundTripAscent: Int

    func rideRoute(turnAround: Bool = true) -> RealTrack {
        guard turnAround, !isLoop, !isRoaming else { return sourceRoute }
        return outbound == nil ? RealTrack(returningOn: self) : self
    }

    /// Convert the increasing odometer to the position on the original road.
    /// The bike follows a semicircle from the right lane into the opposite lane.
    func roadDistance(at meters: Double) -> Double {
        guard let outbound else { return meters }
        return min(meters, outbound.length, length - meters)
    }

    let roamStart: RoamStart?
    var isRoaming: Bool { roamStart != nil }

    static func validID(_ id: String) -> Bool {
        id.utf8.count == 32 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// Projection only. A free-roam session has no route polyline or finish.
    /// The random room identifier contains no information about the start.
    init(roam: RoamStart, recoveryID: String? = nil) throws {
        guard roam.valid else { throw RealTrackError.coordinates }
        if let recoveryID, !Self.validID(recoveryID) { throw RealTrackError.storage }
        outbound = nil
        isLoop = false
        isReversed = false
        roundTripAscent = 0
        roamStart = roam
        map = TrackMap(latitude: roam.latitude, longitude: roam.longitude)
        name = "Free roam · " + roam.name
        elevationNote = "Live terrain"
        id = recoveryID ?? UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        reverseID = id
        samples = []
        length = 0
        spacing = 0
        ascent = 0
        minElevation = 0
        maxElevation = 0
    }

    static func == (lhs: RealTrack, rhs: RealTrack) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    static func parse(_ data: Data, name: String, online: Bool) async throws -> RealTrack {
        try Task.checkCancellation()
        let segment = try GPXReader.read(data)
        let line = try TrackLine(segment.points)
        let heights = try await line.elevations(online: online)
        try Task.checkCancellation()
        let note = heights.note + (segment.partial ? " · Longest continuous section" : "")
        return try line.makeTrack(name: name, heights: heights.values, note: note)
    }

    convenience init(name: String, coordinates: [GeoPoint]) throws {
        let fixes = coordinates.map { TrackFix(latitude: $0.latitude, longitude: $0.longitude, height: $0.elevation) }
        let line = try TrackLine(fixes)
        let geometry = try line.profile(line.heightAnchors)
        try self.init(name: name, note: "GPX elevation", map: line.map, ids: line.ids, length: geometry.length, samples: geometry.samples)
    }

    func reversed() throws -> RealTrack {
        if let outbound { return try outbound.reversed().rideRoute() }
        let suffix = Self.reverseSuffix
        let title = isReversed ? routeTitle : String(name.unicodeScalars.prefix(70)) + suffix
        return try RealTrack(name: title, note: elevationNote, map: map, ids: (reverseID, id),
                             length: length, samples: samples.reversed(), isReversed: !isReversed)
    }

    init(name: String, note: String, map: TrackMap, ids: (String, String), length: Double, samples: [SIMD3<Double>],
         isReversed: Bool = false) throws {
        self.isReversed = isReversed
        outbound = nil
        roamStart = nil
        guard (20...500_000).contains(length), (6...125_001).contains(samples.count) else { throw RealTrackError.distance }
        let step = length / Double(samples.count - 1)
        guard (3.3...4.01).contains(step) else { throw RealTrackError.storage }
        self.map = map
        id = ids.0
        reverseID = ids.1
        self.length = length
        spacing = step
        let title = name.components(separatedBy: .controlCharacters).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = title.isEmpty ? "GPX route" : String(title.unicodeScalars.prefix(80))
        elevationNote = note
        self.samples = samples
        // Allow GPS drift at a loop closure without classifying a short
        // straight course as a loop just because it is less than 50 m long.
        let delta = samples[samples.count - 1] - samples[0]
        isLoop = hypot(delta.x, delta.z) <= min(50, length * 0.1)
        var gain = 0.0, low = samples[0].y, high = low
        for i in samples.indices {
            let p = samples[i]
            guard (-500...9_000).contains(p.y), abs(p.x) < 510_000, abs(p.z) < 510_000 else {
                throw RealTrackError.storage
            }
            if i > 0 {
                guard simd_distance(p, samples[i-1]) <= step + 0.01 else { throw RealTrackError.storage }
                gain += max(0, p.y - samples[i-1].y)
            }
            low = min(low, p.y)
            high = max(high, p.y)
        }
        minElevation = low
        maxElevation = high
        ascent = Int(gain.rounded())
        roundTripAscent = Int((2 * gain - delta.y).rounded())
    }

    func project(latitude: Double, longitude: Double) -> SIMD2<Double> {
        map.project(latitude, longitude)
    }

    func coordinate(at meters: Double) -> GeoPoint {
        let p = evaluate(meters).point
        return map.unproject(SIMD2(p.x, -p.z), elevation: p.y)
    }

    func roadXY(at meters: Double) -> SIMD2<Double> {
        let p = evaluate(meters).point
        return .init(p.x, -p.z)
    }

    func elevation(at meters: Double) -> Double { evaluate(meters).point.y }
    func grade(at meters: Double) -> Double {
        let v = evaluate(meters).tangent
        return 100 * v.y / max(0.001, hypot(v.x, v.z))
    }

    /// A tight hairpin can collapse the horizontal steering tangent almost
    /// to zero without any sudden increase in the climb. Gravity follows
    /// dh/ds from the height spline and the stored 3D road spacing instead.
    /// Preserve the route's 25% limit for unusually steep or noisy fixes.
    func roadProfile(at meters: Double) -> (grade: Double, elevation: Double) {
        let sample = evaluate(meters)
        let limit = 0.25 / hypot(1, 0.25)
        let rise = max(-limit, min(limit, sample.risePerMeter))
        return (100 * rise / sqrt(1 - rise*rise), sample.point.y)
    }

    func sample(_ meters: Float) -> RoadPoint {
        let distance = meters.isFinite ? Double(meters) : 0
        let (point, tangent, _) = evaluate(distance)
        let f = SIMD3<Float>(simd_normalize(tangent))
        let right = simd_normalize(SIMD3<Float>(-f.z, 0, f.x))
        // Continue a little before and beyond the route for the camera,
        // road mesh and finish animation. Geographic lookups stay on course.
        let extra = isRoaming ? 0 : max(-500, min(500, distance - min(length, max(0, distance))))
        let p = SIMD3<Float>(point) + f * Float(extra)
        return RoadPoint(p: p, forward: f, right: right, phase: isRoaming ? 0 : Float(2 * .pi * distance / length))
    }

    private func evaluate(_ meters: Double) -> (point: SIMD3<Double>, tangent: SIMD3<Double>, risePerMeter: Double) {
        if let roamStart {
            let a = roamStart.bearing * .pi / 180
            return (.zero, .init(sin(a), 0, -cos(a)), 0)
        }
        if let outbound {
            let at = meters.isFinite ? meters : 0
            let sample = outbound.evaluate(roadDistance(at: at))
            if at < outbound.length { return sample }
            if at >= outbound.length + Self.turnLength {
                return (sample.point, -sample.tangent, -sample.risePerMeter)
            }
            // The camera and cyclist both use this frame. Rotating the lane
            // offset around the endpoint sweeps a continuous left U-turn.
            let angle = (at - outbound.length) / Drafting.lane
            let axis = simd_normalize(SIMD3(sample.tangent.x, 0, sample.tangent.z))
            let right = SIMD3(-axis.z, 0, axis.x)
            return (sample.point, axis * cos(angle) - right * sin(angle), 0)
        }
        let u = (meters.isFinite ? max(0, min(length, meters)) : 0) / spacing
        let i = min(Int(u), samples.count - 2)
        let t = min(1.0, u - Double(i))
        let a = samples[i], b = samples[i+1], delta = b - a
        var m0 = i > 0 ? (b - samples[i-1]) * 0.5 : delta
        var m1 = i + 2 < samples.count ? (samples[i+2] - a) * 0.5 : delta
        // Monotone height interpolation avoids artificial peaks in the
        // profile, while the horizontal Catmull-Rom tangent steers the bike.
        func rise(_ left: Double, _ right: Double) -> Double {
            left * right > 0 ? 2 * left * right / (left + right) : 0
        }
        if i > 0 { m0.y = rise(a.y - samples[i-1].y, delta.y) }
        if i + 2 < samples.count { m1.y = rise(delta.y, samples[i+2].y - b.y) }
        let c = delta * 3 - m0 * 2 - m1
        let d = m0 + m1 - delta * 2
        let point = a + (m0 + (c + d * t) * t) * t
        var tangent = m0 + (c * 2 + d * (3 * t)) * t
        let risePerMeter = tangent.y / spacing
        if hypot(tangent.x, tangent.z) < 0.01 {
            tangent = hypot(delta.x, delta.z) > 0.01 ? delta : SIMD3(0, 0, -1)
        }
        // A tight turn can shorten the horizontal spline derivative. Keep
        // the apparent incline and direction within the same profile limit.
        let riseLimit = 0.25 * hypot(tangent.x, tangent.z)
        tangent.y = max(-riseLimit, min(riseLimit, tangent.y))
        return (point, tangent, risePerMeter)
    }
}
