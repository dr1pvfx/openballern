import XCTest
import simd
@testable import OpenZwift

final class RideWorldTests: XCTestCase {
    func testProfilesMatchRoadAndRepeatAtLapBoundary() throws {
        let worlds = RideWorld.allCases
        XCTAssertEqual(worlds.prefix(8).map(\.length),[8000,4000,12000,24000,6000,16000,20000,10000])
        XCTAssertEqual(worlds.prefix(8).map(\.id),["azure","dunes","fjord","alpine","blossom","canyon","ember","midnight"])
        XCTAssertEqual(worlds.count,186)
        XCTAssertEqual(worlds.prefix(25).reduce(0) { $0 + $1.length },300_400)
        XCTAssertEqual(Set(worlds.map(\.id)).count,worlds.count)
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

    func testFlatCoursesStayLevelAcrossLaps() {
        let flats = RideWorld.allCases.prefix(25).filter(\.isFlat)
        XCTAssertEqual(flats.count, 9)
        XCTAssertEqual(Set(flats.map(\.scenery)).count, 9)
        XCTAssertFalse(flats.contains(where: \.isStraight))
        for world in flats {
            XCTAssertEqual(world.ascent, 0)
            XCTAssertEqual(world.minElevation, world.maxElevation)
            for d in stride(from: -4.5, through: world.length + 5, by: 3.25) {
                let profile = world.roadProfile(at: d)
                XCTAssertEqual(profile.grade, 0)
                XCTAssertEqual(profile.elevation, world.minElevation)
                let road = world.sample(Float(d))
                XCTAssertEqual(road.forward.y, 0)
            }

            var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free, world: world,
                            routeOffset: world.length - 5)
            ride.advance(seconds: 12, sample: SensorSample(watts: 185, rpm: 85), trafficVisible: false)
            XCTAssertEqual(ride.routeLap, 1)
            XCTAssertGreaterThan(ride.speed, 0)
            XCTAssertEqual(ride.ascent, 0)
            XCTAssertTrue(ride.points.allSatisfy { $0.grade == 0 })
        }
    }

    func testFlatLoopsCloseAtFullLengthWithoutCrossingsOrSeamJumps() {
        let loops = RideWorld.RouteGroup.flat.routes
        XCTAssertEqual(loops.map(\.length).sorted(), [3000,5000,8000,10000,15000,20000,25000,40000])
        for world in loops {
            let lap = Int(world.length)
            let start = world.sample(0)
            XCTAssertEqual(world.sample(Float(lap)).p, start.p, world.name)
            XCTAssertEqual(world.sample(-0.5).p, world.sample(Float(lap)-0.5).p, world.name)
            XCTAssertEqual(world.sample(Float(lap * 5)+1).p, world.sample(1).p, world.name)
            var previous = start
            var winding: Float = 0
            var cells = [SIMD2<Int>: [Int]]()
            for i in 1...lap {
                let r = world.sample(Float(i))
                let step = r.p - previous.p
                XCTAssertEqual(length(step), 1, accuracy: 0.0015, world.name)
                XCTAssertGreaterThan(dot(normalize(step), previous.forward), 0.9998, world.name)
                winding += atan2(dot(r.forward, previous.right), dot(r.forward, previous.forward))
                previous = r
                // Keep non-adjacent stretches clear of each other and their verges.
                if i.isMultiple(of: 10) {
                    XCTAssertGreaterThan(dot(world.terrainRight(r), r.right), 0.3, world.name)
                    let cell = SIMD2(Int(floor(r.p.x / 40)), Int(floor(r.p.z / 40)))
                    for dx in -1...1 {
                        for dz in -1...1 {
                            for j in cells[cell &+ SIMD2(dx,dz)] ?? [] where min(i-j, lap-i+j) > 80 {
                                XCTAssertGreaterThan(distance(r.p, world.sample(Float(j)).p), 40, world.name)
                            }
                        }
                    }
                    cells[cell,default: []].append(i)
                }
            }
            XCTAssertEqual(abs(winding), 2 * .pi, accuracy: 0.001, world.name)
        }
    }

