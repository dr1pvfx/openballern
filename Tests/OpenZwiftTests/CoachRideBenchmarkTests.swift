#if os(macOS) && arch(arm64)
import XCTest
import MetalKit
#if canImport(FoundationModels)
import FoundationModels
#endif
@testable import OpenZwift

/// Run one model per process, for example
/// OPENBALLERN_BENCH_COACH=apple scripts/heavy -- swift test --filter CoachRideBenchmarkTests
/// For qwen, mini, two, granite or ministral set OPENBALLERN_BENCH_WEIGHTS to the Q4_K_M
/// GGUF identified below. No automatic downloads, hardware or rider library.
/// COACH_BENCH lines are JSON, including rejected drafts for synthetic rides.
final class CoachRideBenchmarkTests: XCTestCase {
    private struct Checkpoint {
        let name: String
        let ride: Ride
        let feeling: CoachRequest.Feeling?
    }

    private func checkpoints() -> [Checkpoint] {
        var results = [Checkpoint]()
        var ride = Ride(rider: Rider(ftp: 220), source: .bluetooth, mode: .workout)
        func advance(_ until: Int, _ power: Int, _ rpm: Int, _ hr: Int) {
            ride.advance(seconds: Double(until) - ride.elapsed, sample: .init(watts: power, rpm: rpm, bpm: hr),
                         trafficVisible: false)
        }
        // Identical history and no previous model wording carried between checkpoints.
        advance(90, 121, 78, 111)
        results.append(.init(name: "warmup", ride: ride, feeling: nil))
        advance(300, 121, 82, 119)
        advance(480, 165, 84, 134)
        advance(631, 198, 86, 149)
        results.append(.init(name: "work", ride: ride, feeling: nil))
        advance(840, 198, 86, 152)
        advance(890, 121, 77, 132)
        results.append(.init(name: "recovery", ride: ride, feeling: nil))
        advance(960, 121, 78, 127)
        advance(1140, 198, 82, 157)
        results.append(.init(name: "feedback", ride: ride, feeling: .tooHard))
        advance(1200, 154, 51, 160)
        results.append(.init(name: "struggling", ride: ride, feeling: nil))
        ride = Ride(rider: Rider(ftp: 220), source: .bluetooth, mode: .free)
        advance(420, 205, 89, 153)
        advance(1020, 145, 81, 132)
        results.append(.init(name: "free", ride: ride, feeling: .comfortable))
        return results
    }

    private struct Response: Codable {
        var drafts = [String]()
        var firstSeconds: Double?
        var seconds = 0.0
        var cue: String?
    }

