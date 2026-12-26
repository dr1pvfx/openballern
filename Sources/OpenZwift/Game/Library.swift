import Foundation

struct Library: Codable {
    var riders: [Rider]
    var active: UUID
    var workouts: [Workout] = []
    // Catalog bookmarks belong to one local rider. Builder workouts stay separate.
    private var savedWorkoutsByRider: [String: Set<UUID>]?
    var savedWorkoutIDs: Set<UUID> {
        get { savedWorkoutsByRider?[active.uuidString] ?? [] }
        set {
            if savedWorkoutsByRider == nil { savedWorkoutsByRider = [:] }
            savedWorkoutsByRider?[active.uuidString] = newValue
        }
    }
    private var workoutLinks: [String: WorkoutLink]?
    var workoutLink: WorkoutLink? {
        get { workoutLinks?[active.uuidString] }
        set {
            if workoutLinks == nil { workoutLinks = [:] }
            workoutLinks?[active.uuidString] = newValue
        }
    }
    var history: [RideSummary] = []
    private var ghosts: [String: LapGhost]?
    var ghost: LapGhost? { ghost(for: .azure) }
    private func key(_ rider: UUID, _ world: RideWorld) -> String {
        world == .azure ? rider.uuidString : rider.uuidString + "/" + world.rawValue
    }
    func ghost(for world: RideWorld) -> LapGhost? {
        guard let ghost = ghosts?[key(active,world)], ghost.length == world.length else { return nil }
        return ghost
    }
    var rider: Rider { riders.first(where: { $0.id == active }) ?? riders[0] }

