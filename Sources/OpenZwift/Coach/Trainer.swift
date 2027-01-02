import Foundation
import Combine

@MainActor
final class Trainer: ObservableObject {
    @Published var enabled = false {
        didSet {
            if enabled { preloadVoice() } else { stop() }
        }
    }
    #if os(macOS) && arch(arm64)
    var voicePack: CoachVoicePack? { (speaker as? CoachSpeech)?.pack }
    func voicePackReady(previous: String) {
        loadVoices()
        if !live, !isSpeaking, previous.isEmpty, voiceID == previous,
           let voice = voices.first(where: { CoachVoicePack.name(for: $0.id) != nil }) {
            voiceID = voice.id
        } else {
            preloadVoice()
        }
    }

    func removeVoicePack() {
        guard let pack = voicePack else { return }
        if pack.selectedName(for: voiceID) != nil {
            silence()
            unloadVoice()
        }
        pack.remove()
        if !pack.installed, CoachVoicePack.name(for: voiceID) != nil { voiceID = "" }
        loadVoices()
    }
    #endif
    @Published private(set) var hint = ""
    let author = "MCP coach"
    @Published private(set) var status = "Waiting for a ride"
    @Published var speechEnabled: Bool {
        didSet {
            preferences?.set(speechEnabled, forKey: "coach.speech")
            if speechEnabled { preloadVoice() } else { silence(); unloadVoice() }
        }
    }
    @Published var voiceID: String {
        didSet {
            preferences?.set(voiceID, forKey: "coach.voice")
            if voiceID != oldValue {
                silence()
                unloadVoice()
                voiceUnavailable = false
                preloadVoice()
            }
        }
    }
    @Published var volume: Double {
        didSet {
            preferences?.set(volume, forKey: "coach.volume")
            if volume <= 0 { silence(); unloadVoice() }
            else if oldValue <= 0 { preloadVoice() }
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
    private var live = false
    private var until = 0.0
    #if os(macOS)
    private var id = UUID()
    private var lastTick = -Double.infinity
    private var published = false
    #endif

    init(bridge: TrainerBridge = .init(), speechAllowed: Bool = false,
         speech: CoachSpeechOutput? = nil, preferences: UserDefaults? = nil) {
        self.bridge = bridge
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
        // Preserve the saved choice if a model or system voice is temporarily missing.
        if !voiceID.isEmpty, !voices.contains(where: { $0.id == voiceID }) { voiceUnavailable = true }
    }

    func previewSpeech() {
        guard canPreview, !live else { return }
        speak(CoachSpeech.sample, as: .preview)
    }

    func stopPreview() {
        if previewing { silence() }
    }

    private func preloadVoice() {
        #if os(macOS) && arch(arm64)
        guard canPreview, !isSpeaking else { return }
        (speaker as? CoachSpeech)?.preloadVoice(voiceID)
        #endif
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
        let started = speaker.play(text, voiceID: voiceID, volume: volume, preview: type == .preview) { [weak self] in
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
        DispatchQueue.main.asyncAfter(deadline: .now() + (type == .preview ? 44 : 24)) { [weak self] in
            if self?.speechID == token { self?.silence() }
        }
    }

    func suspend() {
        silence()
        guard live else { return }
        live = false
        hint = ""
        status = "Paused"
        #if os(macOS)
        lastTick = -.infinity
        closeSession()
        #endif
    }

    #if os(macOS)
    private func closeSession() {
        guard published else { return }
        bridge.clear()
        published = false
        id = UUID()
    }
    #endif

    private func resetSession() {
        suspend()
        workoutVoice = WorkoutVoice()
        status = "Waiting for a ride"
    }

    func beginRide() {
        resetSession()
        // Keep the worker prepared during setup, even across a ride reset.
        preloadVoice()
    }

    func stop() {
        resetSession()
        unloadVoice()
    }

    func dismiss() {
        waitingHint = nil
        if spoken == .hint { silence() }
        hint = ""
    }

    func tick(ride: Ride, now: Double) {
        guard enabled else { return }
        if ride.finished { stop(); return }
        if !live { stopPreview() }
        live = true
        // Workout announcements follow the plan independently of MCP hints.
        if speechEnabled, speaker != nil, volume > 0, let instruction = workoutVoice.instruction(for: ride) {
            speak(instruction, as: .workout)
        }
        #if os(macOS)
        guard now - lastTick >= 1 else { return }
        lastTick = now
        if !hint.isEmpty && now >= until { dismiss() }
        do {
            try bridge.publish(CoachFrame(ride: ride, id: id))
            if !published { status = "MCP ready" }
            published = true
        } catch {
            closeSession()
            if !hint.isEmpty { dismiss() }
            status = "MCP unavailable"
            return
        }
        guard let cue = bridge.receive(id: id) else { return }
        if cue.message.isEmpty { dismiss(); return }
        hint = cue.message
        until = now + 20
        speak(WorkoutVoice.spokenHint(hint), as: .hint)
        #else
        if status != "Workout cues" { status = "Workout cues" }
        #endif
    }
}
