import Foundation

/// Private account data travels over authenticated HTTP and never enters a
/// room's telemetry. Each upload has an explicit, narrow wire representation.
struct CompanionProfile: Codable, Equatable {
    let name: String
    let weight: Double
    let height, ftp, weeklyMinutes: Int
    let trafficEnabled, hornMuted: Bool
    let preferredWorld: String
    // Older website profiles leave the rider's calibration and ghost untouched.
    let speedSettings: SpeedSettings?
    let showGhost: Bool?

    init(_ rider: Rider) {
        name = rider.name
        weight = rider.weight
        height = (rider.bodyProfile ?? BodyProfile()).height
        ftp = rider.ftp
        weeklyMinutes = rider.weeklyMinutes ?? 90
        trafficEnabled = rider.trafficEnabled == true
        hornMuted = rider.hornMuted == true
        speedSettings = rider.speedSettings ?? SpeedSettings()
        showGhost = rider.showGhost == true
        // Never reveal a local GPX identifier as a profile preference.
        let world = rider.preferredWorld ?? .azure
        preferredWorld = world.track == nil ? world.rawValue : RideWorld.azure.rawValue
    }

    var description: String {
        "\(name) · \(height) cm · \(weight.formatted()) kg · \(ftp) W · \(weeklyMinutes) min/week"
    }

    func apply(to rider: inout Rider) throws {
        guard let world = RideWorld.allCases.first(where: { $0.rawValue == preferredWorld }),
              (5...10080).contains(weeklyMinutes), !name.contains("@"),
              name.rangeOfCharacter(from: .controlCharacters) == nil else { throw OnlineError.badResponse }
        var body = rider.bodyProfile ?? BodyProfile()
        body.height = height
        rider.name = name
        rider.weight = weight
        rider.bodyProfile = body
        rider.ftp = ftp
        rider.weeklyMinutes = weeklyMinutes
        rider.trafficEnabled = trafficEnabled
        rider.hornMuted = hornMuted
        rider.preferredWorld = world
        if let speedSettings { rider.speedSettings = speedSettings }
        if let showGhost { rider.showGhost = showGhost }
        guard rider.valid else { throw OnlineError.badResponse }
    }
}

struct CompanionPlan: Decodable, Identifiable {
    struct Session: Decodable {
        let startsAt: Date
        let workoutID: UUID
        let world: String
    }
    let id: UUID
    let name: String
    let sessions: [Session]
}

struct CompanionRoute: Decodable, Identifiable {
    let id, name: String
    let distance: Double
    let ascent: Int

    var valid: Bool {
        id.utf8.count == 32 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        && (1...80).contains(name.count) && (20...500_000).contains(distance) && ascent >= 0
    }
}

struct CompanionLibrary: Decodable {
    struct SavedRide: Decodable { let id: UUID }
    let profile: CompanionProfile?
    let garage: [String:String]?
    let workouts: [Workout]
    let plans: [CompanionPlan]
    let routes: [CompanionRoute]
    let rides: [SavedRide]
    let versions: [String:String]

    var valid: Bool {
        guard Self.validWorkouts(workouts), plans.count <= 100, routes.count <= 100, rides.count <= 1000,
              Set(plans.map(\.id)).count == plans.count,
              Set(routes.map(\.id)).count == routes.count, routes.allSatisfy(\.valid) else { return false }
        let ids = Set(workouts.map(\.id))
        let worlds = Set(RideWorld.allCases.map(\.rawValue) + routes.map { "gpx-" + $0.id })
        return plans.allSatisfy { plan in
            (1...60).contains(plan.name.count) && (1...100).contains(plan.sessions.count) &&
            plan.sessions.allSatisfy { ids.contains($0.workoutID) && worlds.contains($0.world)
                && (0...253402300799).contains($0.startsAt.timeIntervalSince1970) }
        }
    }

    static func validWorkouts(_ workouts: [Workout]) -> Bool {
        workouts.count <= 100 && Set(workouts.map(\.id)).count == workouts.count &&
            workouts.allSatisfy { $0.valid && Set($0.blocks.map(\.id)).count == $0.blocks.count }
    }

    func version(for key: String) -> String? {
        versions.first { $0.key.lowercased() == key.lowercased() }?.value
    }

    func setup(for current: Rider, level: Int, profile useProfile: Bool, garage useGarage: Bool) throws -> Rider {
        var next = current
        if useProfile { try profile?.apply(to: &next) }
        if useGarage, let garage {
            let kit = try DesignCatalog.applying(garage, to: .standard)
            guard kit.isUnlocked(at: level) else {
                throw OnlineError.message("That kit requires level \(kit.requiredLevel). Choose unlocked Originals on the website.")
            }
            next.kit = kit
        }
        return next
    }
}

struct CompanionRide: Encodable {
    let id: UUID
    let date: Int64
    let title: String
    let duration: Int
    let distance, ascent: Double
    let average, peak, kilojoules: Int
    let input, mode, courseName: String
    let trafficReports: Int
    let csv: String?
    let fit: Data?

    init(_ ride: RideSummary, csv: String?, fit: Data?) throws {
        guard (csv?.utf8.count ?? 0) + (fit?.count ?? 0) <= 8 * 1024 * 1024 else {
            throw OnlineError.message("Exports exceed 8 MiB. Send the summary alone.")
        }
        id = ride.id
        date = Int64(ride.date.timeIntervalSince1970)
        title = ride.title
        duration = ride.duration
        distance = ride.distance
        ascent = ride.ascent
        average = ride.average
        peak = ride.peak
        kilojoules = ride.kilojoules
        input = ride.input
        mode = ride.mode ?? ""
        courseName = ride.courseName
        trafficReports = ride.trafficReports ?? 0
        self.csv = csv
        self.fit = fit
    }

