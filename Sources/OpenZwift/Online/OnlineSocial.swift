import Foundation

struct OnlineSocial: Decodable, Equatable {
    let username: String
    let friends: [OnlineFriend]
    let rides: [ScheduledRide]

    var valid: Bool {
        SocialFields.username(username) && friends.allSatisfy(\.valid) && rides.allSatisfy(\.valid) &&
        Set(friends.map(\.id)).count == friends.count && Set(rides.map(\.id)).count == rides.count
    }
}

struct OnlineFriend: Decodable, Equatable, Identifiable {
    let username, name, status: String
    let live: Bool
    var liveWorld: String?
    var liveDemo: Bool
    var liveDistance: Double?
    var liveBand, liveRoam, liveRoutePosition: Bool?
    var liveEvent: String?
    var id: String { username }
    var valid: Bool {
        SocialFields.username(username) && SocialFields.text(name, limit: 30) &&
        ["incoming", "outgoing", "friend"].contains(status) && (!live || status == "friend") &&
        (!live || SocialFields.world(liveWorld ?? "")) &&
        (liveWorld == nil || liveWorld == "" || SocialFields.world(liveWorld ?? "")) &&
        (liveDistance.map { (0...10_000_000).contains($0) } ?? true) &&
        (liveEvent.map { live && SocialFields.identifier($0) } ?? true) &&
        (liveRoam != true || liveRoutePosition != true) &&
        ((liveRoam != true && liveRoutePosition != true) ||
            (live && liveWorld?.hasPrefix("gpx-") == true && liveEvent == nil))
    }
}

struct ScheduledRide: Decodable, Equatable, Identifiable {
    let id, title, host, world, routeName: String
    let startsAt: Date
    let band: Bool
    let rsvp: String
    let guests: [RideGuest]
    var live: Bool

    var canJoin: Bool { canJoin(at: Date()) }
    func canJoin(at now: Date) -> Bool {
        (-900..<43_200).contains(now.timeIntervalSince(startsAt))
    }

    var valid: Bool {
        SocialFields.identifier(id) && SocialFields.username(host) && SocialFields.text(title, limit: 60) &&
        SocialFields.world(world) && (routeName.isEmpty || SocialFields.text(routeName, limit: 80)) &&
        (0...4_102_444_800).contains(startsAt.timeIntervalSince1970) &&
        SocialFields.responses.contains(rsvp) && guests.count <= 33 && guests.allSatisfy(\.valid) &&
        Set(guests.map(\.id)).count == guests.count
    }
}

struct RideGuest: Decodable, Equatable, Identifiable {
    let username, name, rsvp: String
    var id: String { username }
    var valid: Bool {
        SocialFields.username(username) && SocialFields.text(name, limit: 30) && SocialFields.responses.contains(rsvp)
    }
}

/// Auto-steering uses a local route. Friends can also join at a single
/// virtual point in free roam without downloading the other rider’s GPX.
struct RideJoin: Equatable {
    let world: RideWorld
    let room: String
    let band: Bool
    let distance: Double
    let demo: Bool
    var generation: UUID?
    // Two riders in free roam have independent projections and odometers.
    // Keep the host session ID solely to validate the confirmed destination.
    var hostWorldID: String?
    var originWorldID: String { hostWorldID ?? world.rawValue }

    static func resolve(_ raw: String, tracks: [RealTrack]?) throws -> RideWorld {
        if let stock = RideWorld.allCases.first(where: { $0.rawValue == raw }) { return stock }
        guard SocialFields.world(raw) else { throw OnlineError.badResponse }
        let id = String(raw.dropFirst(4))
        let track: RealTrack?
        if let tracks {
            track = tracks.first { $0.id == id } ?? tracks.first {
                !$0.isRoaming && !$0.isLoop && RealTrack.returnID(for: $0.id) == id
            }?.rideRoute()
        }
        else { track = RealTrack.load(id: id) }
        guard let track else {
            throw OnlineError.message("Import the same GPX in Real Life, with the same direction, before joining.")
        }
        return .real(track)
    }
}

private enum SocialFields {
    static let responses = ["host", "going", "pending", "declined"]
    static func username(_ raw: String) -> Bool {
        (3...24).contains(raw.utf8.count) && raw.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }
    }

    static func identifier(_ raw: String) -> Bool {
        (1...128).contains(raw.utf8.count) && raw.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    static func text(_ raw: String, limit: Int) -> Bool {
        (1...limit).contains(raw.unicodeScalars.count) && raw.rangeOfCharacter(from: .controlCharacters) == nil &&
        raw.rangeOfCharacter(from: .newlines) == nil
    }

    static func world(_ raw: String) -> Bool {
        if RideWorld.allCases.contains(where: { $0.rawValue == raw }) { return true }
        return raw.hasPrefix("gpx-") && (5...36).contains(raw.utf8.count) &&
            raw.utf8.dropFirst(4).allSatisfy { (97...102).contains($0) || (48...57).contains($0) }
    }
}

