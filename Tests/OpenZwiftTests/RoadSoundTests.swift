import XCTest
@testable import OpenZwift

/// Render directly to statistics. No output device or audio session is used.
final class RoadSoundTests: XCTestCase {
    private struct Level {
        var energy = 0.0, sum = 0.0, difference = 0.0
        var peak = 0.0, previous = 0.0, count = 0.0
        var rms: Double { sqrt(energy/count) }
        var dc: Double { sum/count }
        // Normalize first-difference energy so a louder sound does not
        // automatically count as a brighter one.
        var brightness: Double { sqrt(difference/energy) }

        mutating func record(_ sample: Float) {
            let x = Double(sample)
            energy += x*x
            difference += (x-previous)*(x-previous)
            previous = x
            sum += x
            count += 1
            peak = max(peak,abs(x))
        }
    }

    private func render(_ speed: Double = 30/3.6, rate: Double = 48_000,
                        surface: RoadSurface = .paved, tread: Double = 0, wet: Double = 0)
        -> (tyres: Level, wind: Level) {
        var sound = RoadSound(sampleRate:rate)
        var tyres = Level(), wind = Level()
        for _ in 0..<Int(rate*1.5) {
            let output = sound.sample(speed:speed,airSpeed:speed,surface:surface,tread:tread,wet:wet)
            tyres.record(output.tyres)
            wind.record(output.wind)
        }
        return (tyres,wind)
    }

    func testCruiseLevelsAndSampleRates() {
        for rate: Double in [24_000,44_100,48_000,96_000] {
            let (tyres,wind) = render(rate:rate)
            XCTAssertEqual(tyres.rms,0.063,accuracy:0.007)
            XCTAssertEqual(wind.rms,0.054,accuracy:0.007)
            XCTAssertLessThan(wind.rms,tyres.rms)
            for layer in [tyres,wind] {
                XCTAssertLessThan(abs(layer.dc),0.001)
                XCTAssertLessThan(layer.peak,0.4)
            }
        }
    }

    func testTextureRespondsToGroundWeatherAndSpeed() {
        let cruise = render(), slow = render(3), fast = render(17)
        let hard = render(surface:.hardpack), loose = render(surface:.loose)
        let wet = render(wet:1), knobby = render(tread:1)
        XCTAssertLessThan(slow.tyres.rms,cruise.tyres.rms)
        XCTAssertGreaterThan(fast.tyres.rms,cruise.tyres.rms)
        XCTAssertGreaterThan(fast.tyres.brightness,slow.tyres.brightness)
        XCTAssertLessThan(slow.wind.rms,cruise.wind.rms)
        XCTAssertGreaterThan(fast.wind.rms,cruise.wind.rms)
        XCTAssertGreaterThan(hard.tyres.rms,cruise.tyres.rms)
        XCTAssertGreaterThan(loose.tyres.rms,hard.tyres.rms)
        XCTAssertGreaterThan(loose.tyres.brightness,cruise.tyres.brightness)
        XCTAssertGreaterThan(wet.tyres.brightness,1.5*cruise.tyres.brightness)
        XCTAssertGreaterThan(knobby.tyres.rms,cruise.tyres.rms)
    }

    func testIndependentApparentWindAndWheelMotion() {
        var both = RoadSound(sampleRate:44_100)
        var stillAir = both, parked = both
        for i in 0..<50_000 {
            let speed = Double(i)/2_500
            let combined = both.sample(speed:speed,airSpeed:12,surface:.loose,tread:1,wet:0.6)
            let wheel = stillAir.sample(speed:speed,airSpeed:0,surface:.loose,tread:1,wet:0.6)
            let breeze = parked.sample(speed:0,airSpeed:12,surface:.paved,tread:0,wet:0)
            if combined.tyres != wheel.tyres || combined.wind != breeze.wind ||
                wheel.wind != 0 || breeze.tyres != 0 {
                XCTFail("Wheel and wind streams interacted")
                return
            }
        }
    }

    func testSeamContactsFollowDistanceAcrossSpeedChange() {
        let rate = 48_000
        var road = RoadSound(sampleRate:Double(rate))
        // Cross the first seam at 8.1 metres, then slow to 5 m/s while
        // the rear wheel travels the remaining 1.03 metres.
        let front = 81*rate/100
        let back = front + 206*rate/1_000
        var first = Level(), second = Level(), between = Level()
        for i in 0..<(back+600) {
            let output = road.sample(speed:i < front ? 10 : 5,airSpeed:0,surface:.paved,tread:0,wet:0)
            if (front..<front+600).contains(i) { first.record(output.tyres) }
            if (back..<back+600).contains(i) { second.record(output.tyres) }
            if (front+5_000..<front+5_600).contains(i) { between.record(output.tyres) }
        }
        XCTAssertGreaterThan(first.rms,between.rms*1.2)
        XCTAssertGreaterThan(second.rms,between.rms*1.2)
    }

    func testExtremeInputsAreBoundedAndDoNotPoisonState() {
        let fast = render(80,surface:.loose,tread:1,wet:1)
        for layer in [fast.tyres,fast.wind] {
            XCTAssertGreaterThan(layer.rms,0.08)
            XCTAssertLessThan(layer.peak,0.5)
        }
        var sound = RoadSound(sampleRate:.nan)
        for x: Double in [-5,.infinity,.nan,0] {
            let output = sound.sample(speed:x,airSpeed:x,surface:.hardpack,tread:x,wet:x)
            XCTAssertEqual(output.tyres,0)
            XCTAssertEqual(output.wind,0)
        }
        let recovered = sound.sample(speed:15,airSpeed:10,surface:.paved,tread:0,wet:0)
        XCTAssertTrue(recovered.tyres.isFinite && recovered.wind.isFinite)
    }
}
