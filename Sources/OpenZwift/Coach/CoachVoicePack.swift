#if os(macOS) && arch(arm64)
import Combine
import Foundation

/// The signed app supplies the engine. Only the pinned Core ML data is downloaded.
@MainActor
final class CoachVoicePack: ObservableObject {
    static let source = URL(string: "https://github.com/gradium-ai/xn-ptts/releases/download/v0.10.2/phonon-31m-en-coreml.zip")!
    static let digest = "4019f3cda8e9922872243e5fdbcf33b359ff47f09b66050d7715f993450a4d14"
    static let bytes = 95_743_095
    static let choices = [("Juniper", "US"), ("Miles", "US"), ("Freya", "UK"), ("Hugh", "UK")]
    static let voices = choices.map { CoachVoice(id: "phonon." + $0.0, label: "Phonon · \($0.0) (\($0.1))") }
    static func name(for id: String) -> String? {
        choices.first { "phonon." + $0.0 == id }?.0
    }

    let helper: URL
    let directory: URL
    @Published private(set) var progress: Double?
    @Published private(set) var installed: Bool
    @Published private(set) var error: String?
    enum Playback { case idle, preparing, usedFallback, sampleFailed }
    @Published var playback = Playback.idle

    func selectedName(for id: String) -> String? {
        guard installed else { return nil }
        return id.isEmpty ? Self.choices.first?.0 : Self.name(for: id)
    }
    private var transfer: Task<Void, Never>?
    private var transferID = UUID()

    static func bundled() -> CoachVoicePack? {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/CoachVoice")
        guard #available(macOS 15, *), FileManager.default.isExecutableFile(atPath: helper.path) else { return nil }
        return CoachVoicePack(helper: helper, directory: URL.applicationSupportDirectory
            .appendingPathComponent("OpenZwift/Coach/phonon-31m-en-0.10.2", isDirectory: true))
    }

    init(helper: URL, directory: URL) {
        self.helper = helper
        self.directory = directory
        installed = FileManager.default.fileExists(atPath: directory.path)
    }

    func download(ready: @escaping @MainActor () -> Void) {
        guard transfer == nil, !installed else { return }
        let id = UUID()
        transferID = id
        progress = 0
        error = nil
        transfer = Task { [self] in
            defer {
                if transferID == id { transfer = nil; progress = nil }
            }
            do {
                let folder = directory.deletingLastPathComponent()
                let fm = FileManager.default
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                let scratch = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                         appropriateFor: folder, create: true)
                defer { try? fm.removeItem(at: scratch) }
                let archive = try await VoiceDownload.stage(from: Self.source, in: scratch, bytes: Self.bytes,
                                                           digest: Self.digest) { [weak self] value in
                    Task { @MainActor in
                        guard let self, self.transferID == id, let current = self.progress else { return }
                        self.progress = max(value, current)
                    }
                }
                try await Self.prepare(archive: archive, scratch: scratch, destination: directory, helper: helper)
                guard transferID == id else {
                    try? fm.removeItem(at: directory)
                    return
                }
                installed = true
                ready()
            } catch {
                if !Task.isCancelled { self.error = "Voice setup failed. Retry or use a Mac voice." }
            }
        }
    }

    func cancel() {
        transferID = UUID()
        transfer?.cancel()
        transfer = nil
        progress = nil
    }

    func remove() {
        guard installed else { return }
        do {
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
            installed = false
            playback = .idle
            error = nil
        } catch { self.error = "Couldn’t remove the voice pack." }
    }

    /// The caller verifies the exact ZIP before extraction. No executable comes from the archive.
    nonisolated static func prepare(archive: URL, scratch: URL, destination: URL, helper: URL) async throws {
        try await run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-x", "-k", archive.path, scratch.path])
        var models = scratch.appendingPathComponent("phonon-31m-en", isDirectory: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try models.setResourceValues(values)
        // Core ML caches by path. Moving the compiled models would make the
        // first workout cue pay the full compilation cost a second time.
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: models, to: destination)
        do {
            try await run(helper, [destination.path])
            try Task.checkCancellation()
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    private nonisolated static func run(_ executable: URL, _ arguments: [String]) async throws {
        try Task.checkCancellation()
        let child = Process()
        child.executableURL = executable
        child.arguments = arguments
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        try child.run()
        let deadline = ContinuousClock.now + .seconds(90)
        do {
            while child.isRunning {
                guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
                try await Task.sleep(for: .milliseconds(50))
            }
        } catch {
            if child.isRunning { child.terminate() }
            child.waitUntilExit()
            throw error
        }
        guard child.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
    }
}
#endif
