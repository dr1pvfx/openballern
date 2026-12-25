import Foundation

struct OnlineIdentity: Decodable {
    let token, id, name: String
    let guest: Bool

    var valid: Bool {
        !id.isEmpty && !name.isEmpty && name.count <= 30 && (1...1024).contains(token.utf8.count)
        && token.utf8.allSatisfy { (33...126).contains($0) }
    }
}

struct OnlineStats: Decodable {
    let name: String
    let meters, ascent, seconds: Double
    let rides, wins: Int
    let distanceRank, sprintRank: Int?
}

struct OnlineLeaders: Decodable {
    struct Entry: Decodable {
        let name: String
        let value: Double
    }
    let distance, sprint: [Entry]?
}

struct RealLocation: Decodable, Identifiable, Equatable {
    let id, name: String
    let latitude, longitude: Double
    let trackID: String

    var valid: Bool {
        (1...128).contains(id.utf8.count) && (1...30).contains(name.count) &&
        (-90...90).contains(latitude) && (-180...180).contains(longitude) &&
        (1...32).contains(trackID.utf8.count) &&
        trackID.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

struct CourseLocation: Decodable, Identifiable, Equatable {
    let id, name: String
    let distance: Double
}

struct LiveMapSnapshot: Decodable {
    let locations: [RealLocation]?
    let course: [CourseLocation]?
}

struct OnlineRider: Decodable, Identifiable {
    let id, name: String
    let distance, speed: Double
    let watts, rpm: Int
    let bike: String
    let color: UInt32
    let green, demo: Bool
    var bot, pacer: Bool?
    var design: String?
    var voiceID: String?
    var sharedKit: RiderKit?

    enum CodingKeys: String, CodingKey {
        case id, name, distance, speed, watts, rpm, bike, color, green, demo, bot, pacer, design, voiceID
    }

    // Demo mode is also available to people. Only the server flag identifies a bot.
    var isBot: Bool { bot == true }

    /// Older clients need the prefix in the name. The HUD has a dedicated badge.
    var hudName: String { isBot ? String(name.trimmingPrefix("Bot · ")) : name }

    mutating func resolveDesign(previous: RiderKit?) {
        if let design {
            sharedKit = SharedDesign.decode(design,bike:bike)
        } else if previous?.model.rawValue == bike {
            sharedKit = previous
        }
    }

    var valid: Bool {
        (1...128).contains(id.utf8.count) && (1...30).contains(name.count) &&
        (0...10_000_000).contains(distance) && (0...100).contains(speed) &&
        (0...5000).contains(watts) && (0...300).contains(rpm) &&
        bike.utf8.count <= 48 && color <= 0xffffff
    }

    /// Nearest signed gap, including riders on a different lap at the seam.
    func gap(from distance: Double, length: Double) -> Double {
        (self.distance - distance).remainder(dividingBy: length)
    }

    func gap(from distance: Double, world: RideWorld) -> Double {
        world.track == nil ? gap(from: distance, length: world.length) : self.distance - distance
    }
}

struct OnlinePacer: Decodable, Identifiable {
    let id, name: String
    let speed, gap: Double
    let size: Int
    let joined: Bool

    var hudName: String { String(name.trimmingPrefix("Bot · ")) }

    func matches(_ riders: [OnlineRider]) -> Bool {
        id.hasPrefix("bot-") && (5...32).contains(id.utf8.count) &&
        (1...30).contains(name.count) && (0...24).contains(speed) &&
        abs(gap) <= 160 && (2...12).contains(size) &&
        riders.prefix(12).contains { $0.id == id && $0.isBot && $0.pacer == true && $0.valid }
    }
}

struct OnlineState: Decodable {
    let count: Int
    var riders: [OnlineRider]?
    let green: Bool
    let pace: Double
    var pacer: OnlinePacer?
    var leader: String
    var leaderID: String?
    var best: Double
    let last: Double
    var designs: Bool?
    var mapAvailable: Bool?
    var liveMap: Bool?
    var publicRide: Bool?
    var mapDemand: Bool?
    var voiceAvailable: Bool?
    var roamJoin: Bool?
    var locations: [RealLocation]?

    var hasMap: Bool { liveMap == true || mapAvailable == true }

    /// A late acknowledgement must never pull someone back into a group they left.
    func groupPace(banded: Bool, pacerID: String?, active: Bool, age: Double) -> Double {
        guard active, age < 2 else { return 0 }
        guard let pacer else { return banded ? pace : 0 }
        return !banded && pacer.joined && pacer.id == pacerID ? pace : 0
    }

    var valid: Bool {
        count >= 1 && (0...24).contains(pace) && leader.count <= 30 &&
        (0...86_400).contains(best) && (0...86_400).contains(last)
    }
}

/// Whitelist the only fields that leave this Mac during a ride. Never encode
/// a Rider, sensor sample, workout, or library as a socket message.
struct OnlineTick: Encodable {
    let type = "tick"
    let distance, speed, soloSpeed, ascent: Double
    let watts, rpm: Int
    let bike: String
    let color: UInt32
    let paused: Bool
    var design: String?
    var latitude, longitude: Double?
    var liveMap: Bool?
    var publicRide: Bool?
    var mapDemand: Bool?
    var friends: Bool?
    var pacerID: String?
    var voice, voiceToken: Bool?
    var roamBearing, routeBearing: Double?

    init(ride: Ride, paused: Bool) {
        let kit = ride.rider.kit ?? .standard
        self.paused = paused
        // Peer position includes the join offset. The server treats the
        // first packet as a baseline, crediting only subsequent movement.
        distance = ride.routeDistance
        ascent = ride.ascent
        speed = paused ? 0 : min(45, ride.speed)
        soloSpeed = paused ? 0 : min(45, ride.unassistedSpeed)
        watts = paused ? 0 : min(4000, ride.watts)
        rpm = paused ? 0 : min(255, ride.rpm ?? 0)
        bike = kit.model.rawValue
        color = kit.jerseyRGB
    }
}

struct VoiceTicket: Decodable {
    let url, token, identity: String

    static func validID(_ value: String) -> Bool {
        value.utf8.count == 22 && value.allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_")
        }
    }

    var valid: Bool {
        guard Self.validID(identity), (1...4096).contains(token.utf8.count),
              token.utf8.allSatisfy({ (33...126).contains($0) }),
              let parts = URLComponents(string: url, encodingInvalidCharacters: false),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.fragment == nil, parts.query == nil, parts.path.isEmpty || parts.path == "/",
              parts.port.map({ (1...65535).contains($0) }) ?? true else { return false }
        return parts.scheme == "wss" ||
            (parts.scheme == "ws" && ["127.0.0.1", "[::1]", "localhost"].contains(host.lowercased()))
    }
}

enum OnlineEvent {
    case state(OnlineState), map(LiveMapSnapshot), cheer(String, id: String?), voice(VoiceTicket?)
    static func decode(_ data: Data) throws -> OnlineEvent {
        struct Header: Decodable {
            let type: String
            let name, id: String?
        }
        let decoder = JSONDecoder()
        let header = try decoder.decode(Header.self, from: data)
        switch header.type {
        case "voice":
            // A broken media configuration must never disconnect the ride.
            let ticket = try? decoder.decode(VoiceTicket.self, from: data)
            return .voice(ticket?.valid == true ? ticket : nil)
        case "state":
            var state = try decoder.decode(OnlineState.self, from: data)
            guard state.valid else { throw OnlineError.badResponse }
            if let pacer = state.pacer, !pacer.matches(state.riders ?? []) { state.pacer = nil }
            return .state(state)
        case "map":
            return .map(try decoder.decode(LiveMapSnapshot.self, from: data))
        case "cheer":
            guard let name = header.name, (1...30).contains(name.count) else { throw OnlineError.badResponse }
            return .cheer(name, id: header.id)
        default: throw OnlineError.badResponse
        }
    }
}
