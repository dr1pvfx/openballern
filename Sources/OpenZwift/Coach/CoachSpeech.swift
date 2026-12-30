import AVFoundation
import Foundation

struct CoachVoice: Identifiable {
    let id: String
    let label: String
}

/// Single-utterance output. The coach owns interruption, priority and lifetime.
/// Tests inject a recorder and never instantiate a hardware audio output.
@MainActor
protocol CoachSpeechOutput: AnyObject {
    var voices: [CoachVoice] { get }
    func play(_ text: String, voiceID: String, volume: Double, finished: @escaping @MainActor @Sendable () -> Void) -> Bool
    func stop()
}

@MainActor
final class CoachSpeech: CoachSpeechOutput {
    static let sample = "Next up, two minutes at 180 watts. Keep your shoulders relaxed."

    #if os(macOS) && arch(arm64)
    let pack = CoachVoicePack.bundled()
    private let neural = NeuralCoachSpeech()
    func unloadVoice() { neural.reset() }
    #endif

    // The fallback uses installed Apple voices and never requests personal voice access.
    private static var installed: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter {
            $0.identifier.hasPrefix("com.apple.") && !$0.voiceTraits.contains(.isPersonalVoice)
                && !$0.voiceTraits.contains(.isNoveltyVoice)
        }
    }

    var voices: [CoachVoice] {
        let system = Self.installed.map { voice in
            let quality = voice.quality == .premium ? " · Premium" : voice.quality == .enhanced ? " · Enhanced" : ""
            return CoachVoice(id: voice.identifier, label: "\(voice.language) · \(voice.name)\(quality)")
        }.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        #if os(macOS) && arch(arm64)
        if pack?.installed == true { return CoachVoicePack.voices + system }
        #endif
        return system
    }

    static func makeUtterance(text: String, voiceID: String, volume: Double) -> AVSpeechUtterance? {
        guard !text.isEmpty, volume > 0 else { return nil }
        let choices = installed
        let english = choices.filter { $0.language.hasPrefix("en-") }
        let preferred = english.filter { $0.language == "en-US" }
        guard let voice = choices.first(where: { $0.identifier == voiceID })
                ?? (preferred.isEmpty ? english : preferred).max(by: { $0.quality.rawValue < $1.quality.rawValue })
                ?? choices.first else { return nil }
        // Plain text even when the message comes from the ride mailbox.
        let line = AVSpeechUtterance(string: text)
        line.voice = voice
        line.volume = Float(min(1, volume))
        line.rate = AVSpeechUtteranceDefaultSpeechRate
        return line
    }

    private lazy var synthesizer = AVSpeechSynthesizer()
    private var delegate: Playback?

    func play(_ text: String, voiceID: String, volume: Double, finished: @escaping @MainActor @Sendable () -> Void) -> Bool {
        guard !text.isEmpty, volume > 0 else { return false }
        #if os(macOS) && arch(arm64)
        if let pack, pack.installed, let name = CoachVoicePack.name(for: voiceID) {
            pack.usedFallback = false
            neural.play(text, name: name, pack: pack, volume: volume, finished: finished) { [weak self] in
                pack.usedFallback = true
                if self?.playSystem(text, voiceID: "", volume: volume, finished: finished) != true { finished() }
            }
            return true
        }
        #endif
        return playSystem(text, voiceID: voiceID, volume: volume, finished: finished)
    }

    private func playSystem(_ text: String, voiceID: String, volume: Double,
                            finished: @escaping @MainActor @Sendable () -> Void) -> Bool {
        guard let line = Self.makeUtterance(text: text, voiceID: voiceID, volume: volume) else { return false }
        let playback = Playback(line, finished: finished)
        delegate = playback
        synthesizer.delegate = playback
        synthesizer.speak(line)
        return true
    }

    func stop() {
        #if os(macOS) && arch(arm64)
        neural.stop()
        #endif
        guard delegate != nil else { return }
        delegate = nil
        synthesizer.delegate = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    // A delayed cancellation can arrive after a replacement cue has started.
    // Match the utterance on the delegate queue before returning to the UI.
    private final class Playback: NSObject, AVSpeechSynthesizerDelegate {
        let lineID: ObjectIdentifier
        let finished: @MainActor @Sendable () -> Void

        init(_ line: AVSpeechUtterance, finished: @escaping @MainActor @Sendable () -> Void) {
            lineID = ObjectIdentifier(line)
            self.finished = finished
        }

        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
            complete(utterance)
        }

        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
            complete(utterance)
        }

        private func complete(_ utterance: AVSpeechUtterance) {
            guard ObjectIdentifier(utterance) == lineID else { return }
            Task { @MainActor [finished] in finished() }
        }
    }
}

/// Spoken cues follow the actual, possibly skipped or power-adjusted, plan.
/// State survives a pause so resuming does not re-read a whole step.
struct WorkoutVoice {
    private var index: Int?
    private var warned = false

    mutating func instruction(for ride: Ride) -> String? {
        guard !ride.finished, let block = ride.current else { return nil }
        let remaining = max(0, block.seconds - Int(ride.blockElapsed + 1e-7))
        if ride.index != index {
            index = ride.index
            warned = remaining <= 18
            guard remaining > 1 else { return nil }
            let time = Self.duration(remaining)
            guard let watts = ride.target else {
                return "Self-paced effort. Find a pace you can sustain for \(time)."
            }
            if remaining < 10 { return "\(watts) watts for \(time)." }
            let name = String(block.name.prefix(28))
            return "\(name). Settle at \(watts) watts for \(time)."
        }
        guard !warned, remaining <= 10 else { return nil }
        warned = true
        guard remaining >= 8 else { return nil }
        let time = Self.duration(remaining)
        guard ride.blocks.indices.contains(ride.index + 1) else {
            return "\(time) left in your workout."
        }
        let next = ride.blocks[ride.index + 1]
        guard next.percent > 0 else { return "Your self-paced effort starts in \(time)." }
        let target = next.watts(ftp: ride.rider.ftp, bias: ride.bias)
        return "In \(time), aim for \(target) watts."
    }

    private static func duration(_ seconds: Int) -> String {
        [(seconds / 3600, "hour"), (seconds / 60 % 60, "minute"), (seconds % 60, "second")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" + ($0.0 == 1 ? "" : "s") }
            .joined(separator: " and ")
    }

    static func spokenHint(_ message: String) -> String {
        // Keep compact units on the HUD but read them naturally.
        var text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        for (unit, words) in [("W/kg", "watts per kilogram"), ("W", "watts"), ("rpm", "R P M"),
                              ("bpm", "beats per minute"), ("s", "seconds"), ("min", "minutes")] {
            text = text.replacingOccurrences(of: #"(?i)(\d)\s*"# + unit + #"\b"#,
                                            with: "$1 " + words, options: .regularExpression)
        }
        return text
    }
}
