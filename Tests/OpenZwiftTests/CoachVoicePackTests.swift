#if os(macOS) && arch(arm64)
import XCTest
@testable import OpenZwift

final class CoachVoicePackTests: XCTestCase {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    @MainActor
    func testSpokenTargetsAndPlainTextFraming() async {
        XCTAssertEqual(CoachVoiceWorker.spoken(CoachSpeech.sample),
                       "Next up, two minutes at one hundred and eighty watts.")
        XCTAssertEqual(CoachVoiceWorker.spoken("Build.\n215 watts\r\nfor 1 minute and 30 seconds."),
                       "Build. two hundred and fifteen watts for one minute and thirty seconds.")
        XCTAssertEqual(CoachVoiceWorker.spoken(WorkoutVoice.spokenHint("82 rpm, 2.05 W/kg.")),
                       "eighty-two revolutions per minute, two point zero five watts per kilogram.")
        XCTAssertEqual(CoachVoiceWorker.spoken("Relax.\0\n   Breathe."), "Relax. Breathe.")
        XCTAssertEqual(CoachVoiceWorker.spoken(WorkoutVoice.spokenHint("Workout now at 95%. ERG target 180 W.")),
                       "Workout now at ninety-five percent. E R G target one hundred and eighty watts.")
    }

    @MainActor
    func testVoiceSelectionAndRemovalLeaveTextModelAlone() async throws {
        let folder = directory.appendingPathComponent("voices")
        let gguf = directory.appendingPathComponent("model.gguf")
        try Data("keep".utf8).write(to: gguf)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let pack = CoachVoicePack(helper: directory, directory: folder)
        XCTAssertTrue(pack.installed)
        XCTAssertEqual(pack.selectedName(for: ""), "Juniper")
        XCTAssertEqual(pack.selectedName(for: "phonon.Freya"), "Freya")
        XCTAssertNil(pack.selectedName(for: "com.apple.voice"))
        XCTAssertNil(CoachVoicePack.name(for: ""))
        XCTAssertNil(CoachVoicePack.name(for: "phonon.unknown"))
        XCTAssertNil(CoachVoicePack.name(for: "com.apple.voice"))
        XCTAssertEqual(CoachVoicePack.voices.compactMap { CoachVoicePack.name(for: $0.id) },
                       ["Juniper", "Miles", "Freya", "Hugh"])
        pack.remove()
        XCTAssertFalse(pack.installed)
        XCTAssertNil(pack.selectedName(for: ""))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertEqual(try Data(contentsOf: gguf), Data("keep".utf8))
    }

