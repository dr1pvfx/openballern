import XCTest
import simd
@testable import OpenZwift

final class GrandPrixTests: XCTestCase {
    let layouts = GrandPrix.circuits

    func testCalendarAndHistoricRoster() throws {
        XCTAssertEqual(layouts.count,161)
        let championship = layouts.filter { $0.year > 0 }
        XCTAssertEqual(championship.count,160)
        XCTAssertEqual(Set(layouts.map(\.venue)).count,78)
        XCTAssertEqual(layouts.filter { $0.year == 2026 }.count,23)
        XCTAssertEqual(championship.filter { $0.layout.mapped }.count,151)
        XCTAssertEqual(championship.reduce(0) { $0 + $1.length },841869)
        XCTAssertEqual(RideWorld(rawValue:"gpmonza2")?.length,10000)
        XCTAssertEqual(RideWorld(rawValue:"gpmonza7")?.length,5793)
        XCTAssertEqual(RideWorld(rawValue:"gpspafrancorchamps1")?.length,14100)
        XCTAssertEqual(RideWorld(rawValue:"gpspafrancorchamps4")?.length,7004)
        XCTAssertNil(RideWorld(rawValue:"gpmonza8"))
        for circuit in layouts {
            let world = RideWorld.grandPrix(circuit)
            XCTAssertTrue(world.id.hasPrefix("gp"))
            XCTAssertNil(world.track)
            XCTAssertFalse(world.isStraight)
            XCTAssertEqual(world.routeGroup,.grandPrix)
            XCTAssertEqual(world.sample(0).p,world.sample(Float(world.length)).p)
            XCTAssertEqual(world.riderPosition(world.sample(0)),world.sample(0).p)
            XCTAssertEqual(world.riderTurn(at:0).road.right,world.riderTurn(at:Float(world.length)).road.right)
            XCTAssertTrue(circuit.visibleBlocks(0).contains(circuit.sections-1))
            XCTAssertTrue(circuit.visibleBlocks(circuit.sections-1).contains(0))
            XCTAssertTrue(circuit.line.heights.allSatisfy(\.isFinite))
            XCTAssertTrue(circuit.line.points.allSatisfy { $0.x.isFinite && $0.z.isFinite })
            let slopes = circuit.line.heights
            for i in slopes.indices where abs(slopes[(i+1)%slopes.count]-slopes[i]) > 0.235 {
                XCTFail("\(world.name) unexpected slope at \(i)")
                break
            }
        }
    }

    func testFindsVenuesAndSeasonsIncludingGaps() throws {
        XCTAssertEqual(layouts.filter { $0.matches("2026") }.count,23)
        XCTAssertEqual(layouts.filter { $0.matches("Monza") }.count,7)
        XCTAssertEqual(layouts.filter { $0.matches("Red Bull Ring") }.map(\.venue),["spielberg"])
        let monza = try XCTUnwrap(RideWorld(rawValue:"gpmonza2")?.circuit)
        XCTAssertTrue(monza.matches("italy"))
        XCTAssertTrue(monza.matches("1956"))
        XCTAssertFalse(monza.matches("1958"))
        XCTAssertTrue(monza.matches("1961"))
        XCTAssertFalse(monza.matches("2026"))
    }

    func testRegisteredTerrainAndFootprints() throws {
        var kinds = Set<String>()
        for c in layouts {
            if !c.layout.mapped {
                XCTAssertNil(c.surroundings,c.layout.id)
                continue
            }
            let map = try XCTUnwrap(c.surroundings,c.layout.id)
            XCTAssertGreaterThan(map.elevation.count,3)
            XCTAssertEqual(map.elevation.first,map.elevation.last)
            for item in map.features {
                kinds.insert(item.kind)
                XCTAssertGreaterThanOrEqual(item.points.count,["barrier","fence"].contains(item.kind) ? 2 : 3)
                XCTAssertTrue(item.points.allSatisfy { $0.count == 2 && $0.allSatisfy(\.isFinite) })
            }
        }
        XCTAssertEqual(kinds,["pit","pit_lane","stand","building","sand","wood","water","barrier","fence"])
        let monza = try XCTUnwrap(RideWorld(rawValue:"gpmonza7")?.circuit)
        XCTAssertTrue(monza.sites.blocks.joined().contains { $0.feature.kind == "stand" })
        XCTAssertTrue(monza.sites.blocks.joined().contains { $0.feature.kind == "pit" })
    }

