import Foundation

enum HubVoice: String, CaseIterable, Sendable {
    case stock = "Stock"
    case chrisKing = "Chris King"
    case dtSwiss = "DT Swiss 240"
    case hope = "Hope Pro 5"
    case onyx = "Onyx Vesper"
    case philWood = "Phil Wood"

    var description: String {
        switch self {
        case .stock: return "Light, spaced pawl clicks"
        case .chrisKing: return "High, singing RingDrive buzz"
        case .dtSwiss: return "Crisp, hollow star ratchet"
        case .hope: return "Fast, bright alternating pawls"
        case .onyx: return "Silent sprag clutch"
        case .philWood: return "Round, low five-pawl chatter"
        }
    }

    /// Points around one turn of the shell relative to the cassette. Model
    /// variants here are the King Boost, 240 Road EXP and standard Pro 5.
    var engagements: Int {
        switch self {
        case .stock: return 24
        case .chrisKing: return 72
        case .dtSwiss: return 36
        case .hope: return 108
        case .onyx: return 0
        case .philWood: return 40
        }
    }
}

/// One mono generator per wheel. Four damped modes ring at fixed frequencies.
/// Only the impact train follows the wheel, so a slow wheel produces individual
/// metal ticks and a fast one naturally sweeps through the shell resonances.
struct FreehubSound: Sendable {
    private typealias Modes = SIMD4<Double>

    /// Original voicings. The four modes represent the hub shell, drive ring,
    /// spring and contact transient. The secondary impulse models seating
    /// after first contact, with more spread for independently moving pawls.
    private struct Voice: Sendable {
        let hz, decayMS, mix: Modes
        let gain, grit, secondMS, secondGain: Double

        static func preset(_ hub: HubVoice) -> Self {
            switch hub {
            case .stock:
                return Self(hz: Modes(1060, 2470, 4610, 7830), decayMS: Modes(2.6, 1.7, 0.9, 0.38),
                            mix: Modes(0.54, 0.68, 0.52, 0.37), gain: 0.26, grit: 0.44, secondMS: 0.36, secondGain: 0.36)
            case .chrisKing:
                return Self(hz: Modes(1320, 3160, 5340, 8710), decayMS: Modes(1.8, 1.45, 1.02, 0.63),
                            mix: Modes(0.54, 0.65, 0.63, 0.42), gain: 0.24, grit: 0.38, secondMS: 0.12, secondGain: 0.14)
            case .dtSwiss:
                return Self(hz: Modes(920, 2030, 4060, 7390), decayMS: Modes(1.85, 1.52, 1.05, 0.46),
                            mix: Modes(0.66, 0.63, 0.54, 0.42), gain: 0.29, grit: 0.37, secondMS: 0.21, secondGain: 0.22)
            case .hope:
                return Self(hz: Modes(1560, 3540, 6120, 9360), decayMS: Modes(1.7, 1.4, 0.84, 0.44),
                            mix: Modes(0.42, 0.63, 0.67, 0.49), gain: 0.23, grit: 0.38, secondMS: 0.17, secondGain: 0.31)
            case .philWood:
                return Self(hz: Modes(710, 1710, 3390, 5720), decayMS: Modes(2.3, 1.4, 0.78, 0.45),
                            mix: Modes(0.72, 0.63, 0.41, 0.22), gain: 0.20, grit: 0.42, secondMS: 0.49, secondGain: 0.43)
            case .onyx:
                return Self(hz: .zero, decayMS: .one, mix: .zero, gain: 0, grit: 0, secondMS: 0, secondGain: 0)
            }
        }
    }

    private let rate, gritDecay, gritScale, highPass: Double
    private var selected: HubVoice?
    private var voice = Voice.preset(.stock)
    private var real = Modes.zero, imaginary = Modes.zero
    private var cosine = Modes.zero, sine = Modes.zero
    private var turns = 0.0, carry = 0.0, second = 0.0, grit = 0.0, dc = 0.0
    private var secondIn = 0, tail = 0
    private var seed: UInt32 = 0x9E3779B9

    init(sampleRate: Double) {
        rate = sampleRate.isFinite && sampleRate >= 8000 && sampleRate <= 384000 ? sampleRate : 48000
        gritScale = sqrt(48000 / rate)
        gritDecay = exp(-1 / (0.00032 * rate))
        highPass = 1 - exp(-2 * .pi * 180 / rate)
    }

    private mutating func tune(_ hub: HubVoice) {
        selected = hub
        // A previous shell can still finish ringing after a switch to silent.
        guard hub != .onyx else { return }
        voice = Voice.preset(hub)
        for i in 0..<4 {
            let w = 2 * Double.pi * min(voice.hz[i] / rate, 0.43)
            let decay = exp(-1000 / (rate * voice.decayMS[i]))
            cosine[i] = decay * cos(w)
            sine[i] = decay * sin(w)
        }
    }

    // Local deterministic noise, no system RNG, locks or allocation in the mixer.
    private mutating func noise() -> Double {
        seed ^= seed << 13
        seed ^= seed >> 17
        seed ^= seed << 5
        return Double(Int32(bitPattern: seed)) / 2147483648
    }

    /// Feed relative revolutions per second. Zero holds the angle and allows
    /// the last impact to decay, even if the bicycle itself is still moving.
    mutating func sample(voice hub: HubVoice, revolutionsPerSecond: Double) -> Float {
        if selected != hub { tune(hub) }
        let rps = revolutionsPerSecond.isFinite ? min(40, max(0, revolutionsPerSecond)) : 0
        let points = Double(hub.engagements)
        let before = turns * points
        turns += rps / rate
        let after = turns * points
        if turns >= 1 { turns -= 1 }

        var strike = carry
        carry = 0
        if secondIn > 0 {
            secondIn -= 1
            if secondIn == 0 { strike += second }
        }
        if Int(after) > Int(before) {
            // Slight eccentricity repeats once per turn. The two sets of
            // three pawls on a Pro 5 strike on alternating half-tooth steps.
            let bank = hub == .hope && Int(after) % 2 == 1 ? 0.78 : 1
            let runout = 1 + 0.09 * cos(2 * .pi * turns)
            let gain = voice.gain * bank * runout * (1 + 0.14 * noise())
            let energy = gain * sqrt(4.2 / max(4.2, rps))
            // Split the impulse across sample boundaries at the true contact
            // time. Quantizing this to whole samples gives audible pitch grit.
            let weight = min(1, (after - Double(Int(after))) * rate / (points * rps))
            strike += energy * weight
            carry = energy * (1 - weight)
            second = energy * voice.secondGain * (1 + 0.35 * noise())
            secondIn = max(1, Int(voice.secondMS * 0.001 * rate * (1 + 0.23 * noise())))
            tail = Int(rate * 0.06)
        }

        guard tail > 0 else { return 0 }
        tail -= 1
        grit = grit * gritDecay + strike * voice.grit * gritScale
        let excitation = strike + grit * noise()
        let x = real + voice.mix * excitation
        real = x * cosine - imaginary * sine
        imaginary = x * sine + imaginary * cosine
        let sound = imaginary.sum()
        dc += (sound - dc) * highPass
        let ac = sound - dc
        // Smooth headroom limit during rapid overlapping impacts.
        return Float(ac / sqrt(1 + 1.3 * ac * ac))
    }
}
