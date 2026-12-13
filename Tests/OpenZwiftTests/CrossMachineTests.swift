import XCTest
@testable import OpenZwift

final class CrossMachineTests: XCTestCase {
    /// Pair with scripts/room-probe.go on another machine. Only simulated
    /// guests are used, so this check cannot credit global player statistics.
    @MainActor
    func testRemoteGuestWhenRequested() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["OPENZWIFT_PEER_URL"], let room = env["OPENZWIFT_PEER_ROOM"] else { return }
        let client = Multiplayer()
        client.address = address
        client.room = room
        client.banded = true
        await client.join(.guest)
        defer { client.finish(); client.reset() }
        XCTAssertTrue(client.enabled, client.error ?? "Guest join failed")
        guard client.enabled else { return }
        var ride = Ride(rider:Rider(),source:.demo,mode:.free)
        ride.distance = 150
        ride.speed = 0
        ride.rpm = 90
        ride.watts = 222
        client.start(ride:ride)
        let clock = ProcessInfo.processInfo
        let deadline = clock.systemUptime + 36
        var paired: Double?
        var sent = false, received = false, band = false, leader = false
        var time = 0.0
        while clock.systemUptime < deadline {
            let t = clock.systemUptime
            if let other = client.riders.first(where: { $0.bike == "brff" }) {
                if paired == nil { paired = t }
                if !sent { client.cheer(other); sent = true }
                if other.green { leader = true }
            }
            if client.cheerMessage?.hasSuffix("cheered you!") == true { received = true }
            if let start = paired {
                if t-start > 22 { break }
                ride.speed = 15
                ride.distance = 150+(t-start)*ride.speed
            }
            if client.pace > 0 { band = true }
            if let sprint = client.state?.last, sprint > 0 { time = sprint }
            client.tick(ride:ride,paused:false)
            try await Task.sleep(nanoseconds:50_000_000)
        }
        print("Native peer check: present=\(paired != nil) sent=\(sent) received=\(received) paced=\(band) peerGreen=\(leader) time=\(time)")
        XCTAssertTrue(sent && received && band && leader)
        XCTAssertEqual(time, 200.0/15, accuracy: 0.6)
    }
}
