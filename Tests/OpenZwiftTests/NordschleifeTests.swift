import XCTest
import simd
@testable import OpenZwift

final class NordschleifeTests: XCTestCase {
    func testFullT13LapIsSeparateFromAllChampionshipRaces() throws {
        let world = try XCTUnwrap(RideWorld(rawValue:"gpnordschleife"))
        let circuit = try XCTUnwrap(world.circuit)
        let ring = try XCTUnwrap(circuit.ring)
        XCTAssertEqual(RideWorld.allCases.last,world)
        XCTAssertEqual(world.length,20832)
        XCTAssertEqual(RideWorld(rawValue:"gpnurburgring1")?.length,22835)
        XCTAssertEqual(RideWorld(rawValue:"gpnurburgring4")?.length,5148)
        XCTAssertTrue(circuit.matches("Green Hell"))
        XCTAssertTrue(circuit.matches("Hatzenbach"))
        XCTAssertTrue(circuit.matches("Dottinger Hohe"))
        XCTAssertFalse(circuit.matches("1976"))
        XCTAssertFalse(circuit.matches("2026"))
        XCTAssertEqual(ring.section(at:0).name,"T13")
        XCTAssertEqual(ring.section(at:20831).name,"T13")
        XCTAssertEqual(ring.section(at:20832).name,"T13")
        XCTAssertEqual(ring.section(at:14420).name,"Brünnchen")
        XCTAssertEqual(ring.section(at:18500).name,"Döttinger Höhe")
        XCTAssertEqual(ring.section(at:20100).name,"Tiergarten")
        XCTAssertTrue(zip(ring.sections,ring.sections.dropFirst()).allSatisfy { $0.start < $1.start })
        XCTAssertGreaterThanOrEqual(Set(ring.sections.map(\.name)).count,40)
        XCTAssertTrue(ring.sections.allSatisfy { (7...12).contains($0.width) })
        let line = circuit.line
        XCTAssertEqual(line.points[0].x,0,accuracy:0.01)
        XCTAssertEqual(line.points[0].z,0,accuracy:0.01)
        XCTAssertLessThan(line.sample(0).forward.x,-0.6)
        var ride = Ride(rider:Rider(),source:.bluetooth,mode:.free,world:world,routeOffset:20830)
        ride.advance(seconds:12,sample:SensorSample(watts:220,rpm:85,bpm:125))
        XCTAssertEqual(ride.routeLap,1)
        XCTAssertFalse(ride.routeComplete)
        XCTAssertFalse(ride.partialLap)
        XCTAssertNil(ride.traffic.pass)
    }

    func testLaserProfileAndBanking() throws {
        let world = try XCTUnwrap(RideWorld(rawValue:"gpnordschleife"))
        let circuit = try XCTUnwrap(world.circuit)
        let ring = try XCTUnwrap(circuit.ring)
        let heights = circuit.line.heights
        let summit = try XCTUnwrap(heights.firstIndex(of:circuit.line.high))
        let valley = try XCTUnwrap(heights.firstIndex(of:circuit.line.low))
        XCTAssertTrue((100...230).contains(summit))
        XCTAssertTrue((7950...8190).contains(valley))
        XCTAssertEqual(circuit.line.high-circuit.line.low,293,accuracy:3)
        XCTAssertEqual(Double(world.ascent),522,accuracy:12)
        XCTAssertEqual(ring.crossfall.first,ring.crossfall.last)
        XCTAssertGreaterThan(ring.crossfall.count,20000)
        XCTAssertTrue(ring.crossfall.allSatisfy { $0.isFinite && abs($0)<0.25 })
        for i in [12120,17045] {
            let r = world.sample(Float(i))
            func height(_ x: Float) -> Float {
                world.riderPosition(r,lane:Float(Drafting.lane)+x).y-r.p.y
            }
            XCTAssertEqual(height(0),0,accuracy:0.001)
            XCTAssertEqual(height(4),0.54,accuracy:0.06)
            XCTAssertEqual(height(-4),-0.92,accuracy:0.09)
            XCTAssertGreaterThan(height(-2)-height(-3),0.25)
            XCTAssertLessThan(height(3)-height(2),0.16)
            XCTAssertEqual(world.grade(at:Double(i)),world.grade(at:Double(i+20832)),accuracy:0.001)
        }
    }

    func testKerbsAtBruennchenAndPflanzgarten() {
        for runs in [Nordschleife.leftKerbs,Nordschleife.rightKerbs] {
            XCTAssertTrue(zip(runs,runs.dropFirst()).allSatisfy { $0.upperBound <= $1.lowerBound })
            XCTAssertTrue(runs.allSatisfy { !$0.isEmpty && $0.lowerBound >= 0 && $0.upperBound <= 20832 })
        }
        for i in [14276,14490,15401] {
            XCTAssertTrue(Nordschleife.rightKerbs.contains { $0.contains(i) })
        }
        for i in [14402,14620,15280] {
            XCTAssertTrue(Nordschleife.leftKerbs.contains { $0.contains(i) })
        }
        XCTAssertFalse(Nordschleife.leftKerbs.contains { $0.contains(12120) })
    }

    func testRoadAndSurroundingsAreRegisteredTogether() throws {
        let world = try XCTUnwrap(RideWorld(rawValue:"gpnordschleife"))
        let c = try XCTUnwrap(world.circuit)
        let survey = try XCTUnwrap(c.sites.survey)
        XCTAssertEqual(survey.width[20160],3.75,accuracy:0.05)
        XCTAssertEqual(survey.width[12090],5.5,accuracy:0.05)
        XCTAssertEqual(survey.width[18700],6,accuracy:0.05)
        XCTAssertGreaterThan(survey.rails.filter { $0.x > 0 && $0.y > 0 }.count,8500)
        XCTAssertGreaterThan(survey.fences.filter { $0.x > 0 || $0.y > 0 }.count,2000)
        XCTAssertGreaterThan(survey.woodland.count,2000)
        XCTAssertGreaterThan(survey.ground.count,40000)
        XCTAssertTrue(c.sites.terrain.allSatisfy { !$0.isEmpty })
        for i in [0,1,14,39,53,80,120,121,143,153,170,181,193,198,200,208] {
            let (mesh,split) = Coast.segment(i,world:world)
            XCTAssertGreaterThan(split,0)
            XCTAssertGreaterThan(mesh.vertices.count,split)
            XCTAssertTrue(mesh.vertices.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
            let slabs = mesh.vertices.prefix(split).contains { $0.rgb == 0x948f88 }
            XCTAssertEqual(slabs,[120,121,170].contains(i))
        }
    }
}
