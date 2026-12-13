import Foundation

/// Roller contacts, chain tension, brake rub and the two transients of a shift.
/// All resonators run at the mixer's fixed sample rate.
struct DrivetrainSound {
    private struct Mode {
        let c, s: Double
        var x = 0.0, y = 0.0

        init(_ frequency: Double, _ decay: Double) {
            let w = 2 * Double.pi * frequency / BikeSound.rate
            let damping = exp(-1 / (decay * BikeSound.rate))
            c = damping*cos(w)
            s = damping*sin(w)
        }

        mutating func ring(_ input: Double) -> Double {
            let u = x + input
            x = c*u - s*y
            y = s*u + c*y
            return y
        }
    }

    private var frame = Mode(286,0.011), cage = Mode(1380,0.0032)
    private var roller = Mode(3830,0.0014), disc = Mode(2560,0.0019)
    private var crank = 0.0, link = 0.0, nextLink = 1.0, alternate = false
    private var slap = 0.0, rasp = 0.0, friction = 0.0, low = 0.0
    private var shifting = 0, harder = false
    private var seed: UInt32 = 0x10371d35

    private mutating func noise() -> Double {
        seed = seed &* 1664525 &+ 1013904223
        return Double(Int32(bitPattern:seed)) / 2147483648
    }

    mutating func shift(harder: Bool) {
        self.harder = harder
        shifting = Int(BikeSound.rate * (harder ? 0.046 : 0.079))
        slap += 0.14
        rasp += 0.057
    }

    mutating func sample(rpm: Double, teeth: Double, load: Double, brake: Double) -> Float {
        let turn = rpm / (60 * BikeSound.rate)
        crank += turn
        if crank >= 1 { crank -= 1 }
        // Two power strokes per turn with a small left/right imbalance.
        let stroke = 1 - 0.23 * cos(4 * .pi * crank) + (crank < 0.5 ? 0.04 : -0.04)
        let tension = min(1, rpm/32) * stroke * (0.46 + 0.64*load)
        let white = noise()
        friction += 0.46 * (white-friction)
        low += 0.072 * (friction-low)
        let band = friction-low

        // Inner and outer plates alternate. Slightly uneven spacing keeps
        // the chain from sounding like a perfectly periodic oscillator.
        link += teeth*turn
        var tick = 0.0
        if link >= nextLink {
            link -= nextLink
            alternate.toggle()
            nextLink = 1 + 0.032 * noise()
            tick = (alternate ? 0.083 : 0.066) * tension * (1 + 0.26*white)
            rasp += tick * 0.39
        }
        if shifting > 0 {
            shifting -= 1
            if shifting == 0 {
                slap += (harder ? 0.36 : 0.25) * (0.82 + 0.4*load)
                rasp += harder ? 0.12 : 0.145
            }
        }
        let impact = slap
        slap = 0
        let granular = band * (0.023*tension + rasp)
        rasp *= 0.9988
        let body = frame.ring(impact*0.64 + tick*0.16 + 0.001*tension*white)
        let metal = cage.ring(tick*0.57 + impact*0.5 + granular*0.12)
        let chain = roller.ring(tick + impact*0.52 + granular*0.23)
        let pad = disc.ring(0.013 * brake * band)
        return Float(body + metal + chain + granular + pad + brake*(0.075*low + 0.031*band))
    }
}
