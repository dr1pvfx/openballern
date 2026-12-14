import XCTest
@testable import OpenZwift

final class FriendInterfaceTests: XCTestCase {
    private let route = RideWorld.azure.rawValue
    private var friend: OnlineFriend {
        OnlineFriend(username: "lou", name: "Lou", status: "friend", live: true,
                     liveWorld: route, liveDemo: true, liveDistance: 1_230, liveBand: true)
    }

    private func social(_ friend: OnlineFriend, _ rides: [ScheduledRide] = []) -> OnlineSocial {
        OnlineSocial(username: "ari", friends: [friend], rides: rides)
    }

    func testLiveRosterOrder() {
        let request = OnlineFriend(username: "amy", name: "Amy", status: "incoming", live: false, liveDemo: false)
        let offline = OnlineFriend(username: "ash", name: "Ash", status: "friend", live: false, liveDemo: false)
        let live = OnlineFriend(username: "bob", name: "Bob", status: "friend", live: true, liveWorld: route, liveDemo: false)
        let rows = [offline, friend, request, live].sorted(by: OnlineFriend.rosterOrder)
        XCTAssertEqual(rows.map(\.username), ["bob", "lou", "amy", "ash"])
        XCTAssertEqual(rows.filter(\.ridingNow).count, 2)
        XCTAssertNil(offline.progressText)
        var f = friend
        XCTAssertEqual(f.progressText, "1.2 km")
        f.liveDistance = 250
        XCTAssertEqual(f.progressText, "250 m")
        f.liveDistance = .infinity
        XCTAssertNil(f.progressText)
    }

    func testJoinRejectsChangedSourceOrRoute() {
        let target = SocialTarget.friend(friend)
        XCTAssertEqual(target.page, .friend(friend.username))
        XCTAssertTrue(friend.offersQuickDemo)
        var latest = friend
        latest.liveDistance = 1_300
        XCTAssertTrue(target.current(in: social(latest)))
        latest.liveDemo = false
        XCTAssertFalse(latest.offersQuickDemo)
        XCTAssertFalse(target.current(in: social(latest)))
        latest = friend
        latest.liveWorld = "gpx-abcdef"
        XCTAssertFalse(latest.offersQuickDemo)
        XCTAssertFalse(target.current(in: social(latest)))
        XCTAssertFalse(target.current(in: nil))
        XCTAssertTrue(target.matches(RideJoin(world: .azure, room: "", band: true, distance: 1_400, demo: true)))
        XCTAssertFalse(target.matches(RideJoin(world: .azure, room: "", band: true, distance: 1_400, demo: false)))
        XCTAssertFalse(target.matches(RideJoin(world: .azure, room: "", band: false, distance: 1_400, demo: true)))
    }

    func testEventRequiresInvitationForSameCourse() {
        let event = ScheduledRide(id: "club", title: "Coffee", host: friend.username, world: route,
                                  routeName: "", startsAt: Date(), band: true, rsvp: "pending", guests: [], live: true)
        var f = friend
        f.liveEvent = event.id
        let target = SocialTarget.friend(f)
        XCTAssertFalse(f.offersQuickDemo)
        XCTAssertEqual(target.invitationID, event.id)
        XCTAssertEqual(SocialTarget.event(event).invitationID, event.id)
        XCTAssertFalse(target.current(in: social(f)))
        XCTAssertTrue(target.current(in: social(f, [event])))
        XCTAssertEqual(target.invitation(in: social(f, [event])), event)
        // The group can contain several input types, unlike a direct friend join.
        XCTAssertTrue(target.matches(RideJoin(world: .azure, room: "GROUP", band: true, distance: 400, demo: false)))
        f.liveWorld = "gpx-abcdef"
        XCTAssertFalse(SocialTarget.friend(f).current(in: social(f, [event])))
        XCTAssertFalse(SocialTarget.event(event).current(in: social(f)))
    }

    func testFreeRoamAcceptedOnlyWithConfirmedHostOrigin() throws {
        var f = friend
        f.liveWorld = "gpx-abcdef"
        f.liveRoam = true
        f.liveBand = false
        let target = SocialTarget.friend(f)
        XCTAssertTrue(target.roaming)
        XCTAssertEqual(f.courseName(tracks: []), "Free roam")
        let anchor = try RealTrack(roam: RoamStart(name: "Test", latitude: 51, longitude: 1, bearing: 0))
        var join = RideJoin(world: .real(anchor), room: "TEAM", band: false, distance: 0, demo: true)
        XCTAssertFalse(target.matches(join))
        join.hostWorldID = f.liveWorld
        XCTAssertTrue(target.matches(join))
        f.liveRoam = false
        XCTAssertFalse(SocialTarget.friend(f).matches(join))
        XCTAssertFalse(target.current(in: social(f)))
    }
}
