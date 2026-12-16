#if os(macOS)
import AppKit
#else
import AVFoundation
#endif

/// One finite sound. No looping source or persistent audio engine.
@MainActor
final class RideSound {
    private let wave: Data
    init(wave: Data) { self.wave = wave }

    #if os(macOS)
    private var sound: NSSound?
    #else
    private var sound: AVAudioPlayer?
    #endif
    func play(volume: Float = 1) {
        #if os(macOS)
        if sound == nil { sound = NSSound(data: wave) }
        #else
        if sound == nil { sound = try? AVAudioPlayer(data: wave) }
        #endif
        guard let sound, !sound.isPlaying else { return }
        sound.volume = volume
        sound.currentTime = 0
        sound.play()
    }

    func stop() {
        sound?.stop()
    }

    nonisolated static func wave(count: Int, sample: (Int) -> Double) -> Data {
        let rate = 24_000
        // Mono PCM16 WAVE.
        var data = Data(capacity: 44 + count * 2)
        func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        put(UInt32(36 + count * 2))
        data.append(contentsOf: "WAVEfmt ".utf8)
        put(UInt32(16))
        put(UInt16(1))
        put(UInt16(1))
        put(UInt32(rate))
        put(UInt32(rate * 2))
        put(UInt16(2))
        put(UInt16(16))
        data.append(contentsOf: "data".utf8)
        put(UInt32(count * 2))
        for index in 0..<count {
            put(Int16((sample(index) * Double(Int16.max)).rounded()))
        }
        return data
    }
}

enum TrafficHorn {
    static let wave: Data = {
        let rate = 24_000
        let count = rate / 4
        let duration = Double(count - 1) / Double(rate)

        func reed(_ hz: Double, _ t: Double) -> Double {
            guard t > 0 else { return 0 }
            // A short pitch rise as the diaphragm starts, then a slight
            // downward drift. Rounded edges keep the onset and tail soft.
            let phase = 2 * Double.pi * (hz * t - 0.18 * (1 - exp(-100 * t)) - 10 * t * t)
            let attack = min(1, t / 0.014)
            let envelope = 0.5 - 0.5 * cos(Double.pi * attack)
            let body = sin(phase) + 0.58 * sin(2 * phase + 0.15)
            let brass = 0.30 * sin(3 * phase + 0.25) + 0.14 * sin(5 * phase)
            return envelope * (body + brass)
        }

        // The second diaphragm starts 6 ms later.
        return RideSound.wave(count: count) { index in
            let t = Double(index) / Double(rate)
            let release = min(1, (duration - t) / 0.100)
            let gain = 0.059 * (0.5 - 0.5 * cos(Double.pi * release))
            return gain * (reed(411, t) + 0.82 * reed(516, t - 0.006))
        }
    }()
}
