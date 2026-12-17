import Foundation
import XCTest
@testable import OpenZwift

private final class SocialFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let json: String
        var status = 200
        switch request.url?.path {
        case "/v1/login":
            json = #"{"token":"test","name":"Fixture","id":"me","guest":false}"#
        case "/v1/guest":
            json = #"{"token":"temp","name":"Guest","id":"anon","guest":true}"#
        case "/v1/social":
            json = """
            {"username":"fixture",
             "friends":[{"username":"pal","name":"Friend","status":"friend","live":true,"liveDemo":true,"liveWorld":"azure"}],
             "rides":[{"id":"test","title":"Test","host":"pal","world":"azure","routeName":"","band":false,"startsAt":1800000000,
                       "rsvp":"pending","guests":[{"username":"fixture","name":"Fixture","rsvp":"pending"}],"live":false}]}
            """
        case "/v1/join":
            switch request.url?.host {
            case "roam.invalid", "incomplete.invalid", "public.invalid", "range.invalid":
                let room = request.url?.host == "public.invalid" ? "" : "GROUP"
                let heading = request.url?.host == "incomplete.invalid" ? "null" : "92"
                let latitude = request.url?.host == "range.invalid" ? 91 : 52
                json = """
                {"world":"gpx-0123456789abcdef0123456789abcdef","room":"\(room)","band":false,"distance":0,"demo":true,
                 "roamLatitude":\(latitude),"roamLongitude":13,"roamBearing":\(heading)}
                """
            case "expired.invalid": status = 401; json = #"{"error":"Expired"}"#
            case "bad.invalid": json = #"{"world":"azure","room":"bad/path","band":true,"distance":1,"demo":true}"#
            default: json = #"{"world":"azure","room":"GROUP","band":true,"distance":16123.5,"demo":true}"#
            }
        case "/v1/friends":
            status = 409
            json = #"{"error":"Friendship already changed. Refresh your list."}"#
        default: json = #"{"ok":true}"#
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class SocialTests: XCTestCase {
    @MainActor
    private func fixture(_ host: String = "fixture.invalid", guest: Bool = false) async -> Multiplayer {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SocialFixture.self]
        let client = Multiplayer(session: URLSession(configuration: config))
        client.address = "https://" + host
        await client.join(guest ? .guest : .login, email: "fixture@example.com", password: "pass-for-test")
        return client
    }

    @MainActor
    func testRoamingJoinRequiresMapAndCanBeAbandonedBeforeStart() async throws {
        let client = await fixture("roam.invalid")
        defer { client.reset() }
        client.room = "LOBBY"
        client.banded = true
        let game = Game(previewOnly: true, previewOnline: client)
        game.source = .demo
        let reply = await client.joinFriend("pal", tracks: [])
        let destination = try XCTUnwrap(reply)
        game.panel = .setup
        game.start(join: destination)
        XCTAssertEqual(client.room, "LOBBY", "A reply after leaving Friends must be ignored")
        game.panel = .friends
        game.start(join: destination)
        XCTAssertEqual(game.panel, .setup)
        XCTAssertTrue(game.liveEarth)
        XCTAssertTrue(game.preview)
        XCTAssertNotNil(game.ride.roam)
        XCTAssertFalse(game.canStart)
        XCTAssertFalse(client.riding)
        XCTAssertFalse(client.shareLocation, "Loading a map must not publish the starting point")
        XCTAssertEqual(client.room, "GROUP")
        game.start()
        XCTAssertTrue(game.preview)
        game.chooseWorld(.azure)
        XCTAssertFalse(game.liveEarth)
        XCTAssertEqual(client.room, "LOBBY")
        XCTAssertTrue(client.banded)
        XCTAssertFalse(client.shareLocation)
    }

    @MainActor
    func testAcceptsPublicRoamAndRejectsIncompleteOrInvalidJoins() async throws {
        let member = await fixture("public.invalid")
        defer { member.reset() }
        let publicJoin = await member.joinFriend("pal", tracks: [])
        let target = try XCTUnwrap(publicJoin)
        XCTAssertTrue(target.world.track?.isRoaming == true)
        XCTAssertTrue(target.room.isEmpty)
        XCTAssertTrue(member.apply(target))
        XCTAssertTrue(member.enabled)
        XCTAssertFalse(member.riding)
        for host in ["incomplete.invalid", "range.invalid"] {
            let client = await fixture(host)
            defer { client.reset() }
            let reply = await client.joinFriend("pal", tracks: [])
            XCTAssertNil(reply)
            XCTAssertNotNil(client.socialError)
            XCTAssertFalse(client.shareLocation)
        }
    }

    func testFreeRoamJoinsPreserveTheKindOfPosition() throws {
        var friend = OnlineFriend(username: "pal", name: "Pal", status: "friend", live: true,
                                  liveWorld: "gpx-01a71a50000000000000000000000002",
                                  liveDemo: false, liveBand: true, liveRoam: true)
        XCTAssertTrue(SocialTarget.friend(friend).onPortableGrid)
        XCTAssertTrue(friend.courseName(tracks: []).contains("Web grid"))
        friend.liveWorld = "gpx-01a71a50000000000000000000000001"
        let target = SocialTarget.friend(friend)
        XCTAssertFalse(target.onPortableGrid)
        let anchor = try RealTrack(roam: RoamDraft.presets[0])
        let join = RideJoin(world: .real(anchor), room: "", band: false, distance: 0, demo: false,
                            hostWorldID: friend.liveWorld)
        XCTAssertTrue(target.matches(join), "An Atlas host may use banding while native steering remains independent")
        friend.liveRoutePosition = true
        XCTAssertFalse(friend.valid, "A session cannot be both a fixed route and a free roam fix")
    }

    @MainActor
    func testQuickDemoRequiresUnchangedSelectionAndNoERG() async throws {
        let client = await fixture()
        defer { client.reset() }
        await client.refreshSocial()
        let friend = try XCTUnwrap(client.social?.friends.first)
        let game = Game(previewOnly: true, previewOnline: client)
        game.panel = .friends
        game.source = .demo
        let helper = FriendJoin()
        game.startFreeERG = true
        helper.start(.friend(friend), game: game, tracks: [], quick: true)
        XCTAssertNil(helper.waiting)
        game.startFreeERG = false
        helper.start(.friend(friend), game: game, tracks: [], quick: true)
        XCTAssertEqual(helper.waiting, .friend(friend.username))
        game.panel = .setup
        for _ in 0..<100 where helper.waiting != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(helper.waiting)
        XCTAssertTrue(game.preview)
        XCTAssertTrue(client.room.isEmpty)
        game.panel = .friends
        helper.start(.friend(friend), game: game, tracks: [], quick: true)
        for _ in 0..<100 where helper.waiting != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(helper.waiting)
        XCTAssertNil(helper.message)
        XCTAssertFalse(game.preview)
        XCTAssertEqual(game.ride.routeDistance, 123.5, accuracy: 0.01)
        XCTAssertEqual(game.ride.distance, 0)
        XCTAssertEqual(client.room, "GROUP")
    }

    @MainActor
    func testCalendarJoinOffsetAndProfileIsolation() async throws {
        let client = await fixture()
        defer { client.reset() }
        await client.refreshSocial()
        let friend = try XCTUnwrap(client.social?.friends.first)
        XCTAssertEqual(friend.liveWorld, "azure")
        XCTAssertTrue(friend.liveDemo)
        let event = try XCTUnwrap(client.social?.rides.first)
        XCTAssertEqual(event.startsAt.timeIntervalSince1970, 1_800_000_000)
        XCTAssertFalse(event.canJoin(at: event.startsAt.addingTimeInterval(-901)))
        XCTAssertTrue(event.canJoin(at: event.startsAt.addingTimeInterval(-900)))
        XCTAssertTrue(event.canJoin(at: event.startsAt.addingTimeInterval(3600)))
        XCTAssertFalse(event.canJoin(at: event.startsAt.addingTimeInterval(43_200)))
        let response = await client.joinFriend(friend.username, tracks: [])
        let target = try XCTUnwrap(response)
        XCTAssertEqual(target.distance, 123.5)
        XCTAssertTrue(client.room.isEmpty)
        XCTAssertTrue(client.apply(target))
        XCTAssertEqual(client.room, "GROUP")
        XCTAssertTrue(client.banded)
        var ride = Ride(rider: Rider(), source: .demo, mode: .free, world: target.world, routeOffset: target.distance)
        ride.distance = 6.5
        XCTAssertEqual(OnlineTick(ride: ride, paused: false).distance, 130)
        XCTAssertEqual(ride.summary.distance, 6.5)
        client.finish()
        XCTAssertTrue(client.room.isEmpty)
        XCTAssertFalse(client.banded)
        client.reset()
        XCTAssertNil(client.social)
        XCTAssertNil(client.socialError)
        client.address = "https://fixture.invalid"
        await client.join(.login, email: "fixture@example.com", password: "pass-for-test")
        XCTAssertFalse(client.apply(target))
    }

    @MainActor
    func testGuestInvalidResponseAndExpiry() async throws {
        let guest = await fixture(guest: true)
        let bad = await fixture("bad.invalid")
        let expired = await fixture("expired.invalid")
        defer { guest.reset(); bad.reset(); expired.reset() }
        await guest.refreshSocial()
        XCTAssertNil(guest.social)
        XCTAssertNotNil(guest.socialError)
        let invalid = await bad.joinFriend("pal", tracks: [])
        XCTAssertNil(invalid)
        XCTAssertTrue(bad.room.isEmpty)
        XCTAssertNotNil(bad.socialError)
        let accepted = await bad.requestFriend("pal")
        XCTAssertFalse(accepted)
        XCTAssertTrue(bad.socialError?.contains("Friendship") == true)
        await expired.refreshSocial()
        XCTAssertNotNil(expired.social)
        let denied = await expired.joinFriend("pal")
        XCTAssertNil(denied)
        XCTAssertNil(expired.identity)
        XCTAssertNil(expired.social)
        XCTAssertFalse(expired.socialBusy)
    }

    private func track() throws -> RealTrack {
        try RealTrack(name: "Never send this filename", coordinates: [
            .init(latitude: 50, longitude: 10, elevation: 25),
            .init(latitude: 50.003, longitude: 10, elevation: 28)
        ])
    }

    @MainActor
    func testJoiningRestoresOnlineLobbyAndCode() async throws {
        let client = await fixture()
        defer { client.reset() }
        client.room = "PRIOR"
        let resolved = await client.joinFriend("pal", tracks: [])
        let target = try XCTUnwrap(resolved)
        XCTAssertTrue(client.apply(target))
        XCTAssertTrue(client.enabled)
        XCTAssertEqual(client.room, target.room)
        client.finish()
        XCTAssertEqual(client.room, "PRIOR")
        XCTAssertTrue(client.enabled)
    }

    func testRouteMatchingUsesTheInvitedDirectionOnly() throws {
        let original = try track()
        let reverse = try original.reversed()
        let id = RideWorld.real(reverse).id
        let other = "gpx-" + String(repeating: "1", count: 32)
        XCTAssertEqual(try SocialRoute.matching(original, id: id), reverse)
        XCTAssertEqual(try SocialRoute.matching(original, id: nil), original)
        XCTAssertThrowsError(try SocialRoute.matching(original, id: other))
        XCTAssertEqual(SocialRoute.find(id, tracks: [reverse]), .real(reverse))
        XCTAssertNil(SocialRoute.find(id, tracks: [original]))
        for world in RideWorld.allCases {
            XCTAssertEqual(SocialRoute.find(world.id, tracks: []), world)
        }
    }

    func testPrivateRouteLookupAndInvitationFields() throws {
        let route = try track()
        let world = RideWorld.real(route)
        XCTAssertThrowsError(try RideJoin.resolve(world.rawValue, tracks: []))
        XCTAssertThrowsError(try RideJoin.resolve(world.rawValue, tracks: [route.reversed()]))
        XCTAssertEqual(try RideJoin.resolve(world.rawValue, tracks: [route]), world)
        XCTAssertThrowsError(try RideJoin.resolve("gpx-../path", tracks: []))
        let invitation = SocialClient.Invitation(title: "Morning", world: world.rawValue, routeName: nil,
                                                 startsAt: 1_800_000_000, band: true, invitees: ["pal"])
        let data = try JSONEncoder().encode(invitation)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(fields.keys), ["action", "title", "world", "startsAt", "band", "invitees"])
        XCTAssertEqual(fields["world"] as? String, world.rawValue)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(route.name))
        let server = try XCTUnwrap(OnlineServer("https://fixture.invalid"))
        let ride = Ride(rider: Rider(), source: .demo, mode: .free, world: world)
        for enabled in [false, true] {
            let req = server.rideRequest(ride, token: "test", room: "CODE", banded: false).allowingFriendJoin(enabled)
            let url = try XCTUnwrap(req.url)
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(items?.first(where: { $0.name == "friends" })?.value, enabled ? "1" : nil)
            XCTAssertFalse(url.absoluteString.contains("latitude"))
            XCTAssertFalse(url.absoluteString.contains("longitude"))
        }
    }

    /// This test creates temporary accounts. Opt in only with a disposable
    /// loopback service, as for the other multiplayer integration tests.
    @MainActor
    func testLoopbackFriendsPrivateRideAndLateJoin() async throws {
        guard let address = ProcessInfo.processInfo.environment["OPENZWIFT_TEST_SERVER"],
              OnlineServer(address)?.url.host == "127.0.0.1" else {
            throw XCTSkip("Set OPENZWIFT_TEST_SERVER to an isolated loopback URL.")
        }
        let a = Multiplayer(), b = Multiplayer()
        defer { a.reset(); b.reset() }
        let host = "host_" + UUID().uuidString.prefix(8).lowercased()
        let guest = "pal_" + UUID().uuidString.prefix(8).lowercased()
        for (person, username) in [(a, host), (b, guest)] {
            person.address = address
            await person.join(.register, email: username + "@example.com", username: username, password: UUID().uuidString)
            XCTAssertTrue(person.enabled, person.error ?? "Missing synthetic account")
        }
        await a.requestFriend(guest)
        XCTAssertEqual(a.social?.friends.first?.status, "outgoing")
        await a.removeFriend(guest)
        XCTAssertTrue(a.social?.friends.isEmpty == true)
        await a.requestFriend(guest)
        await b.refreshSocial()
        XCTAssertEqual(b.social?.friends.first?.status, "incoming")
        await b.declineFriend(host)
        XCTAssertTrue(b.social?.friends.isEmpty == true)
        await a.requestFriend(guest.uppercased())
        await b.acceptFriend(host)
        XCTAssertEqual(b.social?.friends.first?.status, "friend")
        let notLive = await b.joinFriend(host)
        XCTAssertNil(notLive)
        XCTAssertNotNil(b.socialError)

        func wait(_ clients: [(Multiplayer, Ride)], until ready: () -> Bool) async throws {
            for _ in 0..<50 {
                for (person, ride) in clients { person.tick(ride: ride, paused: false) }
                if ready() { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTFail("Timed out waiting for ride state")
        }
        let ordinaryRoom = String(UUID().uuidString.prefix(8))
        a.room = ordinaryRoom
        a.banded = true
        var leader = Ride(rider: Rider(), source: .demo, mode: .free)
        leader.distance = 8_080
        leader.watts = 160
        a.start(ride: leader)
        try await wait([(a, leader)]) { a.state != nil }
        await b.refreshSocial()
        XCTAssertTrue(b.social?.friends.first?.live == true)
        XCTAssertTrue(b.social?.friends.first?.liveDemo == true)
        XCTAssertEqual(b.social?.friends.first?.liveWorld, "azure")
        try await wait([(a, leader)]) { a.state?.publicRide == true }
        for _ in 0..<4 {
            try await Task.sleep(for: .milliseconds(130))
            a.tick(ride: leader, paused: true)
        }
        await b.refreshSocial()
        XCTAssertTrue(b.social?.friends.first?.live == true)
        let resolved = await b.joinFriend(host, tracks: [])
        let target = try XCTUnwrap(resolved, b.socialError ?? "No live destination")
        XCTAssertEqual(target.distance, 80)
        XCTAssertTrue(target.demo)
        XCTAssertTrue(b.apply(target))
        XCTAssertEqual(b.room, a.room)
        XCTAssertTrue(b.banded)
        // The input flag selects ranked accounting. This is purely synthetic
        // motion with no sensor, trainer, Bluetooth or game controller.
        var following = Ride(rider: Rider(), source: .bluetooth, mode: .free, routeOffset: target.distance)
        following.speed = 8
        following.watts = 150
        following.rpm = 85
        b.start(ride: following)
        try await wait([(a, leader), (b, following)]) { a.riders.count == 1 && b.riders.count == 1 }
        XCTAssertEqual(a.riders.first?.distance, 80)
        for i in 1...4 {
            try await Task.sleep(for: .milliseconds(265))
            following.distance = Double(i) * 2
            a.tick(ride: leader, paused: false)
            b.tick(ride: following, paused: false)
        }
        a.finish()
        b.finish()
        XCTAssertFalse(a.riding)
        XCTAssertTrue(b.room.isEmpty)
        try await Task.sleep(for: .milliseconds(300))
        await b.refresh(world: .azure)
        let credited = try XCTUnwrap(b.stats?.meters)
        XCTAssertGreaterThan(credited, 0)
        XCTAssertLessThanOrEqual(credited, 8)

        let later = Date().addingTimeInterval(3600)
        await a.scheduleRide(title: "Future", world: .azure, startsAt: later, band: false, invitees: [guest])
        let event = try XCTUnwrap(a.social?.rides.first, a.socialError ?? "No invitation")
        XCTAssertFalse(event.canJoin)
        XCTAssertEqual(event.startsAt.timeIntervalSince1970, later.timeIntervalSince1970, accuracy: 1)
        await b.refreshSocial()
        let invite = try XCTUnwrap(b.social?.rides.first)
        XCTAssertEqual(invite.rsvp, "pending")
        await b.rsvp(invite, going: false)
        XCTAssertEqual(b.social?.rides.first?.rsvp, "declined")
        await b.rsvp(invite, going: true)
        await a.refreshSocial()
        XCTAssertEqual(a.social?.rides.first?.guests.first?.rsvp, "going")
        let early = await b.joinScheduled(invite)
        XCTAssertNil(early)
        await a.cancelRide(event)
        XCTAssertTrue(a.social?.rides.isEmpty == true)

        let route = try track()
        await a.scheduleRide(title: "Late start", world: .real(route), routeName: "Training loop",
                             startsAt: Date().addingTimeInterval(-15), band: true, invitees: [guest])
        let live = try XCTUnwrap(a.social?.rides.first, a.socialError ?? "No live ride")
        XCTAssertEqual(live.routeName, "Training loop")
        let hostJoin = await a.joinScheduled(live, tracks: [route])
        let entry = try XCTUnwrap(hostJoin, a.socialError ?? "No scheduled destination")
        XCTAssertFalse(entry.room.isEmpty)
        XCTAssertTrue(a.apply(entry))
        XCTAssertTrue(a.inScheduledRide)
        var first = Ride(rider: Rider(), source: .demo, mode: .free, world: entry.world)
        first.distance = 82
        first.watts = 160
        a.start(ride: first)
        try await wait([(a, first)]) { a.state != nil }
        await b.refreshSocial()
        let pending = try XCTUnwrap(b.social?.rides.first)
        XCTAssertTrue(pending.live)
        XCTAssertEqual(b.social?.friends.first?.liveEvent, pending.id)
        let missing = await b.joinScheduled(pending, tracks: [])
        XCTAssertNil(missing)
        XCTAssertTrue(b.socialError?.contains("GPX") == true)
        await b.refreshSocial()
        XCTAssertEqual(b.social?.rides.first?.rsvp, "pending")
        let accepted = await b.joinScheduled(pending, tracks: [route])
        let late = try XCTUnwrap(accepted, b.socialError ?? "Could not join in progress")
        XCTAssertEqual(late.world, entry.world)
        XCTAssertEqual(late.distance, 82)
        XCTAssertEqual(late.room, entry.room)
        XCTAssertTrue(b.apply(late))
        var second = Ride(rider: Rider(), source: .demo, mode: .free, world: late.world, routeOffset: late.distance)
        second.distance = 3
        second.watts = 150
        b.start(ride: second)
        try await wait([(a, first), (b, second)]) { !a.locations.isEmpty && !b.locations.isEmpty }
        let marker = try XCTUnwrap(a.locations.first)
        XCTAssertEqual(marker.latitude, route.coordinate(at: 85).latitude, accuracy: 1e-8)
        XCTAssertEqual(a.riders.first?.distance, 85)
        await a.refreshSocial()
        XCTAssertEqual(a.social?.rides.first?.guests.first?.rsvp, "going")
        await a.cancelRide(live)
        try await wait([(a, first), (b, second)]) { !a.riding && !b.riding }
        XCTAssertEqual(a.room, ordinaryRoom)
        XCTAssertTrue(b.room.isEmpty)
        XCTAssertFalse(a.inScheduledRide)
        XCTAssertFalse(b.inScheduledRide)
        XCTAssertTrue(a.enabled)
        XCTAssertTrue(b.enabled)
        await b.refreshSocial()
        XCTAssertTrue(b.social?.rides.isEmpty == true)
        await b.removeFriend(host)
        XCTAssertTrue(b.social?.friends.isEmpty == true)
    }
}