struct SocialClient {
    let server: OnlineServer
    let session: URLSession
    let token: String

    private struct Acknowledgement: Decodable { let ok: Bool }
    private struct Failure: Decodable { let error: String }
    private struct Destination: Decodable {
        let world, room: String
        let band, demo: Bool
        let distance: Double
        let roamLatitude, roamLongitude, roamBearing: Double?
        let routeLatitude, routeLongitude, routeBearing: Double?
    }

    private func send<T: Decodable>(_ path: String, body: Data? = nil) async throws -> T {
        try Task.checkCancellation()
        var request = server.request(path, token: token)
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, data.count <= 1_048_576 else { throw OnlineError.badResponse }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        switch http.statusCode {
        case 200...299:
            guard let value = try? decoder.decode(T.self, from: data) else { throw OnlineError.badResponse }
            return value
        case 401: throw OnlineError.expired
        case 404 where path == "/v1/social": throw OnlineError.message("Friends are unavailable on this server.")
        case 404 where path == "/v1/clubs" && body == nil:
            throw OnlineError.message("Clubs are unavailable on this server.")
        case 429: throw OnlineError.message("Too many requests. Wait a minute before trying again.")
        case 500...599: throw OnlineError.message("Server unavailable. Try again shortly.")
        default:
            if let issue = try? decoder.decode(Failure.self, from: data), SocialFields.text(issue.error, limit: 180) {
                throw OnlineError.message(issue.error)
            }
            throw OnlineError.badResponse
        }
    }

    func fetch() async throws -> OnlineSocial {
        let value: OnlineSocial = try await send("/v1/social")
        guard value.valid else { throw OnlineError.badResponse }
        return value
    }

    func clubs() async throws -> OnlineClubs {
        let result: OnlineClubs = try await send("/v1/clubs")
        guard result.clubs.count <= 32, result.invitations.count <= 128,
              Set(result.clubs.map(\.id)).count == result.clubs.count,
              Set(result.invitations.map(\.id)).count == result.invitations.count,
              result.clubs.allSatisfy({ validClub($0.id, $0.name, $0.owner) && (1...256).contains($0.memberCount) }),
              result.invitations.allSatisfy({ validClub($0.id, $0.name, $0.owner) })
        else { throw OnlineError.badResponse }
        return result
    }

    func club(_ id: String) async throws -> OnlineClubRoster {
        guard ClubInviteLink.validKey(id, bytes: 16) else { throw OnlineError.badResponse }
        let result: OnlineClubRoster = try await send("/v1/clubs/" + id)
        guard validClub(id, result.name, result.owner), (1...256).contains(result.members.count),
              Set(result.members.map(\.id)).count == result.members.count,
              result.members.contains(where: { $0.username == result.owner }),
              result.members.allSatisfy({ SocialFields.username($0.username) && SocialFields.text($0.name, limit: 30) })
        else { throw OnlineError.badResponse }
        return result
    }

    private func validClub(_ id: String, _ name: String, _ owner: String) -> Bool {
        ClubInviteLink.validKey(id, bytes: 16) && SocialFields.text(name, limit: 60) && SocialFields.username(owner)
    }

    func changeClub(_ change: ClubChange) async throws -> ClubChangeResult {
        let result: ClubChangeResult = try await send("/v1/clubs", body: JSONEncoder().encode(change))
        guard result.ok, result.id.map({ ClubInviteLink.validKey($0, bytes: 16) }) ?? true
        else { throw OnlineError.badResponse }
        return result
    }

    func joinClub(_ text: String) async throws -> ClubChangeResult {
        try await changeClub(ClubChange(action: .join, token: ClubInviteLink.token(from: text, server: server)))
    }

    func makeClubLink(_ id: String, singleUse: Bool) async throws -> URL {
        let result = try await changeClub(ClubChange(action: singleUse ? .email : .share, id: id))
        guard let token = result.token else { throw OnlineError.badResponse }
        return try ClubInviteLink.url(server: server, token: token)
    }

    private func username(_ input: String) throws -> String {
        let clean = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard SocialFields.username(clean) else {
            throw OnlineError.message("Enter the account username, using 3–24 letters, numbers or underscores.")
        }
        return clean
    }

