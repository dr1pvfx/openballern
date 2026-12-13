import XCTest
import simd
@testable import OpenZwift

final class RoadProfileTests: XCTestCase {
    func testEveryVirtualProfileUsesRoadDistanceAndRepeatsWithoutSteps() {
        for world in RideWorld.allCases {
            for i in stride(from:0,to:Int(world.length),by:31) {
                let d = Double(i) + 0.375
                let profile = world.roadProfile(at:d)
                let road = world.sample(Float(d))
                let derivative = (world.elevation(at:d+0.01)-world.elevation(at:d-0.01))/0.02
                let rise = profile.grade / hypot(100,profile.grade)
                XCTAssertEqual(rise,derivative,accuracy:1e-8)
                XCTAssertEqual(rise,Double(road.forward.y),accuracy:1e-7)
                XCTAssertEqual(profile.elevation,Double(road.p.y),accuracy:0.001)
                XCTAssertEqual(profile.grade,world.grade(at:d))
            }
            for d in [-0.01,0,0.01] {
                let first = world.roadProfile(at:d)
                let next = world.roadProfile(at:world.length+d)
                XCTAssertEqual(first.grade,next.grade,accuracy:1e-9)
                XCTAssertEqual(first.elevation,next.elevation,accuracy:1e-9)
            }
        }
    }

    func testSustainedClimbMeasuresThreeDimensionalMetresInBothDirections() throws {
        // Exactly 1 km on the equator in TrackMap's spherical projection.
        let lon = 1_000 * 180 / (Double.pi * 6_371_008.8)
        let track = try RealTrack(name:"Ramp",coordinates:[
            GeoPoint(latitude:0,longitude:0,elevation:-36),
            GeoPoint(latitude:0,longitude:lon,elevation:164)
        ])
        XCTAssertEqual(track.length,hypot(1_000,200),accuracy:1e-6)
        for (index,t) in [track,try track.reversed()].enumerated() {
            let world = RideWorld.real(t)
            let sign: Double = index == 0 ? 1 : -1
            let start: Double = index == 0 ? -36 : 164
            for i in 0...100 {
                let distance = Double(i)*world.length/100
                let profile = world.roadProfile(at:distance)
                XCTAssertEqual(profile.elevation,start + sign*Double(i)*2,accuracy:1e-7)
                XCTAssertEqual(profile.grade,sign*20,accuracy:1e-6)
            }
            XCTAssertEqual(world.roadProfile(at:-100).elevation,start,accuracy:1e-7)
            XCTAssertEqual(world.roadProfile(at:world.length+100).elevation,start+sign*200,accuracy:1e-7)
        }
    }

    func testSlowSwitchbackDoesNotCreateAnArtificialPitchOrExtraClimbingWork() throws {
        // Reversing heading nearly cancels the horizontal steering tangent.
        // The entire climb gains only 2 m and should cost 2 m of gravity work.
        let track = try RealTrack(name:"Switchback",coordinates:[
            GeoPoint(latitude:0,longitude:0,elevation:0),
            GeoPoint(latitude:0.001,longitude:0,elevation:1),
            GeoPoint(latitude:0,longitude:0.000002,elevation:2)
        ])
        let reverse = try track.reversed()
        let world = RideWorld.real(track)
        let ds = track.length/2_000
        var gain = 0.0, previous = world.roadProfile(at:0).grade
        for i in 0..<2_000 {
            let d = (Double(i)+0.5)*ds
            let sample = world.roadProfile(at:d)
            let back = reverse.roadProfile(at:track.length-d)
            XCTAssertEqual(sample.elevation,world.elevation(at:d))
            XCTAssertEqual(sample.grade,-back.grade,accuracy:1e-8)
            XCTAssertLessThan(abs(sample.grade-previous),0.1)
            XCTAssertLessThan(abs(sample.grade),2)
            gain += ds*sample.grade/hypot(100,sample.grade)
            previous = sample.grade
        }
        XCTAssertEqual(gain,2,accuracy:0.0001)
    }

    func testSteepOrNoisyBendsStayWithinTheExistingRouteLimit() throws {
        let track = try RealTrack(name:"Tight turn",coordinates:[
            GeoPoint(latitude:0,longitude:0,elevation:0),
            GeoPoint(latitude:0.001,longitude:0,elevation:22),
            GeoPoint(latitude:0,longitude:0.000002,elevation:44)
        ])
        for d in stride(from:0.0,through:track.length,by:0.10) {
            let sample = track.roadProfile(at:d)
            XCTAssertLessThanOrEqual(abs(sample.grade),25.000001)
            XCTAssertEqual(sample.elevation,track.elevation(at:d))
            // The visual tangent and legacy trainer grade stay paired.
            let f = track.sample(Float(d)).forward
            let visual = 100*Double(f.y)/hypot(Double(f.x),Double(f.z))
            XCTAssertEqual(track.grade(at:Double(Float(d))),visual,accuracy:0.00001)
        }
    }
}
