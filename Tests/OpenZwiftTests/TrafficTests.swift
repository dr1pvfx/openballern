import simd
import XCTest
@testable import OpenZwift

final class TrafficTests: XCTestCase {
    private let sample = SensorSample(watts:185, rpm:85, bpm:140)

    func testSpacingUsesPedalingTimeAndHonksOncePerCar() throws {
        var flow = TrafficFlow(seed:17)
        for _ in 0..<3000 { flow.advance(0.1, demo:false, moving:false, speed:0, meters:0) }
        XCTAssertNil(flow.pass)
        var elapsed = 0.0, previous = 0.0
        var gaps = Set<Int>()
        for serial in 1...8 {
            for _ in 0...2400 {
                flow.advance(0.1, demo:false, moving:true, speed:10, meters:1)
                elapsed += 0.1
                if flow.pass?.id == serial { break }
            }
            let pass = try XCTUnwrap(flow.pass)
            XCTAssertEqual(pass.id, serial)
            let start = elapsed - pass.age
            XCTAssertTrue((120...240).contains(start - previous))
            gaps.insert(Int(start-previous))
            previous = start
            XCTAssertEqual(flow.honks,serial-1)
            XCTAssertFalse(flow.report(serial))
            for _ in 0..<40 { flow.advance(0.1, demo:false, moving:false, speed:0, meters:0) }
            XCTAssertEqual(flow.honks,serial)
            XCTAssertFalse(flow.report(serial-1))
            XCTAssertTrue(flow.report(serial))
            XCTAssertFalse(flow.report(serial))
            XCTAssertTrue(flow.pass?.showReceipt == true)
            for _ in 0..<30 { flow.advance(0.1, demo:false, moving:false, speed:0, meters:0) }
            XCTAssertTrue(flow.pass?.showReceipt == false)
            XCTAssertEqual(flow.honks,serial)
            XCTAssertEqual(flow.xp,5*serial)
        }
        XCTAssertGreaterThan(gaps.count,1)
    }

    func testExpiresAndCannotBeReplayed() throws {
        var flow = TrafficFlow(seed:6)
        for _ in 0..<115 { flow.advance(0.1, demo:true, moving:true, speed:10, meters:1) }
        let car = try XCTUnwrap(flow.pass)
        XCTAssertTrue(car.canReport)
        XCTAssertEqual(car.remaining,11.7,accuracy:0.001)
        for _ in 0..<120 { flow.advance(0.1, demo:true, moving:true, speed:10, meters:1) }
        XCTAssertFalse(flow.report(car.id))
        XCTAssertEqual(flow.xp,0)
        for _ in 0..<180 { flow.advance(0.1, demo:true, moving:true, speed:10, meters:1) }
        XCTAssertNil(flow.pass)
        XCTAssertFalse(flow.report(car.id))
    }

    func testTrafficDraftOnlyChangesVirtualMotion() {
        var off = Ride(rider:Rider(),source:.bluetooth,mode:.workout,workout:.endurance)
        off.traffic = TrafficFlow(seed:17)
        var on = off
        on.rider.trafficEnabled = true
        var hidden = on
        for _ in 0..<900 {
            off.advance(seconds:1,sample:sample)
            on.advance(seconds:1,sample:sample)
            hidden.advance(seconds:1,sample:sample,trafficVisible:false)
            XCTAssertEqual(on.target,off.target)
            XCTAssertEqual(hidden.speed,off.speed)
            XCTAssertEqual(hidden.distance,off.distance)
            XCTAssertEqual(on.watts,off.watts)
        }
        XCTAssertGreaterThan(on.traffic.honks,2)
        XCTAssertTrue(on.assisted)
        XCTAssertGreaterThan(on.distance,off.distance)
        XCTAssertEqual(on.joules,off.joules)
        XCTAssertEqual(off.traffic.honks,0)
        XCTAssertEqual(hidden.traffic.honks,0)
        XCTAssertEqual(on.points.count,off.points.count)
        XCTAssertEqual(on.summary.trafficXP,0)
    }