    private func post(_ path: String, _ body: some Encodable) async throws {
        let result: Acknowledgement = try await send(path, body: JSONEncoder().encode(body))
        guard result.ok else { throw OnlineError.badResponse }
    }

    func friendship(_ action: String, user: String) async throws {
        try await post("/v1/friends", ["action": action, "username": try username(user)])
    }

    /// Only the route ID is automatic. A GPX title is optional and must be
    /// provided explicitly by the caller, even when the file has a name.
    struct Invitation: Encodable {
        let action = "create"
        let title, world: String
        let routeName: String?
        let startsAt: Int64
        let band: Bool
        let invitees: [String]
    }

    func schedule(title: String, world: RideWorld, routeName: String, startsAt: Date,
                  band: Bool, invitees: [String]) async throws {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = world.track == nil ? "" : routeName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SocialFields.text(title, limit: 60) else { throw OnlineError.message("Enter a ride title of 1–60 characters.") }
        guard label.isEmpty || SocialFields.text(label, limit: 80) else {
            throw OnlineError.message("Use up to 80 characters for the route name.")
        }
        guard (0...4_102_444_800).contains(startsAt.timeIntervalSince1970) else {
            throw OnlineError.message("Choose a valid start date.")
        }
        let unique = Set(try invitees.map(username))
        guard unique.count <= 32 else { throw OnlineError.message("Invite up to 32 friends per ride.") }
        let invite = Invitation(title: title, world: world.rawValue, routeName: label.isEmpty ? nil : label,
                                startsAt: Int64(startsAt.timeIntervalSince1970), band: band, invitees: unique.sorted())
        try await post("/v1/schedule", invite)
    }

    func respond(_ ride: ScheduledRide, going: Bool) async throws {
        try await post("/v1/schedule", ["action": "rsvp", "id": ride.id, "rsvp": going ? "going" : "declined"])
    }

    func cancel(_ ride: ScheduledRide) async throws {
        try await post("/v1/schedule", ["action": "cancel", "id": ride.id])
    }

    func destination(user: String?, ride: ScheduledRide?, tracks: [RealTrack]?,
                     routeFallback: Bool = false) async throws -> RideJoin {
        let body: [String: String]
        let scheduled: RideWorld?
        if let ride {
            // Joining changes RSVP on the server. Check for the GPX first.
            scheduled = try RideJoin.resolve(ride.world, tracks: tracks)
            body = ["id": ride.id]
        } else {
            scheduled = nil
            body = ["username": try username(user ?? "")]
        }
        let reply: Destination = try await send("/v1/join", body: JSONEncoder().encode(body))
        guard (0...10_000_000).contains(reply.distance), reply.room.utf8.count <= 16,
              reply.room.utf8.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) }),
              scheduled == nil || (!reply.room.isEmpty && scheduled?.rawValue == reply.world)
        else { throw OnlineError.badResponse }
        let roam = reply.roamLatitude != nil || reply.roamLongitude != nil || reply.roamBearing != nil
        if roam || routeFallback {
            guard scheduled == nil, roam != routeFallback,
                  !roam || (!reply.band && reply.distance == 0),
                  reply.world.hasPrefix("gpx-"), reply.world.count == 36, SocialFields.world(reply.world),
                  let latitude = roam ? reply.roamLatitude : reply.routeLatitude,
                  let longitude = roam ? reply.roamLongitude : reply.routeLongitude,
                  let heading = roam ? reply.roamBearing : reply.routeBearing else { throw OnlineError.badResponse }
            let start = RoamStart(name: "With @" + (user ?? "friend"), latitude: latitude,
                                  longitude: longitude, bearing: heading, atFriend: true)
            guard start.valid else { throw OnlineError.badResponse }
            let anchor = try RealTrack(roam: start)
            return RideJoin(world: .real(anchor), room: reply.room, band: false, distance: 0,
                            demo: reply.demo, hostWorldID: reply.world)
        }
        let world = try scheduled ?? RideJoin.resolve(reply.world, tracks: tracks)
        let distance: Double
        if world.track == nil { distance = reply.distance.truncatingRemainder(dividingBy: world.length) }
        else {
            guard reply.distance < world.length else { throw OnlineError.message("That rider has reached the finish.") }
            distance = reply.distance
        }
        return RideJoin(world: world, room: reply.room, band: reply.band, distance: distance, demo: reply.demo)
    }
}

extension URLRequest {
    func allowingFriendJoin(_ enabled: Bool) -> URLRequest {
        guard enabled else { return self }
        var request = self
        request.url = url?.appending(queryItems: [.init(name: "friends", value: "1")])
        return request
    }
}
