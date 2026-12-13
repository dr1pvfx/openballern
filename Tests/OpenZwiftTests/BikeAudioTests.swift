import AVFoundation
import XCTest
@testable import OpenZwift

final class BikeAudioTests: XCTestCase {
    // The test factory and these commands run on MainActor, with no audio device.
    private final class Recorder: BikePlayback, @unchecked Sendable {
        var frames: [BikeSoundFrame] = []
        var stopped = false
        var fail: (@Sendable () -> Void)?

        func send(_ frame: BikeSoundFrame) { frames.append(frame) }
        func start(failed: @escaping @Sendable () -> Void) { fail = failed }
        func stop() { stopped = true }
    }

    @MainActor func testAuditionAndRideLifetimes() async throws {
        var streams: [Recorder] = []
        let audio = BikeAudio(outputFactory:{
            let recorder = Recorder()
            streams.append(recorder)
            return recorder
        })
        let kit = try DesignCatalog.applying(["hubs":"Hope Pro 5"],to:.standard)
        audio.listen(kit)
        let preview = try XCTUnwrap(streams.first)
        XCTAssertTrue(audio.listening)
        let turns = audio.previewRPS
        audio.kmh = 45
        audio.retune(kit)
        XCTAssertEqual(audio.previewRPS,turns*1.5,accuracy:1e-8)
        audio.listen(.standard)
        XCTAssertEqual(preview.frames.map(\.hub),[.hope,.hope,.stock])
        audio.shift(harder:true)
        XCTAssertTrue(preview.frames.allSatisfy { $0.solo && $0.shiftID == 0 })

        let ride = Ride(rider:Rider(kit:kit),source:.demo,mode:.free)
        func tick(desktop: Bool = false) { audio.update(ride:ride,cadence:80,speaking:true,desktop:desktop) }
        tick()
        XCTAssertTrue(preview.stopped)
        XCTAssertFalse(audio.listening)
        let riding = try XCTUnwrap(streams.last)
        audio.shift(harder:false)
        tick()
        XCTAssertEqual(riding.frames.map(\.shiftID),[0,1,1])
        XCTAssertTrue(riding.frames.allSatisfy { !$0.solo && $0.speaking && $0.hub == .hope })
        tick(desktop:true)
        XCTAssertTrue(riding.stopped)
        XCTAssertEqual(streams.count,2)
        audio.mix.desktop = true
        tick(desktop:true)
        XCTAssertEqual(streams.count,3)
        // A route failure from a defunct device cannot silence its replacement.
        preview.fail?()
        await Task.yield()
        XCTAssertFalse(audio.unavailable)
        let desktop = try XCTUnwrap(streams.last)
        desktop.fail?()
        for _ in 0..<20 where !audio.unavailable { await Task.yield() }
        XCTAssertTrue(audio.unavailable)
        XCTAssertTrue(desktop.stopped)
        tick()
        XCTAssertEqual(streams.count,3)
        audio.mix.enabled = false
        audio.mix.enabled = true
        tick()
        XCTAssertEqual(streams.count,4)
        audio.mix.master = 0
        XCTAssertTrue(try XCTUnwrap(streams.last).stopped)
    }

    func testEveryGarageHubMatchesTheRideAtTheSameSpeed() throws {
        let options = try XCTUnwrap(DesignCatalog.custom.joined().first { $0.key == "hubs" }?.options)
        XCTAssertEqual(options,HubVoice.allCases.dropFirst().map(\.rawValue))
        for name in options + [""] {
            let kit = try DesignCatalog.applying(["hubs":name],to:.standard)
            let preview = BikeSoundFrame.audition(kit:kit,kmh:30,mix:BikeMix())
            var ride = Ride(rider:Rider(kit:kit),source:.bluetooth,mode:.free)
            ride.speed = 30 / 3.6
            let coast = BikeSoundFrame.riding(ride,cadence:0,speaking:false,mix:BikeMix())
            XCTAssertEqual(coast.freewheelRPS,preview.freewheelRPS,accuracy:1e-10)
            XCTAssertEqual(coast.hub,preview.hub)
            XCTAssertEqual(coast.hub.rawValue,name.isEmpty ? "Stock" : name)
            var mix = BikeMix()
            mix.wind = 0
            mix.tyres = 0
            var a = BikeSound(), b = BikeSound()
            a.update(preview)
            b.update(.riding(ride,cadence:0,speaking:false,mix:mix))
            let first = (0..<4096).map { _ in a.sample().right }
            XCTAssertEqual(first,(0..<4096).map { _ in b.sample().right })
            XCTAssertEqual(first.allSatisfy { $0 == 0 },coast.hub == .onyx)
        }
    }

    func testPedallingEngagesAndFreewheelFollowsRelativeMotion() {
        var ride = Ride(rider:Rider(),source:.bluetooth,mode:.free)
        func rps(_ rpm: Int) -> Double {
            ride.rpm = rpm
            return BikeSoundFrame.riding(ride,cadence:Double(rpm),speaking:false,mix:BikeMix()).freewheelRPS
        }
        XCTAssertEqual(rps(0),0)
        ride.speed = 16
        let full = rps(0)
        XCTAssertGreaterThan(full,5)
        XCTAssertLessThan(rps(30),full)
        XCTAssertGreaterThan(rps(30),0)
        ride.watts = 110
        XCTAssertEqual(rps(35),0)
        XCTAssertEqual(rps(0),full) // stale watts after the rider stops
        ride.rpm = nil
        XCTAssertEqual(BikeSoundFrame.riding(ride,cadence:0,speaking:false,mix:BikeMix()).freewheelRPS,0)
    }