    init() {
        let rider = Rider()
        riders = [rider]
        active = rider.id
    }

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenZwift", isDirectory: true)
    }
    static var location: URL { folder.appendingPathComponent("library.json") }
    static func csvURL(_ summary: RideSummary) -> URL {
        folder.appendingPathComponent(summary.id.uuidString + ".csv")
    }

    static func load() throws -> Library {
        guard FileManager.default.fileExists(atPath: location.path) else { return Library() }
        var library = try JSONDecoder().decode(Library.self, from: Data(contentsOf: location))
        guard !library.riders.isEmpty, library.riders.allSatisfy(\.valid),
              library.workouts.allSatisfy(\.valid) else { throw CocoaError(.fileReadCorruptFile) }
        // Older local activities have their samples in CSV only. Derive
        // records in memory and leave the original files untouched.
        library.restoreRecords { try? Self.decodeCSV(String(contentsOf: Self.csvURL($0), encoding: .utf8)) }
        return library
    }

    mutating func restoreRecords(points: (RideSummary) -> [RidePoint]?) {
        let now = Date()
        for i in history.indices {
            let item = history[i]
            guard item.analytics == nil, item.isEligible(for: item.riderID, now: now),
                  let data = points(item), data.count == item.duration, data.last?.second == item.duration,
                  data.allSatisfy({ (0...4000).contains($0.watts) && $0.distance.isFinite && $0.distance >= 0 })
            else { continue }
            history[i].analytics = RideAnalytics(points: data, world: item.world, routeOffset: item.routeOffset ?? 0,
                                                 routeLength: item.routeLength)
            keepBestLap(item, points: data)
        }
    }

    private mutating func keepBestLap(_ item: RideSummary, points: [RidePoint]) {
        guard item.routeID == nil, (item.mode ?? item.title) == Mode.free.rawValue,
              item.isEligible(for: item.riderID, now: Date()),
              item.assisted != true,
              let lap = LapGhost(points: points, world: item.world, routeOffset: item.routeOffset ?? 0) else { return }
        let key = key(item.riderID,item.world)
        guard lap.time < (ghosts?[key]?.time ?? .infinity) else { return }
        if ghosts == nil { ghosts = [:] }
        ghosts?[key] = lap
    }

    mutating func appendRide(_ item: RideSummary, points: [RidePoint]) {
        history.insert(item, at: 0)
        keepBestLap(item, points: points)
    }

    func save() throws { try save(in: Self.folder) }

    private func save(in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: directory.appendingPathComponent("library.json"), options: .atomic)
    }

    mutating func record(_ summary: RideSummary, points: [RidePoint], track: RealTrack? = nil, roam: RoamTrace? = nil,
                         in directory: URL = Library.folder) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var csv = "time_s,power_W,cadence_rpm,heart_rate_bpm,distance_m,speed_kph,grade_percent,gear,target_W\n"
        for point in points {
            func optional(_ n: Int?) -> String { n.map(String.init) ?? "" }
            csv += "\(point.second),\(point.watts),\(optional(point.cadence)),\(optional(point.heart)),"
            csv += String(format: "%.2f,%.2f,%.2f,", point.distance, point.speed * 3.6, point.grade)
            csv += "\(optional(point.gear)),\(optional(point.erg))\n"
        }
        let files = ActivityFiles(directory: directory, loadTrack: RealTrack.load(id:))
        // Keep the map-free FIT exactly as recorded, even if mapped export fails.
        // Publish history only after its files have been written.
        try files.write(summary, points: points, track: nil, kind: .virtual)
        if summary.exportKind == .realLife {
            try files.write(summary, points: points, track: track, kind: .realLife, roam: roam)
        }
        let csvURL = directory.appendingPathComponent(summary.id.uuidString + ".csv")
        try csv.write(to: csvURL, atomically: true, encoding: .utf8)
        var next = self
        if let index = next.history.firstIndex(where: { $0.id == summary.id }) {
            next.history[index] = summary
            next.keepBestLap(summary, points: points)
        } else {
            next.appendRide(summary, points: points)
        }
        try next.save(in: directory)
        self = next
    }

    func archivedFiles(_ summary: RideSummary, in directory: URL) -> [URL]? {
        guard history.contains(where: { $0.id == summary.id && $0.duration == summary.duration }) else { return nil }
        let files = ActivityFiles(directory: directory, loadTrack: { _ in nil })
        let csv = directory.appendingPathComponent(summary.id.uuidString + ".csv")
        guard let attrs = try? csv.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              attrs.isRegularFile == true, (attrs.fileSize ?? 0) > 0 else { return nil }
        var fits = [files.url(for: summary, kind: .virtual)]
        if summary.exportKind == .realLife {
            let mapped = files.url(for: summary, kind: .realLife)
            // Older built-in course saves have only the CSV and map-free FIT.
            // Their map can be rebuilt, so don't reopen a completed ride.
            if summary.mappedCourse == nil || FileManager.default.fileExists(atPath: mapped.path) {
                fits.append(mapped)
            }
        }
        guard fits.allSatisfy({
            guard let bytes = try? Data(contentsOf: $0) else { return false }
            return ActivityFIT.complete(bytes)
        }) else { return nil }
        return [directory.appendingPathComponent("library.json"), csv] + fits
    }
}

extension Library {
    static func fitURL(_ ride: RideSummary) -> URL {
        ActivityFiles.local.url(for:ride,kind:ride.exportKind)
    }

    static func exportFIT(_ ride: RideSummary, kind: RideExportKind? = nil) throws -> URL {
        try ActivityFiles.local.export(ride,kind:kind ?? ride.exportKind)
    }

    static func decodeCSV(_ csv: String) throws -> [RidePoint] {
        try csv.split(whereSeparator: \.isNewline).dropFirst().map { row in
            let fields = row.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count == 9, let t = Int(fields[0]), let w = Int(fields[1]),
                  let d = Double(fields[4]), let s = Double(fields[5]), let g = Double(fields[6]),
                  t > 0, w >= 0, d.isFinite, s.isFinite, g.isFinite else { throw CocoaError(.fileReadCorruptFile) }
            return RidePoint(second: t, watts: w, cadence: Int(fields[2]), heart: Int(fields[3]),
                             distance: d, speed: s / 3.6, grade: g, gear: Int(fields[7]), erg: Int(fields[8]))
        }
    }
}
