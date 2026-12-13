import Foundation

enum RealMapAngle: String, CaseIterable {
    case follow = "Follow", panorama = "Panorama", close = "Close", north = "North up"

    fileprivate var shot: (distance: Double, pitch: Double) {
        switch self {
        case .follow: return (380, 65)
        case .panorama: return (720, 55)
        case .close: return (135, 67)
        case .north: return (480, 20)
        }
    }
}

/// Only orientation is filtered. The map follows the actual position even
/// through a hairpin, a GPX restart or a change in free-roam steering.
struct RealMapCamera {
    struct Frame: Equatable {
        let center: GeoPoint
        let distance, pitch, heading: Double
    }

    private var last: (trackID: String, angle: RealMapAngle, time: TimeInterval, distance: Double, yaw: Double)?

    mutating func update(ride: Ride, angle: RealMapAngle, now: TimeInterval) -> Frame? {
        guard let track = ride.world.track, let point = ride.location, now.isFinite else {
            last = nil
            return nil
        }
        let shot = angle.shot
        if angle == .north {
            last = nil
            return Frame(center: point, distance: shot.distance, pitch: shot.pitch, heading: 0)
        }

        // Measure the bearing in a local east/north frame. This also handles
        // long tracks and crossings of ±180° without averaging longitudes.
        let local = TrackMap(latitude: point.latitude, longitude: point.longitude)
        let s = ride.routeDistance
        var yaw = ride.heading
        if ride.roam == nil {
            let a = track.coordinate(at: s - 8), b = track.coordinate(at: s + 16)
            let v = local.project(b.latitude, b.longitude) - local.project(a.latitude, a.longitude)
            if hypot(v.x, v.y) > 1 { yaw = atan2(v.x, v.y) }
        }
        if let last, last.trackID == track.id, last.angle == angle, (0...50).contains(s - last.distance) {
            let dt = now - last.time
            let turn = (yaw - last.yaw).remainder(dividingBy: 2 * .pi)
            if (0...0.75).contains(dt), abs(turn) > 0.0001 {
                let limit = dt * 2.2
                yaw = last.yaw + min(limit, max(-limit, turn * (1 - exp(-dt * 5))))
            }
        }
        last = (track.id, angle, now, s, yaw)
        // Aim a little ahead along the camera axis to leave room for the road.
        let ahead = SIMD2(sin(yaw), cos(yaw)) * (shot.distance * 0.13)
        let center = local.unproject(ahead, elevation: point.elevation)
        let heading = (yaw * 180 / .pi).remainder(dividingBy: 360)
        return Frame(center: center, distance: shot.distance, pitch: shot.pitch,
                     heading: (heading + 360).truncatingRemainder(dividingBy: 360))
    }
}
