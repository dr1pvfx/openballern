import XCTest
import simd
@testable import OpenZwift

final class VelodromeTests: XCTestCase {
    let world = RideWorld.glenmore

    func testClosedCounterclockwiseOvalOnTheMeasuringLine() {
        XCTAssertEqual(RideWorld.allCases.last, world)
        XCTAssertEqual(RideWorld.RouteGroup.track.routes, [world])
        XCTAssertEqual(world.distanceLabel, "400 m")
        XCTAssertEqual(world.length, 400)
        XCTAssertFalse(world.isStraight)
        let home = world.sample(0)
        let far = world.sample(200)
        XCTAssertLessThan(far.p.x, home.p.x - 60)
        XCTAssertEqual(far.p.z, home.p.z, accuracy: 0.0001)
        XCTAssertEqual(dot(home.forward, far.forward), -1, accuracy: 1e-6)
        var lap: Float = 0
        for meter in 0..<400 {
            let d = Float(meter)
            let a = world.sample(d), b = world.sample(d+1)
            let step = world.riderPosition(b) - world.riderPosition(a)
            XCTAssertEqual(length(step), 1, accuracy: 0.00002)
            XCTAssertEqual(a.p, world.riderPosition(a))
            XCTAssertEqual(a.p, world.sample(d + 400 * 500).p)
            XCTAssertEqual(a.p, world.sample(d - 400).p)
            XCTAssertLessThanOrEqual(dot(b.forward,a.right), 1e-6)
            XCTAssertEqual(a.p.y, home.p.y)
            lap += length(step)
        }
        XCTAssertEqual(lap, 400, accuracy: 0.001)
        XCTAssertEqual(world.riderTurn(at:0).bend, 0, accuracy: 1e-7)
        XCTAssertLessThan(world.riderTurn(at:100).bend, -0.025)
    }

    func testBankRaisesOutsideLanesAndLeavesTrainerLevel() {
        for station: Float in [0,100,200,300,400] {
            let r = world.sample(station)
            let limit: Float = station == 100 || station == 300 ? 29 : 3
            let delta = world.riderPosition(r, lane: Float(Drafting.lane)+1.5) - r.p
            XCTAssertEqual(length(delta), 1.5, accuracy: 1e-5)
            XCTAssertEqual(atan2(delta.y,dot(delta,r.right))*180 / .pi, limit, accuracy: 0.001)
            XCTAssertEqual(world.grade(at: Double(station)), 0)
        }
        for i in 0..<4 {
            let (mesh,start) = Coast.segment(i,world:world)
            XCTAssertTrue(mesh.vertices.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
            let surface = mesh.vertices.prefix(start)
            for ink: UInt32 in [0x55bcef,0x192331,0xdb2542,0x1558b6] {
                XCTAssertTrue(surface.contains { $0.rgb == ink })
            }
            if i.isMultiple(of:2) {
                let ink: UInt32 = i == 0 ? 0x151b29 : 0xe2253d
                let stripe = surface.filter { $0.rgb == ink }
                XCTAssertFalse(stripe.isEmpty)
                let line = world.sample(Float(i*100))
                for v in stripe {
                    let along = dot(V3(v.x,v.y,v.z)-line.p, line.forward)
                    XCTAssertEqual(abs(along), 0.035, accuracy: 0.0001)
                }
            }
        }
    }

    func testFlying200AtEachLapAndSavedGhost() throws {
        var rider = Rider()
        rider.trafficEnabled = true
        var ride = Ride(rider:rider,source:.bluetooth,mode:.free,world:world)
        let sample = SensorSample(watts:185,rpm:85)
        XCTAssertEqual(ride.courseProgressLabel, "LAP 1  /  400 M")
        for _ in 0..<180 {
            ride.advance(seconds:1,sample:sample)
            XCTAssertEqual(ride.sprint.attempts,ride.lap)
            XCTAssertEqual(ride.sprint.startedAt != nil, ride.lapDistance >= 200)
            XCTAssertEqual(ride.traffic.honks,0)
            XCTAssertNil(ride.traffic.pass)
            XCTAssertNil(ride.traffic.parked)
        }
        XCTAssertGreaterThanOrEqual(ride.lap,3)
        XCTAssertEqual(ride.ascent,0)
        XCTAssertEqual(ride.summary.analytics?.laps,ride.lap)
        XCTAssertLessThan(try XCTUnwrap(ride.sprint.best), try XCTUnwrap(ride.previousLap))
        let ghost = try XCTUnwrap(LapGhost(points: ride.points, world:world))
        XCTAssertEqual(ghost.length,400)
        XCTAssertEqual(ghost.time,try XCTUnwrap(ride.summary.analytics?.bestLap))
        XCTAssertEqual(try XCTUnwrap(ghost.pose(lap:2,elapsed:0)).distance,800)
    }

    func testNoPacingDuringTrackRunInAndNoCreditForPartialLap() {
        var ride = Ride(rider:Rider(),source:.bluetooth,mode:.free,world:world,routeOffset:151)
        let sample = SensorSample(watts:210,rpm:90)
        ride.advance(seconds:3,sample:sample,groupPace:20,draftReduction:0.22)
        XCTAssertEqual(ride.speed,ride.unassistedSpeed)
        XCTAssertFalse(ride.assisted)
        ride.advance(seconds:38,sample:sample)
        XCTAssertEqual(ride.routeLap,1)
        XCTAssertNil(ride.previousLap)
        XCTAssertEqual(ride.lap,0)
    }
}