    @MainActor
    func testCoachSilentlyPreloadsUSVoiceAndReusesItForFirstRideCue() async throws {
        let helper = directory.appendingPathComponent("preload")
        let log = directory.appendingPathComponent("events")
        try Data().write(to: log)
        try Data("""
        #!/bin/sh
        echo "start $2 $$" >> "$1/events"
        if read -r line; then
            echo "cue $2 $$" >> "$1/events"
            exec /bin/sleep 5
        fi
        """.utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let pack = CoachVoicePack(helper: helper, directory: directory)
        let coach = Trainer(bridge: .init(directory: directory), speech: CoachSpeech(pack: pack))
        defer { coach.stop() }
        func events(_ count: Int) async throws -> [String] {
            let deadline = ContinuousClock.now + .seconds(3)
            while true {
                let lines = try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
                if lines.count >= count || ContinuousClock.now >= deadline { return lines }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        coach.volume = 0
        coach.enabled = true
        coach.speechEnabled = false
        coach.volume = 1
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(try Data(contentsOf: log).count, 0)
        coach.speechEnabled = true
        let first = try await events(1)
        XCTAssertTrue(first.first?.hasPrefix("start Juniper ") == true)
        XCTAssertFalse(coach.isSpeaking)
        XCTAssertEqual(pack.playback, .idle)
        coach.voiceID = "phonon.Miles"
        let starts = try await events(2)
        let miles = try XCTUnwrap(starts.last)
        XCTAssertTrue(miles.hasPrefix("start Miles "))
        coach.beginRide()
        coach.tick(ride: Ride(rider: Rider(), source: .bluetooth, mode: .workout), now: 1)
        let withCue = try await events(3)
        XCTAssertEqual(withCue, starts + [miles.replacingOccurrences(of: "start ", with: "cue ")])
        coach.enabled = false
        XCTAssertFalse(coach.isSpeaking)
    }

    @MainActor
    func testSlowPreviewWaitsForChosenVoiceAndNeverSubstitutesSystemSpeech() async throws {
        let helper = directory.appendingPathComponent("cold-start")
        try Data("#!/bin/sh\necho \"$2\" > \"$1/choice\"\nexec /bin/sleep 2\n".utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let pack = CoachVoicePack(helper: helper, directory: directory)
        let coach = Trainer(speech: CoachSpeech(pack: pack))
        coach.enabled = true
        coach.voiceID = "phonon.Miles"
        coach.previewSpeech()
        try await Task.sleep(for: .milliseconds(1700))
        XCTAssertTrue(coach.previewing)
        XCTAssertEqual(pack.playback, .preparing)
        let choice = try String(contentsOf: directory.appendingPathComponent("choice"), encoding: .utf8)
        XCTAssertEqual(choice, "Miles\n")
        let deadline = ContinuousClock.now + .seconds(3)
        while coach.previewing && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(coach.previewing)
        XCTAssertEqual(pack.playback, .sampleFailed)
        XCTAssertEqual(coach.voiceID, "phonon.Miles")
        coach.voiceID = "phonon.Freya"
        XCTAssertEqual(pack.playback, .idle)
    }

    @MainActor
    func testWorkerFailureFallsBackOnceAndLateCompletionIsIgnored() async throws {
        let speech = NeuralCoachSpeech()
        let helper = directory.appendingPathComponent("unavailable")
        try Data("#!/bin/sh\nexit 1\n".utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let pack = CoachVoicePack(helper: helper, directory: directory)
        let fallback = expectation(description: "Only the new cue uses fallback")
        speech.play("Old cue", name: "Freya", pack: pack, volume: 1, finished: { XCTFail() },
                    fallback: { XCTFail("Replaced cue") })
        speech.play("New cue", name: "Hugh", pack: pack, volume: 1, finished: { XCTFail() },
                    fallback: { fallback.fulfill() })
        await fulfillment(of: [fallback], timeout: 3)
        speech.reset()
    }

    @MainActor
    func testLateLiveCueIsCoveredOnceWhileTheWorkerKeepsWarmingUp() async throws {
        let speech = NeuralCoachSpeech()
        let helper = directory.appendingPathComponent("slow")
        try Data("#!/bin/sh\n/bin/sleep 2\ntouch \"$1/warm\"\n".utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let pack = CoachVoicePack(helper: helper, directory: directory)
        let fallback = expectation(description: "Switch to the installed system voice")
        speech.play("In ten seconds", name: "Miles", pack: pack, volume: 1, finished: { XCTFail() },
                    fallback: { fallback.fulfill() })
        await fulfillment(of: [fallback], timeout: 4)
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("warm").path))
        speech.reset()
    }

    @MainActor
    func testPhononPackAndWarmWorkerWithExplicitFiles() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let zip = env["OPENBALLERN_TEST_PHONON_ARCHIVE"], let path = env["OPENBALLERN_TEST_PHONON_HELPER"] else {
            throw XCTSkip("Set OPENBALLERN_TEST_PHONON_ARCHIVE and OPENBALLERN_TEST_PHONON_HELPER")
        }
        let archive = URL(fileURLWithPath: zip), helper = URL(fileURLWithPath: path)
        try VoiceDownload.verify(archive, size: CoachVoicePack.bytes, sha256: CoachVoicePack.digest)
        let installed = directory.appendingPathComponent("installed")
        try await CoachVoicePack.prepare(archive: archive, scratch: directory.appendingPathComponent("stage"),
                                         destination: installed, helper: helper)
        try await checkVoices(helper: helper, installed: installed)
    }

    @MainActor
    func testInstalledPhononVoicesWithExplicitFiles() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let folder = env["OPENBALLERN_TEST_PHONON_DIRECTORY"], let path = env["OPENBALLERN_TEST_PHONON_HELPER"] else {
            throw XCTSkip("Set OPENBALLERN_TEST_PHONON_DIRECTORY and OPENBALLERN_TEST_PHONON_HELPER")
        }
        try await checkVoices(helper: URL(fileURLWithPath: path), installed: URL(fileURLWithPath: folder))
    }

    @MainActor
    private func checkVoices(helper: URL, installed: URL) async throws {
        var samples = Set<Data>()
        for (voice, _) in CoachVoicePack.choices {
            let worker = try CoachVoiceWorker(helper: helper, directory: installed, name: voice)
            defer { worker.terminate() }
            for text in [CoachSpeech.sample, "In 10 seconds, the target changes to 189 watts."] {
                let start = ContinuousClock.now
                let wav = try await worker.render(text)
                print("Phonon \(voice) · \(start.duration(to: .now)) · \(Double(wav.count - 44) / 48000) seconds")
                if text == CoachSpeech.sample {
                    XCTAssertTrue(samples.insert(wav).inserted, "Repeated sample for " + voice)
                }
                XCTAssertTrue(wav.starts(with: "RIFF".utf8))
                XCTAssertTrue((48_000...480_000).contains(wav.count))
                XCTAssertTrue(wav.dropFirst(44).contains(where: { $0 != 0 }))
            }
        }
    }
}
#endif