    func testHistoricAndModernBankingKeepsTheMeasuredLineLevelAcrossTheRoad() throws {
        for (id,d,angle) in [("gpmonza2",6900,-38.66),("gpavus1",7800,43.0),
                             ("gpnurburgring1",13660,11.0),("gpnurburgring1",18645,9.5),
                             ("gpindianapolis1",500,9.2),("gpzandvoort5",940,19.0),("gpzandvoort5",3890,-18.0)] {
            let world = try XCTUnwrap(RideWorld(rawValue:id))
            let road = world.sample(Float(d))
            let outside = world.riderPosition(road,lane:Float(Drafting.lane)+1)
            XCTAssertEqual(world.riderPosition(road),road.p)
            XCTAssertEqual(outside.y-road.p.y,Float(tan(angle * .pi/180)),accuracy:0.0001)
            let mesh = Coast.segment(d/100,world:world).0
            let tint: UInt32 = id == "gpavus1" ? 0x9b624c : id == "gpmonza2" || id == "gpindianapolis1" ? 0x626461 : 0x42454b
            XCTAssertTrue(mesh.vertices.contains { $0.rgb == tint && $0.normal.y > 0 && $0.normal.y < 126 })
        }
    }

    func testCrossoversAreGradeSeparated() throws {
        for (id,under) in [("gpmonza2",3240),("gpsuzuka1",2313),("gpsuzuka2",2321)] {
            let c = try XCTUnwrap(RideWorld(rawValue:id)?.circuit)
            let top = try XCTUnwrap(c.line.bridges.first)
            let p = c.line.points[top]
            func gap(_ q: V3) -> Float { hypot(q.x-p.x,q.z-p.z) }
            let bottom = try XCTUnwrap(c.line.points[(under-80)...(under+80)].min { gap($0)<gap($1) })
            XCTAssertLessThan(gap(bottom),1.5,id)
            XCTAssertGreaterThan(p.y-bottom.y,8.5,id)
            XCTAssertTrue(c.visibleBlocks(under/100).contains(top/100))
        }
    }

    func testEmbankmentsDoNotCoverLowerApproach() throws {
        for (id,under) in [("gpmonza2",3240),("gpsuzuka1",2313),("gpsuzuka2",2321)] {
            let c = try XCTUnwrap(RideWorld(rawValue:id)?.circuit)
            let tiles = c.sites.terrain.flatMap { $0 }
            for d in stride(from:under-120,through:under+120,by:4) {
                let p = c.line.points[d]
                guard let tile = tiles.first(where: { $0.a.x <= p.x && $0.c.x >= p.x && $0.a.z <= p.z && $0.c.z >= p.z })
                else { return XCTFail("No ground below \(id) at \(d)") }
                XCTAssertLessThan(max(tile.a.y,tile.b.y,tile.c.y,tile.d.y),p.y,"\(id) at \(d)")
            }
        }
    }

    func testCircuitsRideThroughSeamsWithTrafficDisabled() throws {
        for id in ["gpsuzuka2","gpmonaco6","gpmonza2","gpnurburgring1","gpmadring1"] {
            let world = try XCTUnwrap(RideWorld(rawValue:id))
            var rider = Rider()
            rider.trafficEnabled = true
            var ride = Ride(rider:rider,source:.demo,mode:.free,world:world,routeOffset:world.length-2)
            ride.advance(seconds:18,sample:SensorSample(),trafficVisible:true)
            XCTAssertGreaterThan(ride.distance,2)
            XCTAssertEqual(ride.routeLap,1)
            XCTAssertFalse(ride.routeComplete)
            XCTAssertNil(ride.traffic.pass)
            XCTAssertNil(ride.traffic.parked)
        }
    }

    func testResidentSectionsIncludeGridKerbsAndSprintGates() throws {
        for id in ["gpmonaco6","gpmonza7","gpsuzuka2","gpmadring1","gpmonza2","gpnurburgring1"] {
            let world = try XCTUnwrap(RideWorld(rawValue:id))
            let c = try XCTUnwrap(world.circuit)
            for block in [0,2,4,c.sections-1] {
                let (mesh,start) = Coast.segment(block,world:world)
                XCTAssertGreaterThan(start,0)
                XCTAssertEqual(mesh.vertices.count%3,0)
                XCTAssertTrue(mesh.vertices.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
                if block == 0 { XCTAssertTrue(mesh.vertices.contains { $0.rgb == 0x141720 }) }
                if block == 2 || block == 4 {
                    let gate = world.sample(Float(block*Coast.block+50))
                    let ink = mesh.vertices.dropFirst(start).filter { $0.rgb == 0x25ec7c }
                    XCTAssertFalse(ink.isEmpty)
                    XCTAssertTrue(ink.allSatisfy { abs(dot(V3($0.x,$0.y,$0.z)-gate.p,cross(up,gate.right))) < 1 })
                }
                if block == c.sections-1 {
                    XCTAssertTrue(mesh.vertices.prefix(start).contains {
                        let p = V3($0.x,$0.y,$0.z)-c.line.points[0]
                        return abs(dot(p,world.sample(0).right)) < 7 && abs(dot(p,cross(up,world.sample(0).right))) < 0.05
                    })
                }
            }
        }
        let world = try XCTUnwrap(RideWorld(rawValue:"gpmonza7"))
        let mesh = Coast.segment(6,world:world).0
        XCTAssertTrue(mesh.vertices.contains { $0.rgb == 0x108557 })
    }
}
