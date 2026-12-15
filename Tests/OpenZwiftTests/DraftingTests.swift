import XCTest
import simd
@testable import OpenZwift

final class DraftingTests: XCTestCase {
    let sample = SensorSample(watts:220,rpm:85)

    func testTimeWeightedCdAAndRecovery() throws {
        var average = DragAverage()
        XCTAssertNil(average.value)
        average.record(0.4,seconds:2.7)
        average.record(0.2,seconds:1.5)
        XCTAssertEqual(try XCTUnwrap(average.value),0.3,accuracy:1e-10)
        average.record(0.35,seconds:4)
        XCTAssertEqual(try XCTUnwrap(average.value),0.35,accuracy:1e-10)

        var ride = Ride(rider:Rider(),source:.bluetooth,mode:.free)
        let base = ride.physics.cda
        ride.advance(seconds:4,sample:sample)
        ride.advance(seconds:1.5,sample:sample,draftReduction:0.3)
        XCTAssertEqual(ride.cda3s,base * 0.85,accuracy:1e-8)
        ride.advance(seconds:1.5,sample:sample,draftReduction:0.3)
        XCTAssertEqual(ride.cda3s,base * 0.7,accuracy:1e-8)
        ride.advance(seconds:3,sample:sample)
        XCTAssertEqual(ride.cda3s,base,accuracy:1e-8)
    }

    func testWakeTracksRenderedGapClassAndAlignmentAcrossSeam() throws {
        var pack = RiderPack()
        let rider = OnlineRider(id:"1",name:"Leader",distance:1,speed:10,watts:210,rpm:80,
                                bike:"brff",color:0x333333,green:false,demo:true)
        let pose = try XCTUnwrap(pack.update([rider],distance:3998,world:.dunes,now:0).first)
        XCTAssertEqual(pose.gap,3)
        XCTAssertGreaterThan(pose.draftReduction(demo:true),0.25)
        XCTAssertEqual(pose.draftReduction(demo:false),0)
        XCTAssertGreaterThan(Drafting.rider(gap:2,offset:0),Drafting.rider(gap:7,offset:0))
        XCTAssertGreaterThan(Drafting.rider(gap:7,offset:0),Drafting.rider(gap:7,offset:1))
        for gap in [-10.0,0,1.5,18,30] { XCTAssertEqual(Drafting.rider(gap:gap,offset:0),0) }
        XCTAssertLessThan(Drafting.sheltered(0.3,speed:10,air:RoadAir(density:1.2,cross:6)),0.1)
        XCTAssertEqual(Drafting.sheltered(0.3,speed:10,air:RoadAir(density:1.2,head:-11)),0)
    }

    func testCutInPaceCatchAndDistanceLimit() {
        var pass = TrafficPass(id:1,car:.init(body:.wagon,paint:0xff7813),approach:5.8,returnLane:1.25)
        for _ in 0..<32 { pass.advance(0.1,speed:10,meters:1) }
        XCTAssertTrue(pass.leading)
        XCTAssertEqual(pass.leadSpeed,13,accuracy:1e-8)
        XCTAssertEqual(pass.gap,3.65,accuracy:1e-6)
        let close = pass.reduction
        XCTAssertGreaterThan(close,0.45)
        for _ in 0..<40 { pass.advance(0.1,speed:10,meters:1) }
        XCTAssertEqual(pass.gap,15.65,accuracy:1e-6)
        XCTAssertLessThan(pass.reduction,close)
        for _ in 0..<229 {
            pass.advance(0.1,speed:20,meters:2)
            XCTAssertGreaterThanOrEqual(pass.gap,3.65)
            XCTAssertTrue(pass.leading)
        }
        XCTAssertEqual(pass.leadSpeed,20)
        XCTAssertEqual(pass.gap,3.65,accuracy:1e-6)
        pass.advance(0.1,speed:20,meters:2)
        XCTAssertFalse(pass.leading)
        XCTAssertEqual(pass.reduction,0)
        pass.advance(0.1,speed:25,meters:2.5)
        XCTAssertGreaterThan(pass.gap,3.65)
    }

    func testCarAndRiderWakesDoNotStackAndRespectExclusions() {
        var ride = Ride(rider:Rider(),source:.demo,mode:.free)
        ride.rider.trafficEnabled = true
        ride.advance(seconds:11.5,sample:sample)
        let car = ride.traffic.pass?.reduction ?? 0
        XCTAssertGreaterThan(car,0.3)
        var hidden = ride, sprint = ride, test = ride, group = ride
        ride.advance(seconds:0.01,sample:sample,draftReduction:0.3)
        XCTAssertEqual(ride.dragReduction,car,accuracy:1e-8)
        XCTAssertTrue(ride.draftingCar)
        hidden.advance(seconds:0.01,sample:sample,trafficVisible:false)
        sprint.distance = 201
        sprint.advance(seconds:0.01,sample:sample,draftReduction:0.3)
        test.mode = .twenty
        test.advance(seconds:0.01,sample:sample)
        group.advance(seconds:0.01,sample:sample,groupPace:12)
        for excluded in [hidden,sprint,test,group] {
            XCTAssertEqual(excluded.dragReduction,0)
            XCTAssertFalse(excluded.draftingCar)
        }
    }

