import Foundation
import Combine

@MainActor
final class Trainer: ObservableObject {
    @Published var enabled = false {
        didSet { if !enabled { stop() } }
    }
    @Published var automatic = true {
        didSet { if !automatic { cancelRequest() } }
    }
    @Published var minutes = 3
    @Published private(set) var hint = ""
    @Published private(set) var author = ""
    @Published private(set) var status = "Waiting for a ride"
    @Published var speechEnabled: Bool {
        didSet {
            preferences?.set(speechEnabled, forKey: "coach.speech")
            if !speechEnabled { silence() }
        }
    }
    @Published var voiceID: String {
        didSet {
            preferences?.set(voiceID, forKey: "coach.voice")
            if voiceID != oldValue { silence() }
        }
    }
    @Published var volume: Double {
        didSet {
            preferences?.set(volume, forKey: "coach.volume")
            if volume <= 0 { silence() }
        }
    }
    @Published private(set) var isSpeaking = false
    @Published private(set) var voices: [CoachVoice] = []
    @Published private(set) var voiceUnavailable = false
    private let preferences: UserDefaults?
    private let speaker: CoachSpeechOutput?
    private enum Spoken { case preview, workout, hint }
    private var spoken: Spoken?
    private var speechID = UUID()
    private var waitingHint: String?
    private var workoutVoice = WorkoutVoice()
    var previewing: Bool { spoken == .preview }
    var canPreview: Bool { enabled && speechEnabled && speaker != nil && volume > 0 }
    private let bridge: TrainerBridge
    private let executable: URL?
    private var id = UUID()
    private var lastTick = -Double.infinity
    private var next = 30
    private var until = 0.0
    #if os(macOS)
    private var task: Process?
    private var requestStep = 0
    private var requestTarget: Int?
    #endif
    private var live = false

    nonisolated static var installedCLI: URL? {
        #if os(macOS)
        let options = [
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/Applications/Codex.app/Contents/Resources/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex"
        ]
        return options.first(where: { FileManager.default.isExecutableFile(atPath: $0) }).map(URL.init(fileURLWithPath:))
        #else
        return nil
        #endif
    }

    init(bridge: TrainerBridge = .init(), executable: URL? = Trainer.installedCLI,
         speechAllowed: Bool = false, speech: CoachSpeechOutput? = nil, preferences: UserDefaults? = nil) {
        self.bridge = bridge
        self.executable = executable
        let process = ProcessInfo.processInfo
        let testing = process.environment["XCTestConfigurationFilePath"] != nil ||
            process.environment["CI"] != nil || process.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1" ||
            process.processName == "xctest" || NSClassFromString("XCTestCase") != nil
        let native = speechAllowed && speech == nil && !testing
        speaker = speech ?? (native ? CoachSpeech() : nil)
        let defaults = preferences ?? (native ? UserDefaults.standard : nil)
        self.preferences = defaults
        speechEnabled = defaults?.object(forKey:"coach.speech") as? Bool ?? true
        voiceID = defaults?.string(forKey:"coach.voice") ?? ""
        volume = min(1, max(0, defaults?.object(forKey:"coach.volume") as? Double ?? 0.8))
    }

    func loadVoices() {
        voices = speaker?.voices ?? []
        voiceUnavailable = speaker != nil && voices.isEmpty
        if !voiceID.isEmpty, !voices.contains(where: { $0.id == voiceID }) { voiceID = "" }
    }

    func previewSpeech() {
        guard canPreview, !live else { return }
        speak(CoachSpeech.sample, as: .preview)
    }

    func stopPreview() {
        if previewing { silence() }
    }

    private func silence() {
        waitingHint = nil
        guard spoken != nil else { return }
        speechID = UUID()
        spoken = nil
        speaker?.stop()
        isSpeaking = false
    }

    private func speak(_ text: String, as type: Spoken) {
        guard enabled, speechEnabled, volume > 0, let speaker, !text.isEmpty else { return }
        if type == .hint && spoken == .workout {
            // A new step takes priority. At most one fresh message can follow.
            waitingHint = text
            return
        }
        silence()
        let token = UUID()
        speechID = token
        spoken = type
        isSpeaking = true
        let started = speaker.play(text, voiceID:voiceID, volume:volume) { [weak self] in
            guard let self, self.speechID == token else { return }
            self.speechID = UUID()
            self.spoken = nil
            self.isSpeaking = false
            let pending = self.waitingHint
            self.waitingHint = nil
            if let pending, self.live, ProcessInfo.processInfo.systemUptime < self.until {
                self.speak(pending, as: .hint)
            }
        }
        voiceUnavailable = !started
        guard started else { silence(); return }
        // Release game audio ducking even if the system voice is removed or
        // the audio route disappears without a delegate callback.
        DispatchQueue.main.asyncAfter(deadline: .now() + 24) { [weak self] in
            if self?.speechID == token { self?.silence() }
        }
    }

