import Foundation
import XCTest
@testable import OpenZwift

@MainActor
private final class RecordedSpeech: CoachSpeechOutput {
    var voices = [CoachVoice(id: "test", label: "Test voice")]
    var messages: [String] = []
    var completions: [@MainActor @Sendable () -> Void] = []
    var volume = 0.0, voice = ""
    var previewing = false
    var stops = 0
    var available = true

    func play(_ text: String, voiceID: String, volume: Double, preview: Bool,
              finished: @escaping @MainActor @Sendable () -> Void) -> Bool {
        guard available else { return false }
        messages.append(text)
        voice = voiceID
        previewing = preview
        self.volume = volume
        completions.append(finished)
        return true
    }

    func stop() { stops += 1 }
}

final class CoachSpeechTests: XCTestCase {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    @MainActor
    func testNativePlaybackUnavailableInTests() async {
        let coach = Trainer(speechAllowed:true)
        coach.enabled = true
        XCTAssertFalse(coach.canPreview)
        XCTAssertFalse(coach.isSpeaking)
    }

    #if os(macOS) && arch(arm64)
    @MainActor
    func testFinishingVoiceSetupDoesNotInterruptAnActiveWorkoutOrChangeAnExplicitChoice() async {
        let output = RecordedSpeech()
        output.voices += CoachVoicePack.voices
        let coach = Trainer(bridge: .init(directory: directory), speech: output)
        coach.voicePackReady(previous: "")
        XCTAssertEqual(coach.voiceID, "phonon.Juniper")
        coach.voiceID = "test"
        coach.voicePackReady(previous: "")
        coach.voicePackReady(previous: "test")
        XCTAssertEqual(coach.voiceID, "test")
        coach.enabled = true
        let ride = Ride(rider: Rider(), source: .bluetooth, mode: .workout)
        coach.tick(ride: ride, now: 1)
        XCTAssertTrue(coach.isSpeaking)
        coach.voicePackReady(previous: "test")
        XCTAssertTrue(coach.isSpeaking)
        XCTAssertEqual(output.stops, 0)
        output.completions.last?()
        coach.voicePackReady(previous: "test")
        XCTAssertEqual(coach.voiceID, "test")
        coach.stop()
    }
    #endif

    private func cue(_ text: String) throws {
        let session = try XCTUnwrap(TrainerBridge(directory:directory).current())
        let value = CoachCue(ride:session.id, created: Date(), message: text)
        try JSONEncoder().encode(value).write(to: directory.appendingPathComponent("cue.json"))
    }

    @MainActor
    func testOptInPreferencesAndPreviewLifecycle() async throws {
        let output = RecordedSpeech()
        let key = "test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName:key))
        defer { store.removePersistentDomain(forName:key) }
        let coach = Trainer(speech:output, preferences:store)
        coach.loadVoices()
        coach.previewSpeech()
        XCTAssertTrue(output.messages.isEmpty)
        coach.enabled = true
        XCTAssertTrue(coach.speechEnabled)
        XCTAssertTrue(output.messages.isEmpty)
        coach.voiceID = "test"
        coach.volume = 0.45
        coach.previewSpeech()
        XCTAssertEqual(output.messages, [CoachSpeech.sample])
        XCTAssertTrue(coach.previewing && coach.isSpeaking)
        XCTAssertEqual(output.voice,"test")
        XCTAssertTrue(output.previewing)
        XCTAssertEqual(output.volume,0.45)
        coach.stopPreview()
        XCTAssertFalse(coach.isSpeaking)
        coach.previewSpeech()
        output.completions.first?() // Late cancellation must not unduck the newer sample.
        XCTAssertTrue(coach.isSpeaking)
        coach.speechEnabled = false
        XCTAssertFalse(coach.isSpeaking)
        coach.previewSpeech()
        XCTAssertEqual(output.messages.count,2)
        let reopened = Trainer(speech:output, preferences:store)
        XCTAssertFalse(reopened.enabled)
        XCTAssertFalse(reopened.speechEnabled)
        XCTAssertEqual(reopened.volume,0.45)
        XCTAssertEqual(reopened.voiceID,"test")
        reopened.enabled = true
        reopened.speechEnabled = true
        reopened.previewSpeech()
        reopened.suspend()
        XCTAssertFalse(reopened.isSpeaking)
        XCTAssertEqual(output.stops,3)
        output.available = false
        reopened.previewSpeech()
        XCTAssertTrue(reopened.voiceUnavailable)
        XCTAssertFalse(reopened.isSpeaking)
    }

    @MainActor
    func testTemporarilyUnavailableVoiceDoesNotResetSelection() async {
        let output = RecordedSpeech()
        let coach = Trainer(speech: output)
        coach.voiceID = "test"
        let choices = output.voices
        output.voices = []
        coach.loadVoices()
        XCTAssertEqual(coach.voiceID, "test")
        XCTAssertTrue(coach.voiceUnavailable)
        output.voices = choices
        coach.loadVoices()
        XCTAssertFalse(coach.voiceUnavailable)
        XCTAssertEqual(coach.voiceID, "test")
    }

