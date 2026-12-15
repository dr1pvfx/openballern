import XCTest
@testable import OpenZwift

final class CorneringTests: XCTestCase {
    // A flat straight into a 12 m radius semicircle, then a straight return.
    private func bend() throws -> RideWorld {
        let chain = (0...100).map { i -> SIMD3<Double> in
            let s = Double(i)*4, arc = 12 * Double.pi
            if s < 120 { return .init(0,0,-s) }
            if s > 120 + arc { return .init(24,0,-120 + (s-120-arc)) }
            let turn = (s-120)/12
            return .init(12*(1-cos(turn)),0,-120-12*sin(turn))
        }
        let track = try RealTrack(name:"Switchback",note:"Synthetic",map:TrackMap(latitude:53,longitude:10),
                                  ids:("forward","reverse"),length:400,samples:chain)
        return .real(track)
    }

    func testBrakeAheadOfTightBendsAndReleaseOnExit() throws {
        let course = try bend()
        var ride = Ride(rider:Rider(),source:.bluetooth,mode:.free,world:course)
        ride.speed = 14
        let sample = SensorSample(watts:300,rpm:83)
        var firstBrake: Double?
        var minimum = 100.0
        for _ in 0..<500 {
            let v = ride.speed
            ride.advance(seconds:0.1,sample:sample)
            if ride.brakeWatts > 0 && firstBrake == nil {
                firstBrake = ride.distance
                XCTAssertGreaterThan(BikeSoundFrame.riding(ride,cadence:83,speaking:false,mix:BikeMix()).brake,0)
                var paused = ride
                paused.speed = 0
                XCTAssertEqual(BikeSoundFrame.riding(paused,cadence:0,speaking:false,mix:BikeMix()).brake,0)
            }
            XCTAssertGreaterThan(ride.speed-v,-0.5)
            if (130.0...150.0).contains(ride.distance) { minimum = min(ride.speed,minimum) }
            if ride.distance > 205 { break }
        }
        XCTAssertTrue((45.0...120.0).contains(try XCTUnwrap(firstBrake)))
        XCTAssertEqual(minimum,sqrt(12*0.45*9.80665),accuracy:0.3)
        XCTAssertGreaterThan(ride.speed,minimum+0.9)
        XCTAssertEqual(ride.brakeWatts,0)
        XCTAssertEqual(ride.joules,300*ride.elapsed,accuracy:0.0001)
    }

    func testVisibilityOfWetAndLooseSurfaceEffectsAndStraightRoads() throws {
        let track = try XCTUnwrap(bend().track)
        var plan = RoadBends()
        let fast = RoadLoad.Step(speed:7,meters:0.7)
        func result(_ surface:RoadSurface, wet:Double, at d:Double) -> RoadLoad.Step {
            plan.update(track:track,at:d,surface:surface,wet:wet)
            return plan.apply(fast,from:7,at:d,seconds:0.1,inertia:86)
        }
        XCTAssertEqual(result(.paved,wet:0,at:136).speed,7)
        XCTAssertGreaterThan(result(.paved,wet:0.0007,at:136).brakeWatts,0)
        XCTAssertGreaterThan(result(.loose,wet:0,at:136).brakeWatts,0)
        XCTAssertEqual(result(.loose,wet:0,at:210).speed,7)
    }

    func testDraftExitPreservesMomentumWhileGroupTowIsExplicit() throws {
        let track = try RealTrack(name:"North",coordinates:[
            .init(latitude:53,longitude:10,elevation:0), .init(latitude:53.03,longitude:10,elevation:0)
        ])
        var ride = Ride(rider:Rider(),source:.bluetooth,mode:.free,world:.real(track))
        ride.advance(seconds:65,sample:SensorSample(watts:220,rpm:85),draftReduction:0.22)
        XCTAssertEqual(ride.assistance,.draft)
        let v = ride.speed
        XCTAssertGreaterThan(v,ride.unassistedSpeed)
        ride.advance(seconds:0.01,sample:SensorSample(watts:0,rpm:0))
        XCTAssertEqual(ride.speed,v,accuracy:0.01)
        XCTAssertEqual(ride.assistance,.none)
        ride.advance(seconds:15,sample:SensorSample(watts:220,rpm:85),groupPace:14)
        XCTAssertEqual(ride.assistance,.band)
        XCTAssertGreaterThan(ride.speed,ride.unassistedSpeed)
    }
}