    func testFlatFinishGateStaysAtTheLapLine() {
        for world in RideWorld.RouteGroup.flat.routes {
            let start = world.sample(0)
            for block in [0, Int(world.length) / Coast.block] {
                let (mesh, shadow) = Coast.segment(block, world: world)
                let gate = mesh.vertices.dropFirst(shadow).filter { $0.rgb == world.accent }
                XCTAssertFalse(gate.isEmpty, world.name)
                XCTAssertTrue(gate.allSatisfy {
                    abs(dot(V3($0.x,$0.y,$0.z)-start.p, start.forward)) < 0.5
                }, world.name)
            }
        }
    }

    func testFlatRoadsTurnBothWaysAndCarryStraightLineSpeed() {
        for world in RideWorld.RouteGroup.flat.routes {
            var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free, world: world,
                            routeOffset: world.length - 100)
            let air = RoadAir(elevation: world.minElevation, weather: nil, heading: 0)
            let straight = ride.physics.load(grade: 0, air: air)
            let sample = SensorSample(watts: 300, rpm: 90)
            ride.speed = 20
            var left = false, right = false
            for _ in 0..<400 {
                let bend = world.riderTurn(at: Float(ride.routeDistance)).bend
                left = left || bend < -0.005
                right = right || bend > 0.005
                let expected = straight.step(speed: ride.speed, wheelWatts: 300 * ride.physics.efficiency, seconds: 0.1)
                let before = ride.distance
                ride.advance(seconds: 0.1, sample: sample, trafficVisible: false)
                XCTAssertEqual(ride.speed, expected.speed, accuracy: 1e-9, world.name)
                XCTAssertEqual(ride.distance - before, expected.meters, accuracy: 1e-9, world.name)
                XCTAssertEqual(ride.brakeWatts, 0, world.name)
                XCTAssertEqual(ride.simulationGrade, 0, world.name)
            }
            XCTAssertTrue(left && right, world.name)
        }
    }

    @MainActor
    func testPickerReachesEveryCourseAndPreservesFlatRouteOrder() {
        XCTAssertEqual(Set(WorldGrid.courses), Set(RideWorld.allCases))
        for group in RideWorld.RouteGroup.allCases {
            XCTAssertEqual(group.routes.count, group == .track ? 1 : group == .grandPrix ? 161 : 8)
            XCTAssertTrue(group.routes.allSatisfy { $0.routeGroup == group })
        }
        let flat = RideWorld.RouteGroup.flat.routes
        XCTAssertTrue(flat.allSatisfy(\.isFlat))
        XCTAssertEqual(Array(flat.prefix(4)), [.neonStraight, .polarStraight, .coastStraight, .desertStraight])
        XCTAssertEqual(RideWorld.RouteGroup.originals.routes.first, .dunes)
        XCTAssertEqual(RideWorld.RouteGroup.hills.routes.first, .neonSprint)
    }

    func testLongCoastalSceneryPastOriginalLap() {
        for world in [RideWorld.beaconRoad, .coastStraight] {
            let (mesh, _) = Coast.segment(Int(world.length) / Coast.block - 1, world: world)
            XCTAssertFalse(mesh.vertices.isEmpty)
            XCTAssertTrue(mesh.vertices.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        }
    }

    func testAllWorldsHaveSceneryAndRepeatBothSprintGates() {
        for world in RideWorld.allCases where world.circuit == nil {
            let backdrop = Coast.horizon(world:world)
            XCTAssertFalse(backdrop.vertices.isEmpty)
            XCTAssertTrue(backdrop.vertices.allSatisfy { (1...3).contains($0.normal.w) })
            XCTAssertEqual(world.sprintStart,world == .glenmore ? 200 : 250)
            XCTAssertEqual(world.sprintEnd,world == .glenmore ? 400 : 450)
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