    @MainActor
    func testSavedReportsAreLocalAndCreditOnlyOnce() throws {
        let game = Game(previewOnly:true)
        XCTAssertFalse(game.trafficEnabled)
        game.setTraffic(true)
        game.toggleHorn()
        var ride = Ride(rider:game.library.rider,source:.bluetooth,mode:.free)
        ride.traffic = TrafficFlow(seed:4)
        while ride.traffic.pass?.canReport != true && ride.elapsed < 245 {
            ride.advance(seconds:0.1,sample:sample)
        }
        let id = try XCTUnwrap(ride.traffic.pass?.id)
        game.showPreviewRide(ride)
        game.pause()
        game.reportCar(id)
        game.pause()
        game.desktopActive = true
        game.reportCar(id)
        XCTAssertEqual(game.ride.traffic.xp,0)
        game.desktopActive = false
        game.reportCar(id)
        game.reportCar(id)
        game.setTraffic(false)
        XCTAssertNil(game.ride.traffic.pass)
        XCTAssertEqual(game.ride.traffic.xp,5)
        game.finish()
        let data = try JSONEncoder().encode(game.library)
        let saved = try JSONDecoder().decode(Library.self,from:data)
        let result = try XCTUnwrap(saved.history.first)
        XCTAssertEqual(saved.rider.hornMuted,true)
        XCTAssertEqual(saved.rider.trafficEnabled,false)
        XCTAssertEqual(result.trafficReports,1)
        let base = Progression.baseXP(seconds:result.duration,distance:result.distance,ascent:result.ascent)
        XCTAssertEqual(game.progress.rideXP,base+5)
        XCTAssertEqual(Progression(rider:saved.rider,history:[result,result]).rideXP,base+5)
        XCTAssertEqual(Progression(rider:Rider(),history:saved.history).rideXP,0)
        var legacy = result
        legacy.trafficReports = nil
        let oldData = try JSONEncoder().encode(legacy)
        XCTAssertEqual(try JSONDecoder().decode(RideSummary.self,from:oldData).trafficXP,0)
    }

    @MainActor
    func testDemoIsPracticeAndSettingsFollowTheProfile() throws {
        let game = Game(previewOnly:true)
        game.setTraffic(true)
        game.toggleHorn()
        let first = game.library.rider
        game.saveRider(Rider(name:"Second"))
        XCTAssertFalse(game.trafficEnabled)
        XCTAssertFalse(game.hornMuted)
        game.saveRider(first)
        XCTAssertTrue(game.trafficEnabled)
        XCTAssertTrue(game.hornMuted)
        game.advancePreview(seconds:20)
        XCTAssertNil(game.ride.traffic.pass)
        game.start()
        game.advancePreview(seconds:12)
        let car = try XCTUnwrap(game.ride.traffic.pass)
        XCTAssertTrue(car.canReport)
        game.desktopActive = true
        game.advancePreview(seconds:180)
        XCTAssertEqual(game.ride.traffic.pass,car)
        game.desktopActive = false
        game.reportCar(car.id)
        XCTAssertEqual(game.ride.traffic.xp,5)
        game.finish()
        XCTAssertEqual(game.result?.trafficXP,0)
        XCTAssertTrue(game.library.history.isEmpty)
        XCTAssertEqual(game.progress.rideXP,0)
    }

    func testCarClearsRiderBeforeMergingAndFollowsAllWorldsAtLapSeam() {
        var pass = TrafficPass(id:1,car:.init(body:.wagon,paint:0xff7813),approach:5.8,returnLane:1.55)
        XCTAssertLessThan(pass.gap,0)
        pass.age = TrafficPass.honkAt
        XCTAssertEqual(Drafting.lane - pass.lane,1.5,accuracy:0.001)
        pass.age = 2.7
        XCTAssertGreaterThan(pass.gap,3.3)
        pass.age = 4.5
        XCTAssertEqual(pass.lane,pass.returnLane,accuracy:0.001)
        for world in RideWorld.allCases {
            let meters = Float(world.length)-1
            let bones = pass.joints(world:world,meters:meters,distance:Double(meters),speed:6)
            let sample = world.sample(meters+Float(pass.gap))
            let p = sample.point(Float(pass.lane),0.008)
            XCTAssertEqual(bones.count,9)
            XCTAssertLessThan(distance(bones[4].columns.3,SIMD4<Float>(p,1)),0.001)
            for (i,c) in pass.car.wheelCenters.enumerated() {
                let center = bones[4] * SIMD4<Float>(c,1)
                XCTAssertLessThan(distance(bones[5+i].columns.3,center),0.001)
            }
        }
    }
}
