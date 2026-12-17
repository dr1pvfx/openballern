import Combine
import Foundation

enum RideCue: CaseIterable {
    case sprint, higher, lower

    /// A snapshot around a single simulation step or workout command. Nothing
    /// is queued across pauses, new rides, profile changes or a muted interval.
    struct Before {
        private let sprinting: Bool
        private let target: Int?

        init(_ ride: Ride) {
            sprinting = ride.sprint.startedAt != nil
            target = ride.mode == .free ? nil : ride.target
        }

        func cue(after ride: Ride) -> RideCue? {
            guard !ride.finished else { return nil }
            if let target, let next = ride.target, next != target {
                return next > target ? .higher : .lower
            }
            return !sprinting && ride.sprint.startedAt != nil ? .sprint : nil
        }
    }

    var notes: [Double] {
        switch self {
        case .sprint: return [659, 784, 988]
        case .higher: return [523, 784]
        case .lower: return [784, 523]
        }
    }

    var wave: Data {
        let pitches = notes
        let frames = 2880 // 120 ms per note
        return RideSound.wave(count: frames * pitches.count) { i in
            let t = Double(i % frames) / 24_000
            let envelope = min(1, t / 0.008) * max(0, 1 - t / 0.11)
            return 0.17 * envelope * sin(2 * .pi * pitches[i / frames] * t)
        }
    }
}

struct RideAlertSettings: Codable, Equatable {
    var enabled = true
    var volume = 0.65
    var desktop = false
    var audible: Bool { enabled && volume > 0 }

    func allows(desktopActive: Bool) -> Bool { audible && (!desktopActive || desktop) }

    static func load(_ defaults: UserDefaults?) -> Self {
        if let data = defaults?.data(forKey: "audio.rideAlerts"),
           let saved = try? JSONDecoder().decode(Self.self, from: data),
           (0...1).contains(saved.volume) { return saved }

        // Preserve old mute choices, including turning down every channel.
        struct LegacyMix: Decodable {
            let enabled, desktop: Bool
            let master, hub, drivetrain, tyres, wind: Double
        }
        guard let data = defaults?.data(forKey: "audio.bikeMix"),
              let mix = try? JSONDecoder().decode(LegacyMix.self, from: data),
              (0...1).contains(mix.master) else { return Self() }
        return Self(enabled: mix.enabled && max(mix.hub, mix.drivetrain, mix.tyres, mix.wind) > 0,
                    volume: mix.master, desktop: mix.desktop)
    }
}

@MainActor
final class RideAlerts: ObservableObject {
    private let defaults: UserDefaults?
    private var playing: RideSound?
    @Published var workoutCallouts: Bool {
        didSet { defaults?.set(workoutCallouts, forKey: "hud.workoutCallouts") }
    }
    @Published var settings: RideAlertSettings {
        didSet {
            if let data = try? JSONEncoder().encode(settings) {
                defaults?.set(data, forKey: "audio.rideAlerts")
            }
            if !settings.audible || oldValue.desktop != settings.desktop { stop() }
        }
    }

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        workoutCallouts = defaults?.object(forKey: "hud.workoutCallouts") as? Bool ?? true
        settings = .load(defaults)
    }

    func play(_ cue: RideCue, desktop: Bool) {
        guard settings.allows(desktopActive: desktop) else { return }
        stop()
        playing = RideSound(wave: cue.wave)
        playing?.play(volume: Float(settings.volume))
    }

    func stop() {
        playing?.stop()
        playing = nil
    }
}
