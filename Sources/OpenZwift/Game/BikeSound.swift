import Foundation

struct BikeMix: Codable, Equatable, Sendable {
    var enabled = true
    var desktop = false
    var master = 0.65
    var hub = 0.92
    var drivetrain = 0.82
    var tyres = 0.64
    var wind = 0.55

    var audible: Bool {
        enabled && master > 0 && max(hub, drivetrain, tyres, wind) > 0
    }

    var valid: Bool {
        [master,hub,drivetrain,tyres,wind].allSatisfy { (0...1).contains($0) }
    }
}

extension RiderKit {
    var hubVoice: HubVoice { designValue("hubs").flatMap(HubVoice.init) ?? .stock }
}

/// A value-only snapshot. No SwiftUI, ride, BLE or settings access on the audio thread.
struct BikeSoundFrame: Sendable {
    var speed = 0.0, airSpeed = 0.0, tread = 0.0, wet = 0.0
    var rpm = 0.0, load = 0.0, brake = 0.0, teeth = 50.0
    var surface: RoadSurface = .paved
    var hub: HubVoice = .stock
    var freewheelRPS = 0.0
    var solo = false
    var speaking = false
    var mix = BikeMix()
    var shiftID: UInt = 0
    var harder = false

    static func audition(kit: RiderKit, kmh: Double, mix: BikeMix) -> Self {
        let turns = kmh / 3.6 / (2 * .pi * Double(kit.model.fit.wheelRadius))
        return Self(hub:kit.hubVoice, freewheelRPS:turns, solo:true, mix:mix)
    }

    static func riding(_ ride: Ride, cadence: Double, speaking: Bool, mix: BikeMix) -> Self {
        let kit = ride.rider.kit ?? .standard
        let rpm = min(300,max(0,cadence))
        let speed = max(0,ride.speed)
        let model = kit.model
        let tyre = kit.designerTyre
        let tread = tyre.map { $0.knobby ? 1.0 : 0.0 } ?? (model.tyre >= 0.038 ? 0.55 : 0.0)
        let air = ride.roadLoad(at:ride.routeDistance).air
        let apparent = speed > 0 ? hypot(speed + air.head, air.cross) : 0
        let wheelRPS = speed / (2 * .pi * Double(model.fit.wheelRadius))
        // With virtual gearing, applied power is the evidence of engagement.
        // Only use the visible sprocket ratio to estimate unloaded soft pedalling.
        let engaged = ride.watts > 3 && (rpm > 0 || ride.rpm == nil)
        let ratchet = engaged ? 0 : max(0,wheelRPS - rpm/60 * Double(BikeRunningGear.ratio(model)))
        let torque = Double(ride.watts) * 30 / (.pi * max(30,rpm))
        let water = air.wetCrr > 0 ? 0.35 + (ride.weather?.precipitationIntensity ?? 0)*0.65 : 0
        return Self(speed:speed, airSpeed:apparent, tread:tread, wet:water,
                    rpm:rpm, load:min(1,torque/45), brake:speed > 0 ? min(1,ride.brakeWatts/500) : 0,
                    teeth:Double(BikeRunningGear.toothCount(model)), surface:ride.physics.surface,
                    hub:kit.hubVoice, freewheelRPS:ratchet, speaking:speaking, mix:mix)
    }
}

/// The same mixer drives the live ride, hub auditions and offline renders.
/// The output mixer converts to the Mac's current sample rate and channel layout.
struct BikeSound {
    static let rate = 48_000.0
    private var road = RoadSound(sampleRate:rate)
    private var hub = FreehubSound(sampleRate:rate)
    private var chain = DrivetrainSound()
    private var shiftID: UInt = 0
    private var speed = 0.0, air = 0.0, rpm = 0.0, load = 0.0, brake = 0.0, wet = 0.0
    private var rps = 0.0, level = 0.0, duck = 1.0
    private var gains = SIMD4<Float>.zero
    private var windMemory: Float = 0
    private var frame = BikeSoundFrame()
    private var target = SIMD4<Float>.zero
    private var master = 0.0

    mutating func update(_ next: BikeSoundFrame) {
        if shiftID != next.shiftID && !next.solo { chain.shift(harder:next.harder) }
        shiftID = next.shiftID
        frame = next
        let mix = next.mix
        master = mix.enabled ? mix.master : 0
        target = SIMD4(Float(mix.hub), Float(mix.drivetrain), Float(mix.tyres), Float(mix.wind))
        // Engagement stops new strikes at once. The existing resonances decay.
        if next.freewheelRPS == 0 || rps == 0 { rps = next.freewheelRPS }
    }

    mutating func sample() -> (left: Float, right: Float) {
        // ~8 ms control ramps. Duck quickly and recover gradually after speech.
        level += 0.0026 * (master-level)
        gains += 0.0026 * (target-gains)
        duck += frame.speaking ? 0.0014 * (0.18-duck) : 0.000098 * (1-duck)
        rps += 0.001 * (frame.freewheelRPS-rps)
        let ratchet = hub.sample(voice:frame.hub,revolutionsPerSecond:rps) * gains.x
        var left = ratchet * 0.91, right = ratchet
        if !frame.solo {
            speed += 0.001 * (frame.speed-speed)
            air += 0.0004 * (frame.airSpeed-air)
            wet += 0.0002 * (frame.wet-wet)
            rpm += 0.001 * (frame.rpm-rpm)
            load += 0.001 * (frame.load-load)
            brake += 0.001 * (frame.brake-brake)
            let mechanical = chain.sample(rpm:rpm,teeth:frame.teeth,load:load,brake:brake) * gains.y
            let bed = road.sample(speed:speed,airSpeed:air,surface:frame.surface,tread:frame.tread,wet:wet)
            // Split off a phase-shifted side component. Summing to mono
            // restores the original wind without comb filtering.
            let wind = bed.wind * gains.w
            let side = windMemory - 0.94 * wind
            windMemory = wind + 0.94 * side
            let center = wind + bed.tyres * gains.z
            left += center + mechanical * 0.76 + 0.34 * side
            right += center + mechanical - 0.34 * side
        }
        let gain = Float(level*duck)
        return (Self.limit(left*gain), Self.limit(right*gain))
    }

    private static func limit(_ signal: Float) -> Float {
        signal / sqrt(1 + 1.2 * signal * signal)
    }
}
