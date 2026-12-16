import Foundation

/// Only keep the fields used by the picker. Fetch GPS samples for one selection.
struct StravaRides: Sendable {
    struct Ride: Decodable, Identifiable, Sendable {
        let id: Int64
        let name: String
        let distance: Double
        let start_date_local: String
        let sport_type: String?
        let type: String?
        let manual: Bool?
        let trainer: Bool?
        let start_latlng: [Double]?
        let map: MapSummary?

        struct MapSummary: Decodable, Sendable { let summary_polyline: String? }

        var eligible: Bool {
            let cycling = ["Ride", "GravelRide", "MountainBikeRide", "EBikeRide", "EMountainBikeRide", "Handcycle", "Velomobile"]
            return id > 0 && cycling.contains(sport_type ?? type ?? "") && manual != true && trainer != true
                && (20...500_000).contains(distance)
                && (start_latlng?.count == 2 || map?.summary_polyline?.isEmpty == false)
        }
    }

    struct Page {
        let rides: [Ride]
        let hasMore: Bool
    }

    enum Failure: LocalizedError {
        case access, unavailable, rateLimit, missingGPS, invalid

        var errorDescription: String? {
            switch self {
            case .access: "Reconnect to Strava and allow access to your activities."
            case .unavailable: "Couldn’t load your rides from Strava. Try again later."
            case .rateLimit: "Strava’s request limit was reached. Try again later."
            case .missingGPS: "This ride has no accessible GPS track. Choose another ride."
            case .invalid: "Couldn’t read this data from Strava."
            }
        }
    }

    private let session: URLSession
    private static let endpoint = URL(string: "https://www.strava.com/api/v3/")!
    private static let pageSize = 50

    private static let privateSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config)
    }()

    init(session: URLSession = Self.privateSession) { self.session = session }

    func list(page: Int, token: String) async throws -> Page {
        guard page > 0 else { throw Failure.invalid }
        let url = Self.endpoint.appendingPathComponent("athlete/activities").appending(queryItems: [
            .init(name: "page", value: String(page)), .init(name: "per_page", value: String(Self.pageSize))
        ])
        let activities: [Ride] = try await get(url, token: token)
        return Page(rides: activities.filter(\.eligible), hasMore: !activities.isEmpty)
    }

    private struct Stream<T: Decodable>: Decodable { let data: [T] }
    private struct Streams: Decodable {
        let latlng: Stream<[Double]>?
        let altitude: Stream<Double?>?
    }

    func track(_ ride: Ride, token: String) async throws -> RealTrack {
        guard ride.eligible else { throw Failure.missingGPS }
        let url = Self.endpoint.appendingPathComponent("activities/\(ride.id)/streams").appending(queryItems: [
            .init(name: "keys", value: "latlng,altitude"), .init(name: "key_by_type", value: "true")
        ])
        let streams: Streams = try await get(url, token: token)
        guard let points = streams.latlng?.data, points.count >= 2 else { throw Failure.missingGPS }
        let heights = streams.altitude?.data
        guard points.count <= 250_000, heights == nil || points.count == heights?.count else { throw Failure.invalid }
        let fixes = try points.enumerated().map { index, point in
            guard point.count == 2 else { throw Failure.invalid }
            return TrackFix(latitude: point[0], longitude: point[1], height: heights?[index])
        }
        try Task.checkCancellation()
        let line = try TrackLine(fixes)
        let note = line.heightAnchors.count < 2 ? "Strava · Flat course" :
            (line.missing ? "Strava elevation · Gaps interpolated" : "Strava elevation")
        return try line.makeTrack(name: ride.name, heights: line.heightAnchors, note: note)
    }

    private func get<T: Decodable>(_ url: URL, token: String) async throws -> T {
        let request = try StravaRequest.authorized(url, token: token)
        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request, delegate: StravaRequest.NoRedirect())
        } catch {
            try Task.checkCancellation()
            throw Failure.unavailable
        }
        try Task.checkCancellation()
        guard let http = result.1 as? HTTPURLResponse else { throw Failure.invalid }
        switch http.statusCode {
        case 200: break
        case 401, 403: throw Failure.access
        case 404: throw Failure.missingGPS
        case 429: throw Failure.rateLimit
        default: throw Failure.unavailable
        }
        guard result.0.count <= 32 * 1024 * 1024,
              let value = try? JSONDecoder().decode(T.self, from: result.0) else { throw Failure.invalid }
        return value
    }
}
