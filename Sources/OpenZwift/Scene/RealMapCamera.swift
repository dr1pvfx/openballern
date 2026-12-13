import Foundation

/// Shared chase geometry for MapKit and the animated Metal cyclist. Only
/// orientation is filtered so the rider stays at the actual route position.
struct RealMapCamera {
    struct Frame: Equatable {
        let center: GeoPoint
        let heading: Double
        let riderYaw: Float

        // MapKit measures pitch in degrees from straight down. Aim past
        // the rider to leave the lower third of the screen for the bike.
        static let distance = 12.0
        static let pitch = 70.0
        static let lead = distance * 0.245
        static let pitchRadians = Float(pitch * .pi / 180)
        static let height = Float(distance) * cos(pitchRadians)
        static let setback = Float(distance) * sin(pitchRadians) - Float(lead)
    }

    private var last: (trackID: String, time: TimeInterval, distance: Double, yaw: Double)?

    mutating func update(ride: Ride, now: TimeInterval) -> Frame? {
        guard let track = ride.world.track, let point = ride.location, now.isFinite else {
            last = nil
            return nil
        }

        // Measure the road tangent in local east/north metres so long
        // tracks and crossings of ±180° keep the correct bearing.
        let local = TrackMap(latitude: point.latitude, longitude: point.longitude)
        let s = ride.routeDistance
        var bearing = ride.heading
        if ride.roam == nil {
            let a = track.coordinate(at: s - 0.5), b = track.coordinate(at: s + 0.5)
            let v = local.project(b.latitude, b.longitude) - local.project(a.latitude, a.longitude)
            if hypot(v.x, v.y) > 0.1 { bearing = atan2(v.x, v.y) }
        }
        var yaw = bearing
        if let last, last.trackID == track.id, (0...50).contains(s - last.distance) {
            let dt = now - last.time
            let turn = (yaw - last.yaw).remainder(dividingBy: 2 * .pi)
            if (0...0.75).contains(dt), abs(turn) > 0.0001 {
                let limit = dt * 2.2
                yaw = last.yaw + min(limit, max(-limit, turn * (1 - exp(-dt * 5))))
            }
        }
        last = (track.id, now, s, yaw)
        // Looking slightly over one shoulder reveals the frame and cranks.
        yaw += 0.12
        let ahead = SIMD2(sin(yaw) * Frame.lead, cos(yaw) * Frame.lead)
        let center = local.unproject(ahead, elevation: point.elevation)
        let heading = (yaw * 180 / .pi).remainder(dividingBy: 360)
        return Frame(center: center, heading: (heading + 360).truncatingRemainder(dividingBy: 360),
                     riderYaw: Float((bearing - yaw).remainder(dividingBy: 2 * .pi)))
    }
}
