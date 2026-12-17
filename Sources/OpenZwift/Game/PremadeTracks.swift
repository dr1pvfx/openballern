import Foundation

extension RealTrack {
    /// Premade courses live in the app bundle, separate from the rider's
    /// deletable library. The source GPX files already contain every height.
    static func premade() -> [RealTrack] {
        rsveRoutes() + cityRoutes()
    }

    static func rsveRoutes() -> [RealTrack] { PremadeCourse.rsve.compactMap { $0.track() } }
    static func cityRoutes() -> [RealTrack] { PremadeCourse.cities.compactMap { $0.track() } }

    static func premade(id: String) -> RealTrack? {
        for track in premade() {
            if track.id == id { return track }
            if track.reverseID == id { return try? track.reversed() }
            if !track.isLoop {
                if returnID(for: track.id) == id { return track.rideRoute() }
                if returnID(for: track.reverseID) == id { return try? track.reversed().rideRoute() }
            }
        }
        return nil
    }

    func covers(_ route: RealTrack) -> Bool { id == route.sourceRoute.id || reverseID == route.sourceRoute.id }
}

private struct PremadeCourse {
    let file, name, note: String

    static let rsve: [PremadeCourse] = [
        .init(file: "Nikolausfahrt", name: "Nikolausfahrt", note: "Recorded section · Mapzen elevation"),
        .init(file: "Hausrunde", name: "Norden Hausrunde", note: "Club plan · GPX elevation"),
        .init(file: "Deichrundfahrt", name: "Deichrundfahrt", note: "Club plan · GPX elevation"),
        .init(file: "Sonntagsrunde50", name: "Sonntagsrunde · 50 km", note: "Recorded · Mapzen elevation"),
        .init(file: "Sonntagsrunde100", name: "Sonntagsrunde · 100 km", note: "Recorded · Mapzen elevation")
    ]

    static let cities: [PremadeCourse] = [
        .init(file: "Hamburg", name: "Hamburg · Außenalster", note: "City loop · GPX elevation")
    ]

    // Keep only successful loads. A cancelled GPX parse must not hide a
    // bundled route for the rest of the session.
    private static let cache = NSCache<NSString, RealTrack>()

    func track() -> RealTrack? {
        let key = file as NSString
        if let track = Self.cache.object(forKey: key) { return track }
        let url = RealResources.url(file + ".gpx", in: file == "Hamburg" ? nil : "RSVE/Tracks")
        guard let data = try? Data(contentsOf: url),
              let segment = try? GPXReader.read(data), !segment.partial,
              let line = try? TrackLine(segment.points), !line.missing,
              let track = try? line.makeTrack(name: name, heights: line.heightAnchors,
                                              note: file == "Hamburg" ? note : "RSVE · " + note)
        else { return nil }
        Self.cache.setObject(track, forKey: key)
        return track
    }
}
