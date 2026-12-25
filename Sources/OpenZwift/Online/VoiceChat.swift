import Combine
import Foundation
import LiveKit

/// Local to this Mac and profile. Never include these in companion or ride uploads.
struct VoicePreferences: Codable, Equatable {
    var enabled = false
    var showVideo = false
    var shareCamera = false
}

struct VoicePeer: Equatable {
    let riderID: String
    let gain: Double

    // The server discloses a random media identity only to active neighbours.
    // Check distance again on the current local clock, including across lap zero.
    static func nearby(_ riders: [OnlineRider], ride: Ride) -> [String: Self] {
        var result = [String: Self]()
        for rider in riders.prefix(12) where !rider.isBot {
            let distance = abs(rider.gap(from: ride.routeDistance, world: ride.world))
            guard distance < 50, let id = rider.voiceID, VoiceTicket.validID(id) else { continue }
            result[id] = Self(riderID: rider.id, gain: min(1, (50 - distance) / 40))
        }
        return result
    }
}

/// Keep physical inputs independent. A lost key-up cannot leave the mic live
/// indefinitely. After an interruption only a new press can begin transmission.
struct TalkHold {
    enum Source: Hashable { case keyboard(UInt16), click, touch }
    private var sources = Set<Source>()
    private var deadline = 0.0
    var held: Bool { !sources.isEmpty }

    mutating func set(_ source: Source, down: Bool, now: Double) {
        if down {
            if !held { deadline = now + 60 }
            sources.insert(source)
        } else {
            sources.remove(source)
        }
    }

    mutating func expire(at now: Double) -> Bool {
        guard held, now >= deadline else { return false }
        sources.removeAll()
        return true
    }
}

@MainActor
final class VoiceChat: ObservableObject {
    enum Phase { case idle, joining, ready, retrying }
    @Published var preferences = VoicePreferences() {
        didSet {
            guard oldValue != preferences else { return }
            if let key, let data = try? JSONEncoder().encode(preferences) {
                defaults?.set(data, forKey: key)
            }
            // Never carry an open microphone across a change of consent.
            stop()
        }
    }
    @Published private(set) var phase = Phase.idle
    @Published private(set) var pressed = false
    @Published var broadcasting = false
    @Published var cameraLive = false
    @Published var notice: String?
    @Published var speakers = Set<String>()
    @Published var videos = [String: RemoteVideoTrack]()

    private var key: String?
    private var defaults: UserDefaults?
    private var hold = TalkHold()
    private var nextRequest = 0.0
    private var waiting = false
    private var connection: RideMedia?
    private(set) var nearby = [String: VoicePeer]()

    func selectProfile(_ id: UUID, defaults: UserDefaults?) {
        stop()
        self.defaults = defaults
        let key = "voice.\(id.uuidString)"
        self.key = key
        preferences = defaults?.data(forKey: key).flatMap {
            try? JSONDecoder().decode(VoicePreferences.self, from: $0)
        } ?? VoicePreferences()
    }

    func input(_ source: TalkHold.Source, down: Bool, now: Double = ProcessInfo.processInfo.systemUptime) {
        guard phase == .ready, preferences.enabled else { return }
        hold.set(source, down: down, now: now)
        guard pressed != hold.held else { return }
        pressed = hold.held
        if pressed { notice = nil }
        connection?.transmit(pressed)
    }

    func release() {
        hold = TalkHold()
        guard pressed else { return }
        pressed = false
        connection?.transmit(false)
    }

    func prepare(_ tick: inout OnlineTick, ride: Ride, riders: [OnlineRider], now: Double) {
        guard preferences.enabled, !tick.paused, ride.roam == nil else { stop(); return }
        if hold.expire(at: now) {
            release()
            notice = "60 s limit · Press again"
        }
        tick.voice = true
        nearby = VoicePeer.nearby(riders, ride: ride)
        if let connection {
            if phase == .ready { connection.update() }
        } else if now >= nextRequest {
            waiting = true
            nextRequest = now + 5
            tick.voiceToken = true
            phase = .joining
        }
    }

    /// Revoke the audience and silence playback immediately, even between
    /// snapshots. The next tick is also filtered by the saved blocklist.
    func exclude(_ riderID: String) {
        nearby = nearby.filter { $0.value.riderID != riderID }
        speakers.remove(riderID)
        videos.removeValue(forKey: riderID)
        connection?.update()
    }

    func accept(_ ticket: VoiceTicket?) {
        guard preferences.enabled, waiting, connection == nil else { return }
        waiting = false
        guard let ticket else { phase = .retrying; return }
        let media = RideMedia(owner: self)
        connection = media
        media.join(ticket)
    }

    func joined(_ media: RideMedia) {
        guard media === connection else { return }
        phase = .ready
        media.update()
    }

    func failed(_ media: RideMedia) {
        guard media === connection else { return }
        stop()
        phase = .retrying
        nextRequest = ProcessInfo.processInfo.systemUptime + 5
    }

    func stop() {
        guard phase != .idle else { return }
        phase = .idle
        waiting = false
        nextRequest = 0
        connection?.leave()
        connection = nil
        nearby.removeAll()
        hold = TalkHold()
        pressed = false
        broadcasting = false
        cameraLive = false
        speakers.removeAll()
        videos.removeAll()
        notice = nil
    }
}
