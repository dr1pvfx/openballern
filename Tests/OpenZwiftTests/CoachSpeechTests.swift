import Foundation
import XCTest
@testable import OpenZwift

@MainActor
private final class RecordedSpeech: CoachSpeechOutput {
    var voices = [CoachVoice(id: "test", label: "Test voice")]
    var messages: [String] = []
    var completions: [@MainActor @Sendable () -> Void] = []
    var volume = 0.0, voice = ""
    var stops = 0
    var available = true

    func play(_ text: String, voiceID: String, volume: Double, finished: @escaping @MainActor @Sendable () -> Void) -> Bool {
        guard available else { return false }
        messages.append(text)
        voice = voiceID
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
        let coach = Trainer(executable:nil, speechAllowed:true)
        coach.enabled = true
        XCTAssertFalse(coach.canPreview)
        XCTAssertFalse(coach.isSpeaking)
    }

    #if os(macOS) && arch(arm64)
    @MainActor
    func testFinishingVoiceSetupDoesNotInterruptAnActiveWorkoutOrChangeAnExplicitChoice() async {
        let output = RecordedSpeech()
        output.voices += CoachVoicePack.voices
        let coach = Trainer(bridge: .init(directory: directory), executable: nil, speech: output)
        coach.voicePackReady(previous: "")
        XCTAssertEqual(coach.voiceID, "phonon.Juniper")
        coach.voiceID = "test"
        coach.voicePackReady(previous: "")
        XCTAssertEqual(coach.voiceID, "test")
        coach.enabled = true
        coach.automatic = false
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
        let coach = Trainer(executable:nil, speech:output, preferences:store)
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
        let reopened = Trainer(executable:nil, speech:output, preferences:store)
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
    func testLocalFallbackMCPDismissalAndLateCompletions() async throws {
        let output = RecordedSpeech()
        let coach = Trainer(bridge: .init(directory:directory), executable:nil, speech:output)
        var ride = Ride(rider:Rider(),source:.bluetooth,mode:.free)
        ride.advance(seconds:32,sample:SensorSample(watts:183,rpm:85))
        coach.tick(ride:ride,now:0)
        XCTAssertTrue(output.messages.isEmpty)
        coach.enabled = true
        coach.tick(ride:ride,now:1)
        XCTAssertEqual(coach.author,"Local coach")
        XCTAssertTrue(output.messages.first?.contains("183 watts") == true)
        coach.tick(ride:ride,now:2)
        XCTAssertEqual(output.messages.count,1)
        try cue("Ride at 90 rpm for 20s.")
        coach.tick(ride:ride,now:3)
        XCTAssertEqual(coach.author,"Codex chat")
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
        let output = RecordedSpeech()
        let coach = Trainer(bridge:.init(directory:directory), executable:nil, speech:output)
        coach.enabled = true
        coach.automatic = false
        let blocks: [Interval] = [.init("Warm up",60,60), .init("Build",90,90), .init("Sprint",5,130)]
        var ride = Ride(rider:Rider(ftp:200),source:.bluetooth,mode:.workout,
                        workout:Workout(name:"Steps",blocks:blocks))
        let sample = SensorSample(watts:120,rpm:85)
        coach.tick(ride:ride,now:1)
        XCTAssertEqual(output.messages.last,"Warm up. Settle at 120 watts for 1 minute.")
        try cue("Hold 120 W.")
        coach.tick(ride:ride,now:2)
        XCTAssertEqual(output.messages.count,1)
        output.completions.last?()
        XCTAssertEqual(output.messages.last,"Hold 120 watts.")
        ride.shift(1)
        ride.advance(seconds:50,sample:sample)
        coach.tick(ride:ride,now:51)
        XCTAssertEqual(output.messages.last,"In 10 seconds, aim for 189 watts.")
        coach.suspend()
        XCTAssertFalse(coach.isSpeaking)
        coach.tick(ride:ride,now:52)
        XCTAssertEqual(output.messages.count,3)
        ride.advance(seconds:10,sample:sample)
        coach.tick(ride:ride,now:62)
        XCTAssertEqual(output.messages.last,"Build. Settle at 189 watts for 1 minute and 30 seconds.")
        try cue("Keep shoulders loose.")
        coach.tick(ride:ride,now:63)
        let delayed = output.completions.last
        ride.skip()
        coach.tick(ride:ride,now:63.1)
        XCTAssertEqual(output.messages.last,"273 watts for 5 seconds.")
        delayed?()
        XCTAssertTrue(coach.isSpeaking)
        coach.stop()
        output.completions.last?()
        XCTAssertFalse(coach.isSpeaking)
        XCTAssertEqual(output.messages.count,5)
    }

    @MainActor
    func testAutomaticResultViaLocalStub() async throws {
        // This fixture never launches the installed CLI or contacts a service.
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let fake = directory.appendingPathComponent("fake-codex")
        try Data("#!/bin/sh\n/bin/cat >/dev/null\nprintf 'Steady at 190 W.' >hint.txt\n".utf8).write(to:fake)
        try FileManager.default.setAttributes([.posixPermissions:0o700], ofItemAtPath:fake.path)
        let output = RecordedSpeech()
        let coach = Trainer(bridge:.init(directory:directory), executable:fake, speech:output)
        var ride = Ride(rider:Rider(),source:.bluetooth,mode:.free)
        ride.advance(seconds:32,sample:SensorSample(watts:190,rpm:85))
        coach.enabled = true
        coach.tick(ride:ride,now:1)
        for _ in 0..<200 where output.messages.isEmpty { try await Task.sleep(nanoseconds:10_000_000) }
        XCTAssertEqual(coach.author,"Codex")
        XCTAssertEqual(output.messages,["Steady at 190 watts."])
        output.completions.last?()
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
        XCTAssertTrue(voice.instruction(for:ride)?.contains("sustain for 20 minutes") == true)
    }
}
