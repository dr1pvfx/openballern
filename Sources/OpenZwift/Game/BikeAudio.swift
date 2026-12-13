import AVFoundation
import Combine
import os

/// One source node per stream. The callback owns the DSP state and takes a
/// nonblocking snapshot once per buffer. It never waits on the game clock.
final class BikeRender: @unchecked Sendable {
    private let controls = OSAllocatedUnfairLock(initialState:BikeSoundFrame())
    private var sound = BikeSound()
    static let format = AVAudioFormat(standardFormatWithSampleRate:BikeSound.rate,channels:2)!

    func send(_ frame: BikeSoundFrame) { controls.withLock { $0 = frame } }
    func fade() { controls.withLock { $0.mix.enabled = false } }

    func attach(to engine: AVAudioEngine) {
        let node = AVAudioSourceNode(format:Self.format) { [self] _, _, count, list in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard buffers.count == 2,
                  let left = buffers[0].mData?.assumingMemoryBound(to:Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to:Float.self) else {
                return kAudio_ParamError
            }
            if let frame = controls.withLockIfAvailable({ $0 }) { sound.update(frame) }
            for i in 0..<Int(count) {
                let frame = sound.sample()
                left[i] = frame.left
                right[i] = frame.right
            }
            return noErr
        }
        engine.attach(node)
        engine.connect(node,to:engine.mainMixerNode,format:Self.format)
    }
}

protocol BikePlayback: AnyObject, Sendable {
    func start(failed: @escaping @Sendable () -> Void)
    func send(_ frame: BikeSoundFrame)
    func stop()
}

/// Creating and switching output devices can block. Keep those operations off
/// both the trainer's main run loop and the audio callback.
private final class BikeOutput: BikePlayback, @unchecked Sendable {
    static let queue = DispatchQueue(label:"openballern.bike.output", qos:.userInitiated)
    private let render = BikeRender()
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?

    func send(_ frame: BikeSoundFrame) { render.send(frame) }

    private static func hasOutput(_ audio: AVAudioEngine) -> Bool {
        let format = audio.outputNode.outputFormat(forBus:0)
        return format.channelCount > 0 && format.sampleRate > 0
    }

    func start(failed: @escaping @Sendable () -> Void) {
        Self.queue.async { [self] in
            let audio = AVAudioEngine()
            engine = audio
            guard Self.hasOutput(audio) else { failed(); return }
            render.attach(to:audio)
            observer = NotificationCenter.default.addObserver(forName:.AVAudioEngineConfigurationChange,
                                                               object:audio, queue:nil) { [weak self] _ in
                Self.queue.async { [weak self] in
                    guard let engine = self?.engine, !engine.isRunning else { return }
                    guard Self.hasOutput(engine) else { failed(); return }
                    do { try engine.start() } catch { failed() }
                }
            }
            do { try audio.start() } catch { failed() }
        }
    }

    func stop() {
        render.fade()
        Self.queue.asyncAfter(deadline:.now() + 0.06) { [self] in
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            engine?.stop()
            engine = nil
        }
    }
}

@MainActor final class BikeAudio: ObservableObject {
    private static let key = "audio.bikeMix"
    private let defaults: UserDefaults?
    private let makeOutput: (() -> BikePlayback)?
    private var output: BikePlayback?
    private var previewTimeout: Task<Void,Never>?
    private var frame = BikeSoundFrame()
    @Published private(set) var previewRPS = 0.0
    var listening: Bool { previewRPS > 0 }
    @Published private(set) var unavailable = false
    @Published var kmh = 30.0
    @Published var mix: BikeMix {
        didSet {
            if let data = try? JSONEncoder().encode(mix) { defaults?.set(data,forKey:Self.key) }
            if !mix.audible || (listening && mix.hub == 0) { stop() }
            else if output != nil { frame.mix = mix; output?.send(frame) }
            if !mix.enabled { unavailable = false }
        }
    }

    init(defaults: UserDefaults? = nil, playable: Bool = false, outputFactory: (() -> BikePlayback)? = nil) {
        self.defaults = defaults
        makeOutput = outputFactory ?? (playable && !Self.testing ? { BikeOutput() } : nil)
        if let data = defaults?.data(forKey:Self.key),
           let saved = try? JSONDecoder().decode(BikeMix.self,from:data), saved.valid {
            mix = saved
        } else { mix = BikeMix() }
    }

    private static var testing: Bool {
        let process = ProcessInfo.processInfo
        return process.processName == "xctest" || NSClassFromString("XCTestCase") != nil ||
            process.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1" || process.environment["CI"] != nil
    }

    var canListen: Bool { mix.enabled && mix.master > 0 && mix.hub > 0 }
    func listen(_ kit: RiderKit) {
        guard makeOutput != nil, canListen else { return }
        unavailable = false
        if !listening { stop() }
        frame = .audition(kit:kit,kmh:kmh,mix:mix)
        previewRPS = frame.freewheelRPS
        send()
        previewTimeout?.cancel()
        previewTimeout = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(6)) } catch { return }
            self?.stopPreview()
        }
    }

    func retune(_ kit: RiderKit) {
        guard listening else { return }
        frame = .audition(kit:kit,kmh:kmh,mix:mix)
        previewRPS = frame.freewheelRPS
        send()
    }

    func stopPreview() {
        if listening { stop() }
    }

    func update(ride: Ride, cadence: Double, speaking: Bool, desktop: Bool) {
        guard makeOutput != nil, !unavailable, mix.audible, !desktop || mix.desktop else {
            if output != nil { stop() }
            return
        }
        stopPreview()
        var next = BikeSoundFrame.riding(ride,cadence:cadence,speaking:speaking,mix:mix)
        next.shiftID = frame.shiftID
        next.harder = frame.harder
        frame = next
        send()
    }

    func shift(harder: Bool) {
        guard !listening, let output else { return }
        frame.shiftID &+= 1
        frame.harder = harder
        output.send(frame)
    }

    private func send() {
        if let output { output.send(frame); return }
        guard let stream = makeOutput?() else { return }
        output = stream
        stream.send(frame)
        stream.start { [weak self,weak stream] in
            Task { @MainActor in
                guard let self, let stream, self.output === stream else { return }
                self.stop()
                self.unavailable = true
            }
        }
    }

    func stop() {
        previewTimeout?.cancel()
        previewTimeout = nil
        if listening { previewRPS = 0 }
        output?.stop()
        output = nil
        frame = BikeSoundFrame()
    }
}
