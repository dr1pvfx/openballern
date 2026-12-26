import XCTest
@testable import OpenZwift

final class GroupRideTests: XCTestCase {
    let source = SensorSample(watts:185,rpm:85,bpm:130)

    func testInterpolatedSprintAndPauseForfeit() {
        for world in RideWorld.allCases {
            var clock = SprintClock()
            clock.advance(world:world,from:world.sprintStart-1,to:world.sprintStart+3,at:0,duration:1)
            XCTAssertEqual(clock.startedAt,0.25)
            clock.interrupt()
            clock.advance(world:world,from:world.sprintEnd-2,to:world.sprintEnd+2,at:20,duration:1)
            XCTAssertNil(clock.best)
            let lap = world.length
            clock.advance(world:world,from:lap+world.sprintStart-1,to:lap+world.sprintStart+3,at:100,duration:1)
            clock.advance(world:world,from:lap+world.sprintEnd-2,to:lap+world.sprintEnd+2,at:120,duration:1)
            XCTAssertEqual(clock.attempts,1)
            XCTAssertEqual(clock.best,20.25)
        }
    }

    func testNoPaceDuringTestsOrSprintsAndNoChangesToWorkoutPower() {
        let rider = Rider()
        for mode in Mode.allCases {
            var paced = Ride(rider:rider,source:.bluetooth,mode:mode)
            var solo = paced
            paced.advance(seconds:9,sample:source,groupPace:14)
            solo.advance(seconds:9,sample:source)
            XCTAssertEqual(paced.joules,solo.joules)
            XCTAssertEqual(paced.watts,solo.watts)
            XCTAssertEqual(paced.target,solo.target)
            XCTAssertEqual(paced.gear,solo.gear)
            XCTAssertEqual(paced.assisted,!mode.isTest)
            if mode.isTest { XCTAssertEqual(paced.distance,solo.distance) }
            else { XCTAssertGreaterThan(paced.distance,solo.distance) }
            paced.distance = 201
            paced.advance(seconds:3,sample:source,groupPace:26, draftReduction:0.22)
            XCTAssertEqual(paced.speed,paced.unassistedSpeed)
            XCTAssertLessThan(paced.speed,15)
            paced.distance = 500
            paced.advance(seconds:2,sample:SensorSample(watts:0,rpm:0),groupPace:25)
            XCTAssertEqual(paced.speed,paced.unassistedSpeed)
        }
    }

    func testWorldGhostAndStatsAreNotMixed() throws {
        var library = Library()
        // The two 10 km courses must keep independent best times and ghosts.
        for world in [RideWorld.azure, .dunes, .midnight, .polarStraight] {
            let speed = world == .polarStraight ? 8.0 : 10.0
            var ride = Ride(rider:library.rider,source:.bluetooth,mode:.free,world:world)
            ride.advance(seconds:5,sample:source)
            let points = (1...Int(world.length/speed)).map { i in
                RidePoint(second:i,watts:185,cadence:85,heart:nil,distance:Double(i)*speed,
                          speed:speed,grade:0,gear:12,erg:nil)
            }
            ride.distance = world.length
            var item = ride.summary
            item.analytics = RideAnalytics(points:points,world:world)
            XCTAssertEqual(item.analytics?.laps,1)
            library.appendRide(item,points:points)
        }
        let reloaded = try JSONDecoder().decode(Library.self,from:JSONEncoder().encode(library))
        XCTAssertEqual(reloaded.ghost?.time,800)
        XCTAssertEqual(reloaded.ghost(for:.dunes)?.time,400)
        XCTAssertEqual(reloaded.ghost(for:.midnight)?.time,1000)
        XCTAssertEqual(reloaded.ghost(for:.polarStraight)?.time,1250)
        XCTAssertNil(reloaded.ghost(for:.mesaSteps))
        XCTAssertNil(reloaded.ghost(for:.canyon))
        XCTAssertEqual(RiderStats(history:reloaded.history,riderID:reloaded.active,period:.all).totals.laps,4)
    }

    @MainActor
    func testNoAccountOrNetworkNeededAndProfileKeepsWorld() {
        let game = Game(previewOnly:true)
        game.chooseWorld(.ember)
        let first = game.library.rider
        XCTAssertEqual(first.preferredWorld,.ember)
        game.saveRider(Rider(name:"Second"))
        XCTAssertEqual(game.world,.azure)
        game.saveRider(first)
        game.start()
        XCTAssertEqual(game.ride.world,.ember)
        XCTAssertFalse(game.online.riding)
        XCTAssertNil(game.online.identity)
        game.chooseWorld(.dunes)
        XCTAssertEqual(game.world,.ember)
    }

    func testRemoteRidersWrapAndLimitMeshCount() {
        var pack = RiderPack()
        let riders = (0..<35).map { i in
            OnlineRider(id:String(i),name:"Test",distance:Double(i)*3,speed:5,watts:130,rpm:84,
                        bike:"brff",color:0x333333,green:i==0,demo:true)
        }
        let poses = pack.update(riders,distance:3999,world:.dunes,now:0)
        XCTAssertEqual(poses.first?.gap,1)
        XCTAssertEqual(poses.first?.color,RiderPack.jersey)
        XCTAssertEqual(poses.count,12)
        XCTAssertEqual(poses.first?.model,.brff)
        XCTAssertTrue(pack.update([],distance:0,world:.dunes,now:0.25).isEmpty)
    }
}
