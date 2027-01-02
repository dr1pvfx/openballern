#if os(macOS) && arch(arm64)
import AVFoundation
import Foundation

/// One helper per selected voice. Keep the model warm between cues, without
/// passing ride text on a command line or writing speech to disk.
final class CoachVoiceWorker {
    let name: String
    var isRunning: Bool { process.isRunning }
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()

    init(helper: URL, directory: URL, name: String) throws {
        self.name = name
        process.executableURL = helper
        process.arguments = [directory.path, name]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // A failed helper must not take the ride down on the next pipe write.
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            throw CocoaError(.fileWriteUnknown)
        }
        try process.run()
    }

    deinit { if process.isRunning { process.terminate() } }

    static func spoken(_ text: String) -> String {
        // Some voices run "hundred eighty" together. Keep the full target
        // audible and avoid sending carriage returns as extra requests.
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .spellOut
        let line = text.split(whereSeparator: { $0.isWhitespace || $0 == "\0" })
            .joined(separator: " ").replacingOccurrences(of: "R P M", with: "revolutions per minute")
            .replacingOccurrences(of: "%", with: " percent")
            .replacing(#/\bERG\b/#, with: "E R G")
        return line.replacing(#/\b[0-9]{1,4}(?:\.[0-9]+)?\b/#) { match in
            let parts = match.output.split(separator: ".")
            guard let whole = Int(parts[0]), let words = formatter.string(from: NSNumber(value: whole)) else {
                return String(match.output)
            }
            var spoken = words.replacingOccurrences(of: "hundred ", with: "hundred and ")
            if parts.count == 2 {
                let digits = parts[1].compactMap(\.wholeNumberValue).compactMap { formatter.string(from: NSNumber(value: $0)) }
                spoken += " point " + digits.joined(separator: " ")
            }
            return spoken
        }
    }

    /// The caller serializes requests. Read on a separate queue so neither
    /// Core ML nor a blocked pipe can stall rendering or trainer controls.
    func render(_ text: String) async throws -> Data {
        let line = Self.spoken(text)
        guard !line.isEmpty, line.utf8.count <= 1024, process.isRunning else { throw CocoaError(.fileReadUnknown) }
        let writer = input.fileHandleForWriting, reader = output.fileHandleForReading
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    try writer.write(contentsOf: Data((line + "\n").utf8))
                    let header = reader.readData(ofLength: 8)
                    guard header.count == 8, header.starts(with: "RIFF".utf8) else { throw CocoaError(.fileReadCorruptFile) }
                    let length = header.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 4, as: UInt32.self)) }
                    guard (37...960_036).contains(length) else { throw CocoaError(.fileReadCorruptFile) }
                    let body = reader.readData(ofLength: length)
                    guard body.count == length, body.starts(with: "WAVE".utf8) else { throw CocoaError(.fileReadCorruptFile) }
                    return header + body
                })
            }
        }
    }

    func terminate() {
        if process.isRunning { process.terminate() }
    }
}

/// A cue can be replaced during both synthesis and playback. Superseded
/// requests never start audio, run fallback, or finish a newer cue.
@MainActor
final class NeuralCoachSpeech: NSObject, AVAudioPlayerDelegate {
    private var worker: CoachVoiceWorker?
    private var rendering: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var player: AVAudioPlayer?
    private var finished: (@MainActor @Sendable () -> Void)?
    private var token = UUID()

    // The helper loads Core ML and selects its voice before waiting on stdin.
    // Starting it early needs no dummy utterance or audio device.
    func prepare(name: String, pack: CoachVoicePack) throws {
        if let worker, worker.name == name, worker.isRunning { return }
        worker?.terminate()
        worker = try CoachVoiceWorker(helper: pack.helper, directory: pack.directory, name: name)
    }

    func play(_ text: String, name: String, pack: CoachVoicePack, volume: Double,
              preview: Bool = false, finished: @escaping @MainActor @Sendable () -> Void,
              fallback: @escaping @MainActor () -> Void) {
        stop()
        let id = token
        self.finished = finished
        // Core ML can take several seconds on first use. Deliver a timely
        // live fallback but let the worker finish warming up for the next cue.
        timeout = Task { [weak self] in
            if !preview {
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled, let self, self.token == id else { return }
                self.finished = nil
                fallback()
            }
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, let self, self.token == id else { return }
            self.reset()
            if preview { fallback() }
        }
        rendering = Task { [weak self] in
            guard let self, self.token == id else { return }
            do {
                try prepare(name: name, pack: pack)
                guard let worker else { throw CocoaError(.fileReadUnknown) }
                let data = try await worker.render(text)
                guard token == id else { return }
                timeout?.cancel()
                timeout = nil
                rendering = nil
                guard self.finished != nil else { return } // Already delivered by the Mac voice.
                let audio = try AVAudioPlayer(data: data)
                audio.volume = Float(min(1, max(0, volume)))
                audio.delegate = self
                player = audio
                guard audio.play() else { throw CocoaError(.fileReadCorruptFile) }
                pack.playback = .idle
            } catch {
                guard token == id else { return }
                let pending = self.finished != nil
                reset()
                if pending { fallback() }
            }
        }
    }

    func stop() {
        token = UUID()
        timeout?.cancel()
        timeout = nil
        if let rendering {
            rendering.cancel()
            worker?.terminate()
            worker = nil
            self.rendering = nil
        }
        player?.stop()
        player = nil
        finished = nil
    }

    func reset() {
        stop()
        worker?.terminate()
        worker = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        complete(ObjectIdentifier(player))
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        complete(ObjectIdentifier(player))
    }

    private nonisolated func complete(_ id: ObjectIdentifier) {
        Task { @MainActor [weak self] in
            guard let self, let current = self.player, ObjectIdentifier(current) == id else { return }
            let done = self.finished
            self.stop()
            done?()
        }
    }
}
#endif