    @MainActor
    func testMCPDismissalAndLateCompletions() async throws {
        let output = RecordedSpeech()
        let coach = Trainer(bridge: .init(directory:directory), speech:output)
        var ride = Ride(rider:Rider(),source:.bluetooth,mode:.free)
        ride.advance(seconds:32,sample:SensorSample(watts:183,rpm:85))
        coach.tick(ride:ride,now:0)
        XCTAssertTrue(output.messages.isEmpty)
        coach.enabled = true
        coach.tick(ride:ride,now:1)
        XCTAssertTrue(output.messages.isEmpty)
        try cue("Average 183 W.")
        coach.tick(ride:ride,now:2)
        XCTAssertEqual(output.messages.first, "Average 183 watts.")
        XCTAssertEqual(output.messages.count,1)
        try cue("Ride at 90 rpm for 20s.")
        coach.tick(ride:ride,now:3)
        XCTAssertEqual(coach.author,"MCP coach")
        XCTAssertEqual(coach.hint,"Ride at 90 rpm for 20s.")
        XCTAssertEqual(output.messages.last,"Ride at 90 R P M for 20 seconds.")
        output.completions.first?()
        XCTAssertTrue(coach.isSpeaking)
        try cue("")
        coach.tick(ride:ride,now:4)
        XCTAssertFalse(coach.isSpeaking)
        XCTAssertTrue(coach.hint.isEmpty)
        try cue("Relax your hands.")
        coach.tick(ride:ride,now:5)
        coach.dismiss()
        XCTAssertFalse(coach.isSpeaking)
        coach.speechEnabled = false
        try cue("Spin easily.")
        coach.tick(ride:ride,now:6)
        XCTAssertEqual(coach.hint,"Spin easily.")
        XCTAssertEqual(output.messages.count,3)
        coach.speechEnabled = true
        coach.tick(ride:ride,now:7)
        XCTAssertEqual(output.messages.count,3)
        try cue("Cadence is smooth.")
        coach.tick(ride:ride,now:8)
        XCTAssertTrue(coach.isSpeaking)
        coach.enabled = false
        XCTAssertFalse(coach.isSpeaking)
        XCTAssertNil(TrainerBridge(directory:directory).current())
    }

    @MainActor
    func testWorkoutTransitionsStayTimelyAndRespectBias() async throws {
        let start = ProcessInfo.processInfo.systemUptime
        let output = RecordedSpeech()
        let coach = Trainer(bridge:.init(directory:directory), speech:output)
        coach.enabled = true
        let blocks: [Interval] = [.init("Warm up",60,60), .init("Build",90,90), .init("Sprint",5,130)]
        var ride = Ride(rider:Rider(ftp:200),source:.bluetooth,mode:.workout,
                        workout:Workout(name:"Steps",blocks:blocks))
        let sample = SensorSample(watts:120,rpm:85)
        coach.tick(ride:ride,now: start + 1)
        XCTAssertFalse(output.previewing)
        XCTAssertEqual(output.messages.last,"Warm up. Target 120 watts for 1 minute.")
        try cue("Hold 120 W.")
        coach.tick(ride:ride,now: start + 2)
        XCTAssertEqual(output.messages.count,1)
        output.completions.last?()
        XCTAssertEqual(output.messages.last,"Hold 120 watts.")
        ride.shift(1)
        ride.advance(seconds:50,sample:sample)
        coach.tick(ride:ride,now: start + 51)
        XCTAssertEqual(output.messages.last,"In 10 seconds, the target changes to 189 watts.")
        coach.suspend()
        XCTAssertFalse(coach.isSpeaking)
        coach.tick(ride:ride,now: start + 52)
        XCTAssertEqual(output.messages.count,3)
        ride.advance(seconds:10,sample:sample)
        coach.tick(ride:ride,now: start + 62)
        XCTAssertEqual(output.messages.last,"Build. Target 189 watts for 1 minute and 30 seconds.")
        try cue("Keep shoulders loose.")
        coach.tick(ride:ride,now: start + 63)
        let delayed = output.completions.last
        ride.skip()
        coach.tick(ride:ride,now: start + 63.1)
        XCTAssertEqual(output.messages.last,"273 watts for 5 seconds.")
        delayed?()
        XCTAssertTrue(coach.isSpeaking)
        coach.stop()
        output.completions.last?()
        XCTAssertFalse(coach.isSpeaking)
        XCTAssertEqual(output.messages.count,5)
    }

    @MainActor
    func testNoClientMeansNoCoachingDuringFreeRide() async throws {
        let output = RecordedSpeech()
        let coach = Trainer(bridge: .init(directory: directory), speech: output)
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        coach.enabled = true
        for _ in 0..<20 {
            ride.advance(seconds: 31, sample: SensorSample(watts: 190, rpm: 56))
            coach.tick(ride: ride, now: ride.elapsed)
            XCTAssertTrue(coach.hint.isEmpty)
        }
        XCTAssertTrue(output.messages.isEmpty)
        XCTAssertFalse(coach.isSpeaking)
        coach.stop()
    }

    func testSelfPacedStepAndTransition() {
        var voice = WorkoutVoice()
        var ride = Ride(rider:Rider(),source:.demo,mode:.twenty)
        ride.index = 3
        _ = voice.instruction(for:ride)
        ride.blockElapsed = 290
        XCTAssertEqual(voice.instruction(for:ride),"Your self-paced effort starts in 10 seconds.")
        XCTAssertNil(voice.instruction(for:ride))
        ride.index = 4
        ride.blockElapsed = 0
        XCTAssertTrue(voice.instruction(for:ride)?.contains("Self-paced effort for 20 minutes") == true)
    }
}