    func testContactMovesOnlyTheIntendedLimbAndReturnsToPedalling() {
        let scooters = TrafficScooter.allCases.map(ParkedTraffic.Kind.scooter)
        let cars = TrafficCar.Body.allCases.map { ParkedTraffic.Kind.car(TrafficCar(body:$0,paint:0xff7813)) }
        for kind in scooters + cars {
            var object = ParkedTraffic(id:1,kind:kind,gap:0,speed:10)
            func pose() -> [simd_float4x4] {
                Cyclist.skeleton(matrix_identity_float4x4,phase:0,roll:0,activity:1,roadside:RoadsideGesture(object))
            }
            object.gap = object.contact
            let resting = pose()
            object.arm()
            let action = pose()
            let moved = object.scooter ? 14 : 7
            let still = object.scooter ? 7 : 14
            XCTAssertGreaterThan(action[moved].columns.3.x,resting[moved].columns.3.x+0.3)
            XCTAssertEqual(action[still].columns.3,resting[still].columns.3)
            object.advance(0.5,speed:10,meters:5)
            XCTAssertEqual(pose()[moved].columns.3,resting[moved].columns.3)
        }
    }

    func testOnlyTheNearMirrorDetachesAtToeContact() throws {
        for body in TrafficCar.Body.allCases {
            try checkMirror(TrafficCar(body:body,paint:0xff7813))
        }
    }

    private func checkMirror(_ car: TrafficCar) throws {
        let parked = car.mesh(parked:true).vertices
        let moving = car.mesh().vertices
        XCTAssertEqual(parked.count,moving.count)
        let mirror = parked.filter { $0.normal.w == 9 }
        XCTAssertTrue(mirror.contains { $0.rgb == car.paint })
        XCTAssertTrue(mirror.contains { $0.rgb == 0x92acbc })
        XCTAssertTrue(mirror.allSatisfy { distance(V3($0.x,$0.y,$0.z),car.driverMirror) < 0.26 })
        XCTAssertTrue(zip(parked,moving).allSatisfy { a,b in
            a.x == b.x && a.y == b.y && a.z == b.z && a.rgb == b.rgb &&
                (a.normal.w == b.normal.w || (a.normal.w == 9 && b.normal.w == 4))
        })

        var item = ParkedTraffic(id:1,kind:.car(car),gap:0,speed:10)
        item.arm()
        XCTAssertNil(item.impactAge)
        item.advance(-item.contact/10,speed:10,meters:-item.contact)
        XCTAssertEqual(try XCTUnwrap(item.impactAge),0,accuracy:1e-6)
        let rider = Cyclist.skeleton(matrix_identity_float4x4,phase:0,roll:0,activity:0,roadside:RoadsideGesture(item))
        let toe = rider[7].point(V3(-0.01,0.034,-0.098))
        let target = car.driverMirror + V3(ParkedTraffic.carLane-Float(Drafting.lane),0.008,-Float(item.gap))
        XCTAssertLessThan(distance(toe,target),0.11)
        item.advance(0.2,speed:10,meters:2)
        let joints = item.joints(world:.azure,meters:100)
        let position = (joints[4].inverse * joints[9]).point(car.driverMirror)
        XCTAssertGreaterThan(position.y,car.driverMirror.y+0.4)
        XCTAssertLessThan(position.z,car.driverMirror.z-2)
    }

    @MainActor
    func testRoadsideActionRequiresActiveVisibleTraffic() throws {
        let game = Game(previewOnly:true)
        game.setTraffic(true)
        var ride = Ride(rider:game.library.rider,source:.demo,mode:.free)
        while ride.traffic.parked?.canAct != true && ride.elapsed < 40 {
            ride.advance(seconds:0.1,sample:sample)
        }
        let id = try XCTUnwrap(ride.traffic.parked?.id)
        game.showPreviewRide(ride)
        game.pause()
        game.interactWithTraffic(id)
        game.pause()
        game.desktopActive = true
        game.interactWithTraffic(id)
        XCTAssertEqual(game.ride.traffic.parked?.armed,false)
        game.desktopActive = false
        game.interactWithTraffic(id)
        XCTAssertEqual(game.ride.traffic.parked?.armed,true)
        game.setTraffic(false)
        XCTAssertNil(game.ride.traffic.parked)
    }

    func testParkedObjectsRespondOnceAtContactAndUseSeparateJoints() throws {
        var flow = TrafficFlow(seed:4)
        func step() { flow.advance(0.1,demo:true,moving:true,speed:10,meters:1) }
        step()
        for scooter in [true,false] {
            for _ in 0..<220 {
                if flow.parked?.canAct == true { break }
                step()
            }
            let item = try XCTUnwrap(flow.parked)
            XCTAssertEqual(item.scooter,scooter)
            XCTAssertFalse(flow.interact(item.id-1))
            XCTAssertTrue(flow.interact(item.id))
            XCTAssertFalse(flow.interact(item.id))
            XCTAssertNil(flow.parked?.impactAge)
            let mesh = item.kind.mesh()
            let joint = scooter ? 4 : 9
            XCTAssertTrue(mesh.vertices.contains { $0.normal.w == Int8(joint) })
            let before = item.joints(world:.azure,meters:100)
            for _ in 0..<20 { step() }
            let hit = try XCTUnwrap(flow.parked)
            XCTAssertNotNil(hit.impactAge)
            let after = hit.joints(world:.azure,meters:120)
            XCTAssertGreaterThan(distance(before[joint].columns.1,after[joint].columns.1),0.2)
            if !scooter {
                XCTAssertLessThan(distance(before[4].columns.3,after[4].columns.3),0.001)
                XCTAssertGreaterThan(distance(after[4].columns.3,after[9].columns.3),0.5)
            }
        }
        flow.clear()
        XCTAssertNil(flow.parked)
        XCTAssertNil(flow.pass)
    }
}
