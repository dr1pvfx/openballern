import Foundation

enum RideExportKind: String, Codable, Sendable {
    case virtual, realLife
    var label: String { self == .realLife ? "Virtual Ride with map" : "Virtual Ride" }
}

extension RideSummary {
    // Never use the default world for old summaries with no recorded course.
    var mappedCourse: RideWorld? {
        guard routeID == nil, freeRoam != true, distance > 0, course?.track == nil else { return nil }
        return course
    }

    // A stationary recording has no travelled section to put on a map.
    var exportKind: RideExportKind { (routeID != nil && distance > 0) || mappedCourse != nil ? .realLife : .virtual }
}

/// The legacy UUID.fit is always coordinate-free, even for an old GPX ride.
/// Keep that namespace separate so switching off the map can never select
/// a cached GPS file. A new mapped FIT survives removal of the source GPX.
struct ActivityFiles {
    let directory: URL
    let loadTrack: (String) -> RealTrack?
    static let local = ActivityFiles(directory:Library.folder, loadTrack:RealTrack.load(id:))

    enum Failure: LocalizedError {
        case missingTrack, mismatchedTrack, missingTrace
        var errorDescription: String? {
            switch self {
            case .missingTrace: return "The recorded free-roam map is unavailable. Choose the map-free export."
            case .missingTrack: return "Reimport the original GPX in the same direction, or choose the map-free export."
            case .mismatchedTrack: return "The recorded distances don’t match this route. Choose the map-free export."
            }
        }
    }

    func url(for ride: RideSummary, kind: RideExportKind) -> URL {
        let suffix = kind == .realLife ? "-Real-Life.fit" : ".fit"
        return directory.appendingPathComponent(ride.id.uuidString + suffix)
    }

    /// Recording passes the exact in-memory road, even if a different GPX
    /// has since been imported under the same name.
    @discardableResult
    func write(_ ride: RideSummary, points: [RidePoint], track: RealTrack?, kind: RideExportKind,
               roam: RoamTrace? = nil) throws -> URL {
        let route: RealTrack?
        switch kind {
        case .virtual: route = nil
        case .realLife where ride.mappedCourse != nil:
            guard track == nil, roam == nil else { throw Failure.mismatchedTrack }
            route = nil
        case .realLife where ride.freeRoam == true:
            guard let roam else { throw Failure.missingTrace }
            guard roam.trackID == ride.routeID, track == nil || track?.id == roam.trackID else { throw Failure.mismatchedTrack }
            route = nil
        case .realLife:
            guard let id = ride.routeID, let selected = track ?? loadTrack(id) else { throw Failure.missingTrack }
            guard selected.id == id else { throw Failure.mismatchedTrack }
            route = selected
        }
        let data = ActivityFIT.encode(summary: ride, points: points, track: route,
                                      roam: kind == .realLife ? roam : nil, includeCourseMap: kind == .realLife)
        guard !data.isEmpty else {
            if kind == .realLife { throw Failure.mismatchedTrack }
            throw CocoaError(.fileReadCorruptFile)
        }
        let file = url(for:ride,kind:kind)
        try data.write(to:file,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
        return file
    }

    /// Keep a rider-facing copy separate from the archive so it can be moved
    /// or deleted after uploading. Never replace a previous download.
    func downloadFIT(_ ride: RideSummary, to folder: URL, kind: RideExportKind) throws -> URL {
        let source = try export(ride, kind: kind)
        guard try ActivityFIT.complete(Data(contentsOf: source)) else { throw CocoaError(.fileReadCorruptFile) }
        let stamp = ride.date.formatted(.iso8601.timeSeparator(.omitted).timeZoneSeparator(.omitted))
        let name = "openballern-\(stamp)" + (kind == .realLife ? "-map" : "")
        var destination = folder.appendingPathComponent(name + ".fit")
        var count = 1
        while FileManager.default.fileExists(atPath: destination.path) {
            count += 1
            destination = folder.appendingPathComponent("\(name) (\(count)).fit")
        }
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }

    func uploadData(_ ride: RideSummary, kind: RideExportKind) throws -> Data {
        let data = try Data(contentsOf: export(ride, kind: kind))
        guard ActivityFIT.complete(data) else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }

    func export(_ ride: RideSummary, kind: RideExportKind) throws -> URL {
        guard kind == .virtual || ride.exportKind == .realLife else { throw Failure.missingTrack }
        let file = url(for:ride,kind:kind)
        if FileManager.default.fileExists(atPath:file.path) {
            // Before fractional durations were saved, mapped rides were
            // tagged as road cycling. Keep the original archive intact.
            if kind == .realLife, ride.fitDuration == nil,
               let corrected = try ActivityFIT.virtualMapCopy(Data(contentsOf: file)) {
                let copy = directory.appendingPathComponent(ride.id.uuidString + "-Virtual-Map.fit")
                try corrected.write(to: copy, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
                return copy
            }
            return file
        }
        // Recreate older activity files on demand from the original ride's
        // samples and route ID, never the active profile's current track.
        let csv = directory.appendingPathComponent(ride.id.uuidString + ".csv")
        let points = try Library.decodeCSV(String(contentsOf:csv,encoding:.utf8))
        return try write(ride,points:points,track:nil,kind:kind)
    }
}
