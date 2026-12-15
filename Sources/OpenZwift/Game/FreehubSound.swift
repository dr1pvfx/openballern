import AVFoundation

enum HubVoice: String, CaseIterable, Sendable {
    case stock = "Stock"
    case chrisKing = "Crownline 72"
    case dtSwiss = "Tervik Star 36"
    case hope = "Echoforge 108"
    case onyx = "Nightglass Silent"
    case philWood = "Ironbark 40"

    var description: String {
        switch self {
        case .stock: return "Light, spaced pawl clicks"
        case .chrisKing: return "High, singing ratchet buzz"
        case .dtSwiss: return "Crisp, hollow star ratchet"
        case .hope: return "Fast, bright alternating pawls"
        case .onyx: return "Silent sprag clutch"
        case .philWood: return "Round, low five-pawl chatter"
        }
    }

    /// Points around one turn of the shell relative to the cassette.
    var engagements: Int {
        switch self {
        case .stock: return 24
        case .chrisKing: return 72
        case .dtSwiss: return 36
        case .hope: return 108
        case .onyx: return 0
        case .philWood: return 40
        }
    }
}

/// Each bank contains 16 different, equal-energy contacts cut from bicycle
/// recordings. Keep this order in sync with Resources/Freehub.wav.
private extension HubVoice {
    var bank: Int? {
        switch self {
        case .stock: return 0
        case .chrisKing: return 1
        case .dtSwiss: return 2
        case .hope: return 3
        case .philWood: return 4
        case .onyx: return nil
        }
    }
}

struct FreehubSound: Sendable {
    private static let sourceRate = 48_000.0
    private static let length = 768 // 16 ms including the shell decay
    private static let variations = 16

    // Decode once, before the audio callback starts. SwiftPM runs and tests
    // use the source resources when there is no app bundle.
    private static let recordings: [Float] = {
        #if DEBUG
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        #else
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        #endif
        let url = Bundle.main.url(forResource: "Freehub", withExtension: "wav")
            ?? root.appendingPathComponent("Resources/Freehub.wav")
        let count = HubVoice.allCases.compactMap(\.bank).count * variations * length
        guard let file = try? AVAudioFile(forReading: url),
              file.processingFormat.channelCount == 1, file.processingFormat.sampleRate == sourceRate,
              file.length == count,
              let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)),
              (try? file.read(into: pcm)) != nil, pcm.frameLength == count,
              let samples = pcm.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: samples, count: count))
    }()

    private let rate, step: Double
    private let clips: [Float]
    private var ring: [Float]
    private var cursor = 0
    private var turns = 0.0
    private var variation = 0
    private var seed: UInt32 = 0x9E3779B9

    init(sampleRate: Double) {
        rate = sampleRate.isFinite && (8000...384000).contains(sampleRate) ? sampleRate : Self.sourceRate
        step = Self.sourceRate / rate
        clips = Self.recordings
        ring = Array(repeating: 0, count: Int(ceil(Double(Self.length) / step)) + 1)
    }

    /// Add the whole click to the pending audio. Only the time between
    /// contacts changes with wheel speed, never the pitch of the recording.
    private mutating func strike(bank: Int, gain: Float, elapsed: Double) {
        // Choose a different take on each hit, deterministically for offline renders.
        seed ^= seed << 13
        seed ^= seed >> 17
        seed ^= seed << 5
        variation = (variation + 1 + Int(seed) % (Self.variations - 1)) % Self.variations
        let start = (bank * Self.variations + variation) * Self.length
        var position = elapsed * step
        var index = cursor
        while position < Double(Self.length - 1) {
            let frame = Int(position)
            let a = clips[start + frame], b = clips[start + frame + 1]
            ring[index] += gain * (a + Float(position - Double(frame)) * (b - a))
            index += 1
            if index == ring.count { index = 0 }
            position += step
        }
    }

    /// Zero relative speed holds the angle and lets pending contacts finish.
    mutating func sample(voice hub: HubVoice, revolutionsPerSecond: Double) -> Float {
        let rps = revolutionsPerSecond.isFinite ? min(40, max(0, revolutionsPerSecond)) : 0
        let points = Double(hub.engagements)
        let before = turns * points
        turns += rps / rate
        let after = turns * points
        if turns >= 1 { turns -= 1 }

        if Int(after) > Int(before), let bank = hub.bank, !clips.isEmpty {
            let alternating = hub == .hope && Int(after) % 2 == 1 ? 0.76 : 1
            let runout = 1 + 0.10 * cos(2 * .pi * turns)
            // Compensate for overlapping contacts at speed without boosting slow ticks.
            let gain = alternating * runout * sqrt(340 / (points * max(4, rps)))
            let elapsed = min(1, (after - floor(after)) * rate / (points * rps))
            strike(bank: bank, gain: Float(gain), elapsed: elapsed)
        }

        let value = ring[cursor]
        ring[cursor] = 0
        cursor += 1
        if cursor == ring.count { cursor = 0 }
        return value / sqrt(1 + 1.3 * value * value)
    }
}
