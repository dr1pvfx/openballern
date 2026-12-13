import Foundation

/// Mono road-contact and apparent-air layers. All filter design happens at
/// construction. One value owns the entire state of a single render stream.
struct RoadSound {
    private struct Noise {
        var state: UInt64

        mutating func next() -> Double {
            state ^= state >> 12
            state ^= state << 25
            state ^= state >> 27
            let bits = (state &* 0x2545F4914F6CDD1D) >> 32
            return Double(bits) * (1.0 / 2_147_483_648) - 1
        }
    }

    /// Band-pass biquad. With unity peak gain its white-noise power gain
    /// equals b0. Normalize for uniform [-1,1] excitation across sample rates.
    private struct Band {
        let input, a1, a2: Double
        var s1 = 0.0, s2 = 0.0

        init(_ hz: Double, _ q: Double, rate: Double) {
            let w = 2 * Double.pi * min(0.42,hz/rate)
            let alpha = sin(w) / (2*q)
            input = sqrt(3*alpha / (1+alpha))
            a1 = 2*cos(w) / (1+alpha)
            a2 = (alpha-1) / (1+alpha)
        }

        mutating func tick(_ noise: Double) -> Double {
            let impulse = input * noise
            let output = s1 + impulse
            s1 = s2 + a1*output
            s2 = a2*output - impulse
            return output
        }
    }

    private let dt, seamCos, seamSin, grainDecay, change, gustRate, gustDepth: Double
    private let slowCut, fastCut, airCut, dcRate: Double
    private var casing, roll, grit, spray, buffeting, rush, eddies: Band
    private var rubber = Noise(state:0xA9A7AA6F4DB150D3)
    private var air = Noise(state:0x6B51AA37DD19D142)
    private var events = Noise(state:0xC178186AF012689B)
    private var roughness = 0.0, gust = 0.0
    private var phase = 0.0, pitch = 38.0
    private var seamAhead = 8.1, rear = false, impact = 0.0
    private var bounce = 0.0, compression = 0.0
    private var stoneAhead = 0.1, grain = 0.0
    private var roadTone = 0.0, airTone = 0.0, roadDC = 0.0

    init(sampleRate: Double) {
        let rate = (8_000...384_000).contains(sampleRate) ? sampleRate : 48_000
        dt = 1/rate
        casing = Band(144,1.05,rate:rate)
        roll = Band(610,0.82,rate:rate)
        grit = Band(1_850,0.95,rate:rate)
        spray = Band(5_500,0.86,rate:rate)
        buffeting = Band(115,0.75,rate:rate)
        rush = Band(435,0.68,rate:rate)
        eddies = Band(1_940,0.69,rate:rate)
        let w = 2 * Double.pi * 86 * dt
        let damping = exp(-dt/0.017)
        seamCos = cos(w)*damping
        seamSin = sin(w)*damping
        grainDecay = exp(-dt/0.005)
        change = 1-exp(-dt/0.028)
        gustRate = 1-exp(-dt/0.15)
        gustDepth = 0.09 * sqrt(3*(2-gustRate)/gustRate)
        slowCut = 1-exp(-2 * .pi * 1_600 * dt)
        fastCut = 1-exp(-2 * .pi * 11_000 * dt)
        airCut = 1-exp(-2 * .pi * 6_200 * dt)
        dcRate = 1-exp(-2 * .pi * 18 * dt)
    }

    /// Speeds are in m/s. Tread runs from slick to knobby. Wetness runs
    /// from dry to fully wet. Caller ramps the continuous controls.
    mutating func sample(speed: Double, airSpeed: Double, surface: RoadSurface,
                         tread: Double, wet: Double) -> (tyres: Float, wind: Float) {
        let v = speed.isFinite ? min(65,max(0,speed)) : 0
        let a = airSpeed.isFinite ? min(90,max(0,airSpeed)) : 0
        let knobs = tread.isFinite ? min(1,max(0,tread)) : 0
        let water = wet.isFinite ? min(1,max(0,wet)) : 0
        let target: Double
        switch surface {
        case .paved: target = 0
        case .hardpack: target = 0.45
        case .loose: target = 1
        }
        roughness += change * (target-roughness)
        let travel = v*dt

        // Two contacts with the same seam. The rear wheel follows the
        // front by a wheelbase even when accelerating or braking.
        seamAhead -= travel
        if seamAhead <= 0 {
            if !rear { impact = (0.18+0.042*events.next()) * (1-0.8*roughness) }
            compression += rear ? 0.82*impact : impact
            seamAhead += rear ? 17 + 7*events.next() : 1.03
            rear.toggle()
        }
        let displacement = bounce*seamCos + compression*seamSin
        compression = compression*seamCos - bounce*seamSin
        bounce = displacement
        if abs(bounce)+abs(compression) < 1e-14 { bounce = 0; compression = 0 }

        // Vary tread-block spacing slightly so the buzz follows the wheel
        // without locking to a pure tone. Loose stones excite short bursts.
        phase += travel*pitch
        if phase >= 1 {
            phase -= 1
            pitch = 38 + 6*events.next()
        }
        let treadWave = 1-4*abs(phase-0.5)
        stoneAhead -= travel
        if stoneAhead <= 0 {
            let size = 0.5+0.5*events.next()
            grain += size*size
            stoneAhead += 0.106+0.083*events.next()
        }
        grain = grain < 1e-12 ? 0 : grain*grainDecay
        let coarse = rubber.next(), fine = rubber.next()
        let low = casing.tick(coarse), middle = roll.tick(fine)
        let crunch = grit.tick(coarse), hiss = spray.tick(fine)
        let pace = v/(v+9)
        let blocks = knobs*treadWave
        let base = low*(0.035+0.018*roughness+0.009*knobs)
        let texture = middle*(0.030+0.016*pace+0.013*blocks+0.18*abs(bounce))
        let stones = roughness*(1-0.35*water)*(0.015+0.118*grain/(1+0.56*grain))
        let gritGain = 0.015+0.014*pace+stones
        let sheen = hiss*(0.006+water*(0.017+0.042*pace))
        let road = base + texture + crunch*gritGain + sheen + 0.024*blocks + bounce
        // More high-frequency detail reaches the rider at speed. Wet spray
        // remains bright, while water softens the individual gravel impacts.
        let brightness = pace + water*(1-pace)*0.8
        roadTone += (slowCut+(fastCut-slowCut)*brightness)*(road-roadTone)
        roadDC += dcRate*(roadTone-roadDC)
        let tyres = (roadTone-roadDC) * (2.45*pace)

        // Slow pressure fluctuations and the brighter helmet rush follow
        // apparent air speed independently of tread, surface and wheel speed.
        let breeze = air.next(), whistle = air.next()
        gust += gustRate*(breeze-gust)
        let flutter = 1+min(0.30,max(-0.30,gust*gustDepth))
        let windGain = 2.46*a*a/(a*a+101.4)
        let turbulence = 0.036*buffeting.tick(breeze) + 0.028*rush.tick(whistle)
        let flow = turbulence + (0.008+0.006*windGain)*eddies.tick(breeze)
        airTone += airCut * (flow-airTone)
        let wind = airTone * (1.20*windGain*flutter)
        return (Self.limit(tyres),Self.limit(wind))
    }

    private static func limit(_ x: Double) -> Float {
        Float(x / sqrt(1 + 4*x*x))
    }
}
