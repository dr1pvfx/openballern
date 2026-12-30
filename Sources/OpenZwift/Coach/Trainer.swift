import Foundation
import Combine

@MainActor
final class Trainer: ObservableObject {
    @Published var enabled = false {
        didSet { if !enabled { stop() } }
    }
    @Published var automatic = true {
        didSet { if !automatic { dismiss() } }
    }
    #if os(macOS) && arch(arm64)
    @Published var onDevice: Bool {
        didSet {
            guard oldValue != onDevice else { return }
            stop()
            preferences?.set(onDevice, forKey: "coach.onDevice")
        }
    }
    let model: CoachModel
    var voicePack: CoachVoicePack? { (speaker as? CoachSpeech)?.pack }
    func voicePackReady(previous: String) {
        loadVoices()
        guard !live, !isSpeaking, voiceID == previous,
              let voice = voices.first(where: { CoachVoicePack.name(for: $0.id) != nil }) else { return }
        voiceID = voice.id
    }
    @Published private(set) var question: CoachQuestion?
    @Published private(set) var rideComparison: String?
    private var localTask: Task<Void, Never>?
    private var localResult: (CoachRequest, CoachMessage?)?
    private var localStarted = 0.0
    private var lastFeeling: CoachRequest.Feeling?
    private var followUpAt: Double?
    private(set) var memory = CoachMemory()
    private var requestMode = Mode.free
    private var requestBias = 0
    private var lastCheck = -Double.infinity
    private var clickCooldown = 0.0
    #endif
    @Published var minutes = 3
    @Published private(set) var hint = ""
    @Published private(set) var author = ""
    @Published private(set) var status = "Waiting for a ride"
    @Published var speechEnabled: Bool {
        didSet {
            preferences?.set(speechEnabled, forKey: "coach.speech")
            if !speechEnabled { silence(); unloadVoice() }
        }
    }
    @Published var voiceID: String {
        didSet {
            preferences?.set(voiceID, forKey: "coach.voice")
            if voiceID != oldValue { silence(); unloadVoice() }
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
    private var published = false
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
        #if os(macOS) && arch(arm64)
        model = CoachModel(checkInstallation: !testing, preferences: defaults)
        onDevice = defaults?.bool(forKey: "coach.onDevice") ?? false
        #endif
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

    private func unloadVoice() {
        #if os(macOS) && arch(arm64)
        (speaker as? CoachSpeech)?.unloadVoice()
        #endif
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
        // Clear speaking state even if the system voice is removed or
        // the audio route disappears without a delegate callback.
        DispatchQueue.main.asyncAfter(deadline: .now() + 24) { [weak self] in
            if self?.speechID == token { self?.silence() }
        }
    }

    private func cancelRequest() {
        #if os(macOS) && arch(arm64)
        localTask?.cancel()
        localTask = nil
        localResult = nil
        if question != nil {
            clickCooldown = ProcessInfo.processInfo.systemUptime + 1
            question = nil
        }
        #endif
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
        #if os(macOS) && arch(arm64)
        clearDifficulty()
        #endif
        id = UUID()
        cancelRequest()
        hint = ""
        status = "Paused"
        lastTick = -.infinity
        #if os(macOS)
        if published { bridge.clear(); published = false }
        #endif
    }

    func stop() {
        suspend()
        unloadVoice()
        #if os(macOS) && arch(arm64)
        model.unload()
        lastCheck = -.infinity
        lastFeeling = nil
        memory = CoachMemory(past: memory.past)
        #endif
        workoutVoice = WorkoutVoice()
        next = 30
        status = "Waiting for a ride"
    }

    func dismiss() {
        #if os(macOS) && arch(arm64)
        clearDifficulty()
        #endif
        cancelRequest()
        silence()
        hint = ""
    }

    private func show(_ text: String, from source: String) {
        #if os(macOS) && arch(arm64)
        rideComparison = nil
        #endif
        hint = String(text.prefix(160))
        author = source
        until = ProcessInfo.processInfo.systemUptime + 20
        if speechEnabled && speaker != nil { speak(WorkoutVoice.spokenHint(hint), as: .hint) }
    }

    func tick(ride: Ride, now: Double, interactive: Bool = true, canAdjust: Bool = true) {
        guard enabled else { return }
        if ride.finished { stop(); return }
        if !live { stopPreview() }
        live = true
        #if os(macOS)
        // A slow CLI reply may describe a previous step, even between
        // one-second mailbox updates. Drop it on a skip or target change.
        if task != nil, requestStep != ride.index || requestTarget != ride.target { cancelRequest() }
        #endif
        #if os(macOS) && arch(arm64)
        if onDevice {
            updateLocal(ride: ride, now: now, interactive: interactive, canAdjust: canAdjust)
        }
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
        #if os(macOS) && arch(arm64)
        if onDevice {
            if automatic { requestLocal(ride: ride, now: now, interactive: interactive) }
            return
        }
        #endif
        let frame = CoachFrame(ride: ride, id: id)
        #if os(macOS)
        do { try bridge.publish(frame); published = true }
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
        When targetW is present, ERG adjusts resistance automatically. Never urge more power or a gear change.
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

#if os(macOS) && arch(arm64)
extension Trainer {
    func prepare(ride: Ride, library: Library, before: Date = Date(), excluding: UUID? = nil) {
        stop()
        memory = CoachMemory(past: CoachHistory(ride: ride, library: library, before: before, excluding: excluding))
    }

    func selectModel(_ choice: CoachWeights) {
        guard choice != model.weights, model.progress == nil else { return }
        invalidateLocalCue()
        model.select(choice)
    }

    private func clearDifficulty() {
        followUpAt = nil
        if lastFeeling == .tooHard { lastFeeling = nil }
    }

    private func followUp(_ ride: Ride) {
        lastFeeling = .tooHard
        // Leave time for the confirmation or receipt, using the active ride clock.
        followUpAt = ride.elapsed + 12
    }

    private func requestLocal(ride: Ride, now: Double, interactive: Bool) {
        let elapsed = Int(ride.elapsed)
        guard localTask == nil, question == nil else { return }
        if let followUpAt {
            if !matches(ride) { clearDifficulty() }
            else if ride.elapsed < followUpAt { return }
        }
        let due = elapsed >= next || followUpAt != nil
        // A settled work block or sustained difficulty can warrant a check
        // before the next routine cue. Leave quiet space after an answer.
        let checkDue = interactive && ride.mode == .workout && ride.elapsed - lastCheck >= 90 &&
            ride.blockElapsed >= 30 && (ride.current.map { Double($0.seconds) - ride.blockElapsed >= 45 } ?? false)
        let newEffort = checkDue && requestStep != ride.index && (ride.target ?? 0) * 4 > ride.rider.ftp * 3
        let changed = memory.pendingChange(in: ride) != nil
        guard due || newEffort || changed || (checkDue && CoachRequest.struggling(ride)) else { return }
        // Avoid talking over interval instructions and ten-second warnings.
        if let block = ride.current, block.seconds >= 25,
           ride.blockElapsed < 8 || Double(block.seconds) - ride.blockElapsed <= 15 { return }
        let request = CoachRequest(ride: ride, feeling: lastFeeling, memory: memory,
                                   ask: interactive && (newEffort || changed || ride.elapsed - lastCheck >= Double(minutes * 120)))
        requestMode = ride.mode
        requestBias = ride.bias
        requestStep = ride.index
        requestTarget = ride.target
        next = elapsed + minutes * 60
        localStarted = now
        guard model.installed else {
            present(request, message: nil, ride: ride, now: now, interactive: interactive)
            return
        }
        status = "Reading this ride locally"
        localTask = Task(priority: .utility) { [weak self, model] in
            let message = try? await model.generate(request)
            guard !Task.isCancelled else { return }
            // Only publish on a fresh game tick, after revalidating the ride.
            self?.localResult = (request, message)
        }
    }

    private func matches(_ ride: Ride) -> Bool {
        !ride.finished && requestStep == ride.index && requestTarget == ride.target &&
            requestMode == ride.mode && requestBias == ride.bias
    }

    func invalidateLocalCue() {
        guard onDevice, localTask != nil || !hint.isEmpty || followUpAt != nil else { return }
        dismiss()
    }

    private func updateLocal(ride: Ride, now: Double, interactive: Bool, canAdjust: Bool) {
        guard localTask != nil || !hint.isEmpty else { return }
        guard matches(ride) else { invalidateLocalCue(); return }
        if let question {
            guard interactive, now < until else {
                let unanswered = interactive && lastFeeling == .tooHard
                dismiss()
                if unanswered { followUp(ride) }
                return
            }
            if case .confirm = question.stage, !canAdjust { dismiss(); return }
        }
        guard localTask != nil else { return }
        guard localResult != nil || now - localStarted >= 12 else { return }
        let result = now - localStarted < 12 ? localResult : nil
        cancelRequest()
        let changed = memory.pendingChange(in: ride) != nil
        let fresh = CoachRequest(ride: ride, feeling: lastFeeling, memory: memory,
                                 ask: interactive && (changed || result?.0.checkIn != false))
        let valid = result?.0.concern == fresh.concern && result?.0.manualChange == fresh.manualChange &&
            ride.watts > 0 && ride.rpm != 0
        present(fresh, message: valid ? result?.1 : nil, ride: ride, now: now, interactive: interactive)
    }

    private func present(_ request: CoachRequest, message: CoachMessage?, ride: Ride, now: Double, interactive: Bool) {
        if followUpAt != nil { clearDifficulty() }
        let cue = message?.text ?? request.fallback
        memory.record(cue, change: request.manualChange)
        status = message != nil ? "On this Mac" : (model.installed ? "Basic cue · on device" : "Basic cues · no model")
        let source = message != nil ? "\(model.weights.title) · on device" : "Basic · on device"
        if interactive, request.checkIn, ride.watts > 0, ride.rpm != 0,
           ride.current.map({ Double($0.seconds) - ride.blockElapsed > 35 }) ?? true {
            lastCheck = ride.elapsed
            ask(.check, text: "\(cue) Does this effort feel right?", now: now, source: source)
        } else {
            show(cue, from: source)
        }
        rideComparison = request.comparisonLine
    }

    private func ask(_ stage: CoachQuestion.Stage, text: String, now: Double, source: String = "Coach · check-in") {
        question = .init(stage: stage, shown: now)
        show(text, from: source)
        until = now + 20
    }

    func takesClick(at now: Double) -> Bool {
        question != nil || now < clickCooldown
    }

    /// The caller still owns the ride and its normal FTMS safety gates.
    func answer(_ id: UUID, right: Bool, ride: Ride, now: Double, canAdjust: Bool) -> CoachAdjustment? {
        guard enabled, automatic, onDevice, live, let question, question.id == id else { return nil }
        guard now < until, matches(ride) else { dismiss(); return nil }
        // Drain repeated presses and a second pod's near-simultaneous event.
        guard now - question.shown >= 0.65 else { return nil }
        clickCooldown = now + 0.8
        self.question = nil
        switch question.stage {
        case .check:
            if right {
                lastFeeling = .comfortable
                show("Good. Keep that rhythm and let your shoulders relax.", from: "Local coach")
            } else {
                ask(.difficulty, text: "How are you feeling at this effort?", now: now)
            }
        case .difficulty:
            let feeling: CoachRequest.Feeling = right ? .tooEasy : .tooHard
            lastFeeling = feeling
            let acknowledgment = right ? "" : "That felt too hard. Pause if needed. "
            if canAdjust, let change = CoachAdjustment(ride: ride, feeling: feeling) {
                ask(.confirm(change), text: acknowledgment + change.question, now: now)
            } else {
                let reason = ride.target == nil ? "Choose a pace that feels sustainable." :
                    "Let ERG follow the plan. There’s no need to chase watts."
                if !right { followUp(ride) }
                show(right ? reason : "That felt too hard. Space pauses the ride if you need a break.", from: "Local coach")
            }
        case .confirm(let offer):
            guard right, canAdjust, let lastFeeling,
                  CoachAdjustment(ride: ride, feeling: lastFeeling) == offer else {
                if self.lastFeeling == .tooHard { followUp(ride) }
                show("Workout intensity unchanged.", from: "Local coach")
                return nil
            }
            return offer
        }
        return nil
    }

    func applied(_ ride: Ride) {
        if ride.bias < requestBias { followUp(ride) }
        requestBias = ride.bias
        requestTarget = ride.target
        if let target = ride.target {
            show("Workout now at \(100 + ride.bias)%. ERG target \(target) W.", from: "Local coach")
        }
    }
}
#endif