    static func export(_ ride: RideSummary, withFiles: Bool) throws -> Self {
        guard withFiles else { return try Self(ride, csv:nil, fit:nil) }
        do {
            let csv = try String(contentsOf: Library.csvURL(ride), encoding: .utf8)
            let fit = try Data(contentsOf: Library.exportFIT(ride))
            return try Self(ride, csv: csv, fit: fit)
        } catch let error as OnlineError {
            throw error
        } catch {
            throw OnlineError.message("Couldn’t load both FIT and CSV. Check the export in History or send only the summary.")
        }
    }
}

struct CompanionClient {
    let server: OnlineServer
    let session: URLSession
    let token: String

    private struct Failure: Decodable { let error: String }

    private func send(_ path: String, data: Data? = nil, revision: String? = nil) async throws -> Data {
        try Task.checkCancellation()
        let query = revision.map { [URLQueryItem(name:"version", value:$0)] } ?? []
        var request = server.request("/v1/companion" + path, token:token, query:query)
        if path != "/bookmarks" { request.timeoutInterval = 90 }
        if let data {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField:"Content-Type")
            request.httpBody = data
        }
        let (body, response) = try await session.data(for:request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, body.count <= 24 * 1024 * 1024 else { throw OnlineError.badResponse }
        switch http.statusCode {
        case 200...299: return body
        case 401: throw OnlineError.expired
        case 404 where path == "/bookmarks": throw OnlineError.message("This server doesn’t support My Workouts sync yet.")
        case 404 where path.isEmpty: throw OnlineError.message("This server doesn’t support Companion yet.")
        case 429: throw OnlineError.message("Too many requests. Wait a minute and try again.")
        case 500...599: throw OnlineError.message("The server is busy. Try again shortly.")
        default:
            if let message = try? JSONDecoder().decode(Failure.self, from: body).error,
               (1...180).contains(message.count), message.rangeOfCharacter(from: .controlCharacters) == nil {
                throw OnlineError.message(message)
            }
            throw OnlineError.badResponse
        }
    }

    func bookmarks(accountID: String, add: Set<UUID>, remove: Set<UUID>) async throws -> Set<UUID> {
        struct Changes: Encodable {
            let accountID: String
            let add, remove: Set<UUID>
        }
        struct Snapshot: Decodable {
            let accountID: String
            let ids: Set<UUID>
        }
        let body = add.isEmpty && remove.isEmpty ? nil :
            try JSONEncoder().encode(Changes(accountID: accountID, add: add, remove: remove))
        let data = try await send("/bookmarks", data: body)
        guard let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              snapshot.accountID == accountID, snapshot.ids.count <= 1000,
              add.isSubset(of: snapshot.ids), remove.isDisjoint(with: snapshot.ids)
        else { throw OnlineError.badResponse }
        return snapshot.ids
    }

    func fetch() async throws -> CompanionLibrary {
        let data = try await send("")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let library = try? decoder.decode(CompanionLibrary.self, from:data), library.valid else {
            throw OnlineError.badResponse
        }
        return library
    }

    // Opening the workout picker doesn't depend on a supported course or
    // profile in the rest of the account index.
    func fetchWorkouts() async throws -> [Workout] {
        struct Index: Decodable { let workouts: [Workout] }
        let data = try await send("")
        let workouts = try JSONDecoder().decode(Index.self, from: data).workouts
        guard CompanionLibrary.validWorkouts(workouts) else { throw OnlineError.badResponse }
        return workouts
    }

    func track(_ route: CompanionRoute) async throws -> RealTrack {
        guard route.valid else { throw OnlineError.badResponse }
        if let local = RealTrack.load(id:route.id) { return local }
        struct Download: Decodable { let id, gpx: String }
        let data = try await send("/routes/" + route.id)
        let file = try JSONDecoder().decode(Download.self, from:data)
        guard file.id == route.id else { throw OnlineError.badResponse }
        let track = try await RealTrack.parse(Data(file.gpx.utf8), name:route.name, online:false)
        guard track.id == route.id else { throw OnlineError.message("This GPX doesn’t match the selected route.") }
        return track
    }

    private func upload<T: Encodable>(_ item: T, to kind: String, revision: String? = nil) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        _ = try await send("/" + kind, data: encoder.encode(item), revision:revision)
    }

    func saveProfile(_ rider: Rider, library: CompanionLibrary) async throws {
        try await upload(CompanionProfile(rider), to:"profile", revision:library.version(for:"profile"))
    }

    func saveKit(_ kit: RiderKit, library: CompanionLibrary) async throws {
        try await upload(DesignCatalog.values(kit), to:"garage", revision:library.version(for:"garage"))
    }

    func saveWorkout(_ workout: Workout, library: CompanionLibrary? = nil) async throws {
        try await upload(workout, to:"workouts", revision:library?.version(for:"workouts/" + workout.id.uuidString))
    }

    func saveRide(_ ride: RideSummary, withFiles: Bool) async throws {
        try await upload(CompanionRide.export(ride, withFiles:withFiles), to:"rides")
    }
}
