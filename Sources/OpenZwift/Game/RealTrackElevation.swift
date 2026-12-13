import Foundation

extension TrackLine {
    /// Copernicus GLO-90 via https://open-meteo.com/en/docs/elevation-api
    /// The provider sees only sparse coordinates, in batches of at most 80.
    func elevations(online: Bool, fetch: ([GeoPoint]) async throws -> [Double] = TrackLine.fetchHeights)
        async throws -> (values: [TrackHeight], note: String) {
        guard missing else { return (heightAnchors, "GPX elevation") }
        let fallback = heightAnchors.isEmpty ? "No elevation · Flat course" :
            heightAnchors.count == 1 ? "One elevation fix · Flat course" : "GPX elevation · Gaps interpolated"
        guard online else { return (heightAnchors, fallback) }

        let steps = min(479, Int(ceil(length / 90)))
        var requests = [GeoPoint](), distances = [Double](), j = 0
        for i in 0...steps {
            let index = Int((Double(i * (path.count - 1)) / Double(steps)).rounded())
            let d = Double(index) * spacing
            while j + 1 < heightAnchors.count && heightAnchors[j+1].at <= d { j += 1 }
            // Prefer a supplied reading within half a DEM cell, including
            // when only a few isolated trackpoints omit their elevation.
            if !heightAnchors.isEmpty && abs(heightAnchors[j].at - d) < 45 { continue }
            if j + 1 < heightAnchors.count && abs(heightAnchors[j+1].at - d) < 45 { continue }
            distances.append(d)
            requests.append(map.unproject(path[index], elevation: 0))
        }
        guard !requests.isEmpty else { return (heightAnchors, fallback) }
        do {
            try Task.checkCancellation()
            let heights = try await fetch(requests)
            try Task.checkCancellation()
            guard heights.count == requests.count, heights.allSatisfy({ (-500...9000).contains($0) })
            else { throw RealTrackError.format }
            let extra = zip(distances, heights).map { TrackHeight(at: $0.0, height: $0.1) }
            let merged = (heightAnchors + extra).sorted { $0.at < $1.at }
            return (merged, "Open-Meteo · Copernicus GLO-90")
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            return (heightAnchors, fallback + " · DEM unavailable")
        }
    }

    static func fetchHeights(_ points: [GeoPoint]) async throws -> [Double] {
        struct Response: Decodable { let elevation: [Double] }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var result = [Double]()
        let locale = Locale(identifier: "en_US_POSIX")
        for start in stride(from: 0, to: points.count, by: 80) {
            try Task.checkCancellation()
            let group = points[start..<min(start + 80, points.count)]
            func csv(_ key: KeyPath<GeoPoint, Double>) -> String {
                group.map { String(format: "%.5f", locale: locale, $0[keyPath: key]) }.joined(separator: ",")
            }
            var url = URLComponents()
            url.scheme = "https"
            url.host = "api.open-meteo.com"
            url.path = "/v1/elevation"
            url.queryItems = [URLQueryItem(name: "latitude", value: csv(\.latitude)),
                              URLQueryItem(name: "longitude", value: csv(\.longitude))]
            guard let endpoint = url.url else { throw URLError(.badURL) }
            let (bytes, response) = try await session.bytes(from: endpoint)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 16_384 else { throw URLError(.dataLengthExceedsMaximum) }
                data.append(byte)
            }
            let heights = try JSONDecoder().decode(Response.self, from: data).elevation
            guard heights.count == group.count else { throw URLError(.cannotDecodeContentData) }
            result += heights
        }
        return result
    }
}