    private actor Writer {
        private let name: String
        private let engine: CoachEngine?

        init(_ name: String, weights: URL) throws {
            self.name = name
            switch name {
            case "qwen":
                engine = CoachEngine(file: weights)
            case "mini":
                engine = CoachEngine(file: weights, weights: .mini)
            case "two":
                // unsloth/Qwen3.5-2B-GGUF, Q4_K_M
                engine = CoachEngine(file: weights, size: 1_280_835_840,
                    digest: "aaf42c8b7c3cab2bf3d69c355048d4a0ee9973d48f16c731c0520ee914699223")
            case "granite":
                // ibm-granite/granite-4.0-1b-GGUF, Q4_K_M
                engine = CoachEngine(file: weights, size: 1_023_645_440,
                    digest: "22ec0f9cc99a90185312de3c882c84e7bd6789bdd050389844380a01a831d7f1")
            case "ministral":
                // mistralai/Ministral-3-3B-Instruct-2512-GGUF, Q4_K_M
                engine = CoachEngine(file: weights, size: 2_147_023_008,
                    digest: "9ed150d4367e68df0ac8e1540f6ddc65b42d0ee26378329d1ecbca60f93fc5f8")
            case "apple":
                engine = nil
            default:
                throw CocoaError(.fileReadUnsupportedScheme)
            }
        }

        func write(_ request: CoachRequest, since start: Double) async throws -> Response {
            var result = Response()
            for retry in [false, true] {
                try Task.checkCancellation()
                let (system, user) = request.messages(retry: retry)
                let draft: String?
                if let engine {
                    let prompt: String
                    switch name {
                    case "two": prompt = request.prompt(retry: retry) + CoachWeights.mini.responsePrefix
                    case "granite":
                        prompt = "<|start_of_role|>system<|end_of_role|>\(system)<|end_of_text|>\n" +
                            "<|start_of_role|>user<|end_of_role|>\(user)<|end_of_text|>\n<|start_of_role|>assistant<|end_of_role|>"
                    case "ministral": prompt = "<s>[SYSTEM_PROMPT]\(system)[/SYSTEM_PROMPT][INST]\(user)[/INST]"
                    default: prompt = request.prompt(retry: retry)
                    }
                    draft = try await engine.decode(prompt, retry: retry)
                } else {
                    #if canImport(FoundationModels)
                    guard #available(macOS 26, *), case .available = SystemLanguageModel.default.availability else {
                        throw XCTSkip("On-device Foundation Model unavailable")
                    }
                    let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: system)
                    #if compiler(>=6.4)
                    let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 48)
                    #else
                    let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 48)
                    #endif
                    do {
                        draft = try await session.respond(to: user, options: options).content
                    } catch {
                        if Task.isCancelled { throw CancellationError() }
                        throw error
                    }
                    #else
                    throw XCTSkip("Foundation Models SDK unavailable")
                    #endif
                }
                result.seconds = CACurrentMediaTime() - start
                if !retry { result.firstSeconds = result.seconds }
                if let draft {
                    result.drafts.append(draft)
                    if let message = request.validate(draft, retry: retry) {
                        result.cue = message.text
                        break
                    }
                }
                if result.seconds >= 12 { break }
            }
            return result
        }
    }

    private struct Frames: Codable {
        let count: Int
        let duration: Double
        let fps: Double
        let p95MS: Double
        let slow: Int
        let gpuMS: Double
    }

    private struct Sample: Codable {
        let name, model: String
        let round: Int
        let baseline, generating: Frames
        let answer: Response
        let visible: String
        let accepted: Bool
    }

    /// The normal ride encoder and depth/MSAA configuration. No window, display
    /// synchronization, SwiftUI overlays, or GPU-to-CPU image copies.
    @MainActor private func makePass(_ view: RideSceneView) throws -> MTLRenderPassDescriptor {
        let gpu = try XCTUnwrap(view.device)
        func target(_ format: MTLPixelFormat, samples: Int) throws -> MTLTexture {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: Int(view.bounds.width),
                                                                       height: Int(view.bounds.height), mipmapped: false)
            descriptor.usage = .renderTarget
            descriptor.storageMode = .private
            if samples > 1 {
                descriptor.textureType = .type2DMultisample
                descriptor.sampleCount = samples
            }
            return try XCTUnwrap(gpu.makeTexture(descriptor: descriptor))
        }
        let pass = MTLRenderPassDescriptor()
        let color = try XCTUnwrap(pass.colorAttachments[0])
        color.texture = try target(view.colorPixelFormat, samples: view.sampleCount)
        color.loadAction = .clear
        color.storeAction = .store
        if view.sampleCount > 1 {
            color.resolveTexture = try target(view.colorPixelFormat, samples: 1)
            color.storeAction = .multisampleResolve
        }
        pass.depthAttachment.texture = try target(view.depthStencilPixelFormat, samples: view.sampleCount)
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = view.clearDepth
        return pass
    }

    @MainActor private func render(_ view: RideSceneView, pass: MTLRenderPassDescriptor, ride initial: Ride,
                                   start: Double, until done: () -> Bool) async throws -> Frames {
        var ride = initial
        let sensor = SensorSample(watts: ride.watts, rpm: ride.rpm, bpm: ride.heart)
        var previous = 0.0
        var lastCompletion = start
        var intervals = [Double]()
        var gpu = 0.0
        var pending = [MTLCommandBuffer]()
        func collect() throws {
            let frame = pending.removeFirst()
            frame.waitUntilCompleted()
            guard frame.status == .completed, frame.gpuEndTime > 0 else { throw CocoaError(.coderInvalidValue) }
            gpu += frame.gpuEndTime - frame.gpuStartTime
            intervals.append(frame.gpuEndTime - lastCompletion)
            lastCompletion = frame.gpuEndTime
        }
        var tick = 0
        repeat {
            // Simulate the app's 60 Hz timer. Skip missed ticks, never generate
            // catch-up frames. Bound outstanding GPU work to two frames.
            let delay = start + Double(tick) / 60 - CACurrentMediaTime()
            if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay * 1e9)) }
            if pending.count == 2 { try collect() }
            let t = CACurrentMediaTime() - start
            tick = max(tick + 1, Int(t * 60) + 1)
            ride.advance(seconds: t - previous, sample: sensor, trafficVisible: false)
            previous = t
            let rpm = Double(ride.rpm ?? 0)
            view.update(distance: ride.routeDistance, speed: ride.speed, cadence: rpm, grade: ride.grade,
                        phase: t * rpm * .pi / 30, effort: Double(ride.watts) / Double(ride.rider.ftp))
            let frame = try XCTUnwrap(view.encodeFrame(pass, size: view.bounds.size))
            frame.commit()
            pending.append(frame)
            await Task.yield()
        } while !done()
        while !pending.isEmpty { try collect() }
        let duration = lastCompletion - start
        // Measure throughput between the first and last actual GPU completions.
        let fps = Double(intervals.count - 1) / max(0.001, duration - intervals[0])
        return Frames(count: intervals.count, duration: duration, fps: fps,
                      p95MS: intervals.sorted()[Int(Double(intervals.count) * 0.95)] * 1000,
                      slow: intervals.filter { $0 > 1.0 / 30 }.count, gpuMS: gpu * 1000 / Double(intervals.count))
    }

    @MainActor func testRideBenchmark() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let name = env["OPENBALLERN_BENCH_COACH"] else { throw XCTSkip("Optional on-device coach benchmark") }
        let writer = try Writer(name, weights: URL(fileURLWithPath: env["OPENBALLERN_BENCH_WEIGHTS"] ?? ""))
        _ = NSApplication.shared
        let view = RideSceneView(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), graphics: .standard)
        view.enableSetNeedsDisplay = false
        let pass = try makePass(view)
        let scenarios = checkpoints()
        for round in 1...2 {
            for scenario in round == 1 ? scenarios : Array(scenarios.reversed()) {
                view.world = scenario.ride.world
                let request = CoachRequest(ride: scenario.ride, feeling: scenario.feeling, previous: nil, ask: false)
                let warm = CACurrentMediaTime()
                _ = try await render(view, pass: pass, ride: scenario.ride, start: warm) { CACurrentMediaTime() - warm >= 1 }
                let before = CACurrentMediaTime()
                let baseline = try await render(view, pass: pass, ride: scenario.ride, start: before) {
                    CACurrentMediaTime() - before >= 3
                }
                let start = CACurrentMediaTime()
                var finished = false
                let generation = Task(priority: .utility) {
                    defer { finished = true }
                    return try await writer.write(request, since: start)
                }
                let generating = try await render(view, pass: pass, ride: scenario.ride, start: start) {
                    finished || CACurrentMediaTime() - start >= 12
                }
                let timedOut = !finished
                if timedOut { generation.cancel() }
                let answer: Response
                do { answer = try await generation.value }
                catch is CancellationError { answer = Response(seconds: 12) }
                let accepted = !timedOut && answer.seconds < 12 ? answer.cue : nil
                let sample = Sample(name: scenario.name, model: name, round: round, baseline: baseline,
                                    generating: generating, answer: answer,
                                    visible: accepted ?? request.fallback, accepted: accepted != nil)
                let data = try JSONEncoder().encode(sample)
                print("COACH_BENCH " + String(decoding: data, as: UTF8.self))
                fflush(stdout)
            }
        }
    }
}
#endif
