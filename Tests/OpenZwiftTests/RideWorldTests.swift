import XCTest
import simd
@testable import OpenZwift

final class RideWorldTests: XCTestCase {
    func testProfilesMatchRoadAndRepeatAtLapBoundary() throws {
        let worlds = RideWorld.allCases
        XCTAssertEqual(worlds.map(\.length),[8000,4000,12000,24000,6000,16000,20000,10000])
        XCTAssertEqual(Set(worlds.map(\.name)).count,worlds.count)
        XCTAssertEqual(Set(worlds.map(\.accent)).count,worlds.count)
        for world in worlds {
            let saved = try JSONEncoder().encode(world)
            XCTAssertEqual(try JSONDecoder().decode(RideWorld.self,from:saved),world)
            let lap = Float(world.length)
            let start = world.sample(0), end = world.sample(lap)
            let offset = end.p-start.p
            XCTAssertLessThan(distance(start.forward,end.forward),0.00001)
            XCTAssertEqual(start.p.y,end.p.y,accuracy:0.0005)
            XCTAssertLessThan(distance(world.sample(-1).p+offset,world.sample(lap-1).p),0.004)
            XCTAssertLessThan(distance(world.sample(1).p+offset,world.sample(lap+1).p),0.004)
            var gain = 0.0, previous = world.elevation(at:0)
            var low = previous, high = previous
            for i in 1...Int(world.length) {
                let v = world.elevation(at:Double(i))
                gain += max(v-previous,0)
                low = min(low,v)
                high = max(high,v)
                previous = v
                guard i%47 == 0 else { continue }
                let road = world.sample(Float(i))
                XCTAssertEqual(Double(road.p.y),v,accuracy:0.001)
                XCTAssertEqual(length(road.forward),1,accuracy:0.00001)
                XCTAssertEqual(dot(road.forward,road.right),0,accuracy:0.00001)
                let rise = Double(road.forward.y)
                let grade = world.grade(at:Double(i))
                XCTAssertEqual(grade,100*rise/sqrt(1-rise*rise),accuracy:0.00001)
                XCTAssertTrue(grade.isFinite)
            }
            XCTAssertEqual(world.minElevation,low,accuracy:0.001)
            XCTAssertEqual(world.maxElevation,high,accuracy:0.001)
            XCTAssertEqual(world.ascent,Int(gain.rounded()))
        }
    }

    func testAllWorldsHaveSceneryAndRepeatBothSprintGates() {
        for world in RideWorld.allCases {
            let backdrop = Coast.horizon(world:world)
            XCTAssertFalse(backdrop.vertices.isEmpty)
            XCTAssertTrue(backdrop.vertices.allSatisfy { (1...3).contains($0.normal.w) })
            XCTAssertEqual(world.sprintStart,250)
            XCTAssertEqual(world.sprintEnd,450)
            for s in [world.sprintStart,world.sprintEnd] {
                for lap in [0,1] {
                    let distance = Double(lap)*world.length+s
                    let (mesh,shadow) = Coast.segment(Int(distance)/Coast.block,world:world)
                    XCTAssertEqual(mesh.vertices.count%3,0)
                    XCTAssertGreaterThan(shadow,0)
                    XCTAssertLessThan(shadow,mesh.vertices.count)
                    let r = world.sample(Float(distance))
                    let green = mesh.vertices.dropFirst(shadow).filter { $0.rgb == 0x25ec7c }
                    XCTAssertFalse(green.isEmpty)
                    XCTAssertTrue(green.allSatisfy {
                        abs(dot(V3($0.x,$0.y,$0.z)-r.p,r.forward)) < 1.4
                    })
                }
            }
        }
    }

    func testOriginalCoastMatchesAzure() {
        XCTAssertEqual(RideRoute.length,RideWorld.azure.length)
        for d in stride(from:0.0,to:RideRoute.length,by:87) {
            let t = d*2*Double.pi/8000
            let expected = 53 + 24*sin(2*t-0.30) - 7*cos(4*t+0.6)
                - 3.5*sin(7*t+0.2) + 1.15*sin(14*t+2.45)
            XCTAssertEqual(RideRoute.elevation(at:d),expected,accuracy:0.000001)
            XCTAssertEqual(RideRoute.grade(at:d),RideWorld.azure.grade(at:d))
            XCTAssertEqual(RideRoute.sample(Float(d)).p,RideWorld.azure.sample(Float(d)).p)
        }
    }
}