    private func cancelRequest() {
        #if os(macOS)
        guard let task else { return }
        self.task = nil
        if task.isRunning { task.terminate() }
        if live { status = "Waiting for a cue" }
        #endif
    }

    func suspend() {
        silence()
        guard live else { return }
        live = false
        id = UUID()
        cancelRequest()
        hint = ""
        status = "Paused"
        lastTick = -.infinity
        #if os(macOS)
        bridge.clear()
        #endif
    }

    func stop() {
        suspend()
        workoutVoice = WorkoutVoice()
        next = 30
        status = "Waiting for a ride"
    }

    func dismiss() {
        cancelRequest()
        silence()
        hint = ""
    }

    private func show(_ text: String, from source: String) {
        hint = String(text.prefix(160))
        author = source
        until = ProcessInfo.processInfo.systemUptime + 20
        if speechEnabled && speaker != nil { speak(WorkoutVoice.spokenHint(hint), as: .hint) }
    }

    func tick(ride: Ride, now: Double) {
        guard enabled else { return }
        if ride.finished { stop(); return }
        if !live { stopPreview() }
        live = true
        #if os(macOS)
        // A slow CLI reply may describe a previous step, even between
        // one-second mailbox updates. Drop it on a skip or target change.
        if task != nil, requestStep != ride.index || requestTarget != ride.target { cancelRequest() }
        #endif
        if speechEnabled, speaker != nil, volume > 0, let instruction = workoutVoice.instruction(for:ride) {
            speak(instruction, as:.workout)
        }
        guard now - lastTick >= 1 else { return }
        lastTick = now
        if !hint.isEmpty && now >= until {
            hint = ""
            waitingHint = nil
            if spoken == .hint { silence() }
        }
        let frame = CoachFrame(ride: ride, id: id)
        #if os(macOS)
        do { try bridge.publish(frame) }
        catch { status = "MCP unavailable on this Mac" }
        if let cue = bridge.receive(id: id) {
            cancelRequest()
            if cue.message.isEmpty { dismiss() }
            else { show(cue.message, from: "Codex chat") }
            next = frame.elapsed + minutes * 60
        }
        guard automatic, frame.elapsed >= next, task == nil else { return }
        next = frame.elapsed + minutes * 60
        requestStep = ride.index
        requestTarget = frame.targetW
        request(frame)
        #else
        guard automatic, frame.elapsed >= next else { return }
        next = frame.elapsed + minutes * 60
        status = "On-device coaching"
        show(frame.localCue, from: "Local coach")
        #endif
    }

    #if os(macOS)
    private func request(_ frame: CoachFrame) {
        guard let executable, let json = try? JSONEncoder().encode(frame),
              let info = String(data: json, encoding: .utf8) else { fallback(frame); return }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let result = work.appendingPathComponent("hint.txt")
        let requestID = id
        let child = Process()
        let pipe = Pipe()
        child.executableURL = executable
        child.arguments = ["exec", "--ephemeral", "--ignore-user-config", "--skip-git-repo-check",
                           "--sandbox", "read-only", "-C", work.path, "-o", result.path, "-"]
        child.currentDirectoryURL = work
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        child.standardInput = pipe
        let prompt = """
        Return one cycling cue of at most 140 characters as plain English text. No tools, links or formatting.
        Use only these numeric indoor cycling metrics. Recent samples are averages, oldest first. Mention
        one relevant observation (target vs actual, cadence, pacing, next interval) and one practical cue.
        Never prescribe higher load, diagnose conditions, urge pushing through, or claim to operate equipment.
        If stopped or struggling encourage rest. Avoid heart-rate prescriptions. Never ask a question.
        \(info)
        """
        child.terminationHandler = { [weak self] process in
            let value = try? String(contentsOf: result, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            try? FileManager.default.removeItem(at: work)
            Task { @MainActor in
                guard let self, self.id == requestID, self.task === process, self.live else { return }
                self.task = nil
                guard self.automatic, self.enabled else { return }
                if process.terminationStatus == 0, let value, (1...160).contains(value.count),
                   value.rangeOfCharacter(from: .controlCharacters) == nil {
                    self.status = "Codex connected"
                    self.show(value, from: "Codex")
                } else { self.fallback(frame) }
            }
        }
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false,
                                                   attributes: [.posixPermissions: 0o700])
            try child.run()
            task = child
            status = "Codex is reading the ride"
            DispatchQueue.global(qos: .utility).async {
                try? pipe.fileHandleForWriting.write(contentsOf: Data(prompt.utf8))
                try? pipe.fileHandleForWriting.close()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 45) { [weak child] in
                if let child, child.isRunning { child.terminate() }
            }
        } catch {
            try? FileManager.default.removeItem(at: work)
            fallback(frame)
        }
    }

    private func fallback(_ frame: CoachFrame) {
        status = "Codex unavailable · local cues"
        show(frame.localCue, from: "Local coach")
    }
    #endif

}