    func testRealTrackWeatherAndTyresReachMixer() throws {
        let track = try RealTrack(name:"Level",coordinates:[
            .init(latitude:53,longitude:10,elevation:0), .init(latitude:53.16,longitude:10,elevation:0)
        ])
        let kit = try DesignCatalog.applying(["tyres":"Maxxis Rambler"],to:.standard)
        let rider = Rider(speedSettings:SpeedSettings(surface:.loose),kit:kit)
        var ride = Ride(rider:rider,source:.bluetooth,mode:.free,world:.real(track))
        ride.weather = RideWeather(time:Date(),temperature:12,pressure:1010,precipitation:1,
                                   clouds:70,wind:8,from:90,code:61,daylight:true)
        func frame() -> BikeSoundFrame { .riding(ride,cadence:0,speaking:false,mix:BikeMix()) }
        XCTAssertEqual(frame().airSpeed,0)
        ride.speed = 8
        XCTAssertEqual(frame().airSpeed,10,accuracy:0.01)
        XCTAssertGreaterThan(frame().wet,0)
        XCTAssertEqual(frame().surface,.loose)
        XCTAssertEqual(frame().tread,1)
    }

    private func rms(_ sound: inout BikeSound, _ count: Int = 9600) -> Double {
        var sum = 0.0
        for _ in 0..<count {
            let value = Double(sound.sample().right)
            sum += value * value
        }
        return sqrt(sum/Double(count))
    }

    func testShiftTransientIsDirectionalAndDoesNotRetrigger() {
        var a = BikeSound(), b = BikeSound()
        var change = BikeSoundFrame(shiftID:1,harder:true)
        a.update(change)
        change.harder = false
        b.update(change)
        XCTAssertEqual(rms(&a,1800),rms(&b,1800))
        XCTAssertGreaterThan(rms(&a,1400),rms(&b,1400)*2) // seating delay depends on direction
        XCTAssertLessThan(rms(&a,2000),rms(&b,2000))
        _ = rms(&b)
        b.update(change)
        XCTAssertLessThan(rms(&b),1e-6)
        change.shiftID = 2
        b.update(change)
        XCTAssertGreaterThan(rms(&b),0.01)
    }

    func testChainLoadBrakesSpeechAndSilence() {
        var sound = BikeSound()
        var frame = BikeSoundFrame()
        sound.update(frame)
        XCTAssertEqual(rms(&sound),0)
        frame.rpm = 90
        sound.update(frame)
        let unloaded = rms(&sound)
        XCTAssertGreaterThan(unloaded,0.001)
        frame.load = 1
        sound.update(frame)
        let normal = rms(&sound)
        XCTAssertGreaterThan(normal,unloaded * 1.5)
        frame.speaking = true
        sound.update(frame)
        _ = rms(&sound)
        XCTAssertLessThan(rms(&sound),0.27*normal)
        frame.speaking = false
        sound.update(frame)
        _ = rms(&sound,48000)
        XCTAssertGreaterThan(rms(&sound),0.8*normal)
        frame.rpm = 0
        frame.brake = 1
        sound.update(frame)
        _ = rms(&sound)
        XCTAssertGreaterThan(rms(&sound),0.005)
        frame.mix.drivetrain = 0
        sound.update(frame)
        _ = rms(&sound)
        XCTAssertLessThan(rms(&sound),1e-7)
    }

    func testAudioGraphInManualMode() throws {
        // Offline mode must be enabled before connecting or starting the graph.
        let engine = AVAudioEngine()
        try engine.enableManualRenderingMode(.offline,format:BikeRender.format,maximumFrameCount:512)
        let render = BikeRender()
        render.attach(to:engine)
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:BikeRender.format,frameCapacity:512))
        try engine.start()
        defer { engine.stop() }
        func peak() throws -> Float {
            let result = try engine.renderOffline(512,to:pcm)
            XCTAssertEqual(result,.success)
            let samples = try XCTUnwrap(pcm.floatChannelData)
            var peak: Float = 0
            for i in 0..<Int(pcm.frameLength) {
                for channel in 0..<2 {
                    let x = samples[channel][i]
                    if !x.isFinite || abs(x) > 1 { XCTFail("Invalid audio sample"); return 0 }
                    peak = max(peak,abs(x))
                }
            }
            return peak
        }
        XCTAssertEqual(try peak(),0)
        render.send(.init(speed:35,airSpeed:60,tread:1,wet:1,rpm:240,load:1,brake:1,surface:.loose))
        for _ in 0..<10 { _ = try peak() }
        XCTAssertGreaterThan(try peak(),0.05)
        render.fade()
        for _ in 0..<10 { _ = try peak() }
        XCTAssertLessThan(try peak(),0.00001)
    }

    @MainActor func testPreferencesAndSilentPreviews() throws {
        let suite = "openballern.AudioTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let audio = BikeAudio(defaults:defaults)
        XCTAssertFalse(audio.mix.desktop)
        audio.mix.master = 0.31
        audio.mix.hub = 0
        XCTAssertFalse(audio.canListen)
        XCTAssertEqual(BikeAudio(defaults:defaults).mix,audio.mix)
        let game = Game(previewOnly:true)
        game.bikeAudio.listen(.standard)
        XCTAssertFalse(game.bikeAudio.listening)
        XCTAssertEqual(game.bikeAudio.previewRPS,0)
    }
}
