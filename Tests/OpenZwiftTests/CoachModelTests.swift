#if os(macOS) && arch(arm64)
import XCTest
@testable import OpenZwift

final class CoachModelTests: XCTestCase {
    @MainActor
    func testSelectableModelsRememberChoiceAndKeepDownloadsSeparate() {
        let suite = "CoachWeightsTests.\(UUID().uuidString)"
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let model = CoachModel(checkInstallation: false, preferences: prefs)
        XCTAssertEqual(model.weights, .mini)
        XCTAssertFalse(model.installed)
        XCTAssertNotEqual(CoachWeights.classic.file, CoachWeights.mini.file)
        XCTAssertNotEqual(CoachWeights.classic.digest, CoachWeights.mini.digest)
        XCTAssertEqual(CoachWeights.mini.responsePrefix, "<think>\n\n</think>\n\n")
        XCTAssertTrue(CoachWeights.classic.responsePrefix.isEmpty)
        model.select(.classic)
        XCTAssertEqual(CoachModel(checkInstallation: false, preferences: prefs).weights, .classic)
        model.select(.mini)
        XCTAssertEqual(CoachModel(checkInstallation: false, preferences: prefs).weights, .mini)
    }

    func testCompactModelRespondsToDifficultyWithExplicitWeights() async throws {
        guard let path = ProcessInfo.processInfo.environment["OPENBALLERN_TEST_MINI_GGUF"] else {
            throw XCTSkip("Set OPENBALLERN_TEST_MINI_GGUF to the optional pinned Qwen3.5 file")
        }
        let engine = CoachEngine(file: URL(fileURLWithPath: path), weights: .mini)
        var ride = Ride(rider: Rider(ftp: 220), source: .bluetooth, mode: .workout)
        ride.advance(seconds: 600, sample: .init(watts: 198, rpm: 87, bpm: 142))
        let request = CoachRequest(ride: ride, feeling: .tooHard, previous: nil, ask: true)
        let result = try await engine.generate(request)
        let cue = try XCTUnwrap(result)
        XCTAssertFalse(request.checkIn)
        XCTAssertNotNil(CoachMessage(cue.text, resting: true))
        XCTAssertNotEqual(cue.text, request.fallback)
    }

