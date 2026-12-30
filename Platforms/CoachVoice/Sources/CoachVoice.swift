import Foundation
import PhononTTS

/// The helper owns Core ML, never the audio device. Each input line produces
/// one complete WAV so the app can interrupt playback and discard late cues.
@main
struct CoachVoice {
    static func main() async {
        do {
            let args = CommandLine.arguments
            guard args.count == 2 || args.count == 3 else { exit(2) }
            let directory = URL(fileURLWithPath: args[1], isDirectory: true)
            guard PhononModels.isInstalled(at: directory) else { exit(3) }
            let engine = try await Phonon.load(models: directory, language: .english)
            // Installation compiles the model once, before the rider needs it.
            guard args.count == 3 else { return }
            let voice = args[2]
            guard engine.voices.contains(voice) else { exit(4) }
            if engine.voice != voice { try await engine.setVoice(voice) }
            while let text = readLine() {
                guard !text.isEmpty, text.utf8.count <= 1024 else { exit(5) }
                await engine.setSeed(42)
                let samples = try await engine.synthesize(text)
                guard !samples.isEmpty, samples.count <= 24_000 * 20,
                      samples.allSatisfy(\.isFinite) else { exit(6) }
                try FileHandle.standardOutput.write(contentsOf: wav(samples))
            }
        } catch {
            // The parent falls back to system speech. Do not log rider text.
            exit(1)
        }
    }

    private static func wav(_ samples: [Float]) -> Data {
        // Mono 24 kHz signed 16-bit PCM. The RIFF size also frames pipe reads.
        var data = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let bytes = UInt32(samples.count * 2)
        append(bytes + 36)
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(24_000))
        append(UInt32(48_000))
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: "data".utf8)
        append(bytes)
        let pcm = samples.map { Int16(max(-1, min(1, $0)) * 32767).littleEndian }
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}