    func testPinChecksContentsAndLengthBeforeNativeLoad() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        try Data("abc".utf8).write(to: file)
        try CoachWeights.verify(file, size: 3, sha256: digest)
        XCTAssertThrowsError(try CoachWeights.verify(file))
        XCTAssertThrowsError(try CoachWeights.verify(file, size: 4, sha256: digest))
        try Data("abd".utf8).write(to: file)
        XCTAssertThrowsError(try CoachWeights.verify(file, size: 3, sha256: digest))
    }

    func testLocalModelWithExplicitWeights() async throws {
        guard let path = ProcessInfo.processInfo.environment["OPENBALLERN_TEST_COACH_GGUF"] else {
            throw XCTSkip("Set OPENBALLERN_TEST_COACH_GGUF to the optional pinned Qwen file")
        }
        let engine = CoachEngine(file: URL(fileURLWithPath: path))
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .workout)
        ride.advance(seconds: 600, sample: .init(watts: 199, rpm: 87, bpm: 142))
        var previous: String?
        for rpm in [86, 51] {
            ride.advance(seconds: 31, sample: .init(watts: rpm == 86 ? 198 : 154, rpm: rpm, bpm: 149))
            let request = CoachRequest(ride: ride, feeling: nil, previous: previous, ask: true)
            let start = ProcessInfo.processInfo.systemUptime
            let result = try await engine.generate(request)
            let message = try XCTUnwrap(result)
            let seconds = ProcessInfo.processInfo.systemUptime - start
            XCTAssertNotEqual(message.text, request.fallback)
            XCTAssertNotEqual(message.text, previous)
            XCTAssertFalse(request.prompt(retry: false).contains(message.text))
            XCTAssertEqual(request.concern, rpm == 51)
            previous = message.text
            print("Synthetic \(rpm) rpm ride in \(seconds) s · \(message.text)")
        }

        var free = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        free.advance(seconds: 420, sample: .init(watts: 185, rpm: 89))
        free.advance(seconds: 600, sample: .init(watts: 147, rpm: 81))
        let request = CoachRequest(ride: free, feeling: .comfortable, previous: nil, ask: false)
        let result = try await engine.generate(request)
        let text = try XCTUnwrap(result?.text)
        XCTAssertNotEqual(text, request.fallback)
        XCTAssertFalse(request.prompt(retry: false).contains(text))
        print("Synthetic free ride · \(text)")
    }

    func testVarietyAcrossWorkoutWithExplicitWeights() async throws {
        guard let path = ProcessInfo.processInfo.environment["OPENBALLERN_TEST_COACH_GGUF"] else {
            throw XCTSkip("Set OPENBALLERN_TEST_COACH_GGUF to the optional pinned Qwen file")
        }
        try await checkVariety(CoachEngine(file: URL(fileURLWithPath: path)))
    }

    func testCompactModelAcrossWorkoutWithExplicitWeights() async throws {
        guard let path = ProcessInfo.processInfo.environment["OPENBALLERN_TEST_MINI_GGUF"] else {
            throw XCTSkip("Set OPENBALLERN_TEST_MINI_GGUF to the optional pinned Qwen3.5 file")
        }
        try await checkVariety(CoachEngine(file: URL(fileURLWithPath: path), weights: .mini))
    }

    func testCompactModelWithPriorRidesAndManualAdjustments() async throws {
        guard let path = ProcessInfo.processInfo.environment["OPENBALLERN_TEST_MINI_GGUF"] else {
            throw XCTSkip("Set OPENBALLERN_TEST_MINI_GGUF to the optional pinned Qwen3.5 file")
        }
        let engine = CoachEngine(file: URL(fileURLWithPath: path), weights: .mini)
        var library = Library()
        let now = Date()
        for days in 1...3 {
            var past = Ride(rider: library.rider, source: .bluetooth, mode: .workout)
            past.advance(seconds: 1080, sample: .init(watts: 165, rpm: 82))
            if days == 1 { past.shift(-1) }
            past.advance(seconds: 960, sample: .init(watts: 165 - 5 * days, rpm: 80))
            var summary = past.summary
            summary.date = now.addingTimeInterval(-Double(days * 86400))
            library.history.append(summary)
        }
        var ride = Ride(rider: library.rider, source: .bluetooth, mode: .workout)
        let history = try XCTUnwrap(CoachHistory(ride: ride, library: library, before: now))
        XCTAssertEqual(history.count, 3)
        XCTAssertEqual(history.reduced, 1)
        XCTAssertTrue(history.sameWorkout)
        var memory = CoachMemory(past: history)
        var count = 0
        let samples = [(60, 121, 76, 0), (600, 198, 83, 0), (1020, 198, 78, 0),
                       (1080, 188, 81, -1), (1190, 179, 80, -1), (1600, 188, 83, 1),
                       (1910, 105, 78, 0), (2100, 150, 79, 0)]
        for (elapsed, watts, rpm, shift) in samples {
            if shift != 0 {
                ride.advance(seconds: Double(elapsed - 45) - ride.elapsed,
                             sample: .init(watts: ride.target, rpm: rpm))
                ride.shift(shift)
            }
            ride.advance(seconds: Double(elapsed) - ride.elapsed, sample: .init(watts: watts, rpm: rpm))
            let request = CoachRequest(ride: ride, feeling: nil, memory: memory, ask: false)
            XCTAssertEqual(request.manualChange != nil, shift != 0)
            let start = ProcessInfo.processInfo.systemUptime
            let message = try await engine.generate(request)
            let seconds = ProcessInfo.processInfo.systemUptime - start
            let cue = message?.text ?? request.fallback
            if message != nil { count += 1 }
            memory.record(cue, change: request.manualChange)
            print("History \(elapsed)s · \(seconds)s · \(message == nil ? "basic" : "model") · \(cue)")
            if let line = request.comparisonLine { print("History card \(elapsed)s · \(line)") }
        }
        XCTAssertEqual(ride.intensityChanges.map(\.toBias), [-5, -10, -5])
        XCTAssertEqual(ride.bias, -5)
        XCTAssertGreaterThanOrEqual(count, samples.count / 2)
    }

    private func checkVariety(_ engine: CoachEngine) async throws {
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .workout)
        var memory = CoachMemory()
        var generated = Set<String>()
        // Warm-up through repeated efforts, difficulty, recovery and a free ride after the plan.
        let samples = [(31, 120, 71), (390, 165, 84), (570, 198, 83), (900, 120, 77),
                       (1010, 198, 80), (1200, 195, 86), (1500, 192, 52), (1890, 110, 75), (2100, 160, 82)]
        for (elapsed, watts, rpm) in samples {
            ride.advance(seconds: Double(elapsed) - ride.elapsed, sample: .init(watts: watts, rpm: rpm))
            let request = CoachRequest(ride: ride, feeling: elapsed == 1200 ? .tooHard : nil, memory: memory, ask: false)
            let start = ProcessInfo.processInfo.systemUptime
            let message = try await engine.generate(request)
            let seconds = ProcessInfo.processInfo.systemUptime - start
            if let message {
                XCTAssertFalse(memory.repeats(message, resting: request.needsRest))
                XCTAssertNotEqual(request.fallback, message.text)
                generated.insert(message.text)
            }
            let cue = message?.text ?? request.fallback
            memory.record(cue, change: request.manualChange)
            print("Synthetic \(elapsed)s · \(seconds)s · \(message == nil ? "basic" : "model") · \(cue)")
            if let line = request.comparisonLine { print("Synthetic card \(elapsed)s · \(line)") }
        }
        // Individual drafts can be rejected, but the model must contribute distinct cues during the ride.
        XCTAssertGreaterThanOrEqual(generated.count, samples.count / 2)
    }
}
#endif
