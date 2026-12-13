#if DEBUG
import XCTest
import Darwin
@testable import OpenZwift

final class UltraRideTests: XCTestCase {
    #if OPENBALLERN_ULTRA
    func testUnrealReceivesTheRide() throws {
        guard let check = ProcessInfo.processInfo.environment["OPENBALLERN_ULTRA_CHECK"] else {
            throw XCTSkip("Run scripts/ultra.sh check to launch the editor.")
        }
        let process = try XCTUnwrap(ultraEditor())
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("ultra-\(UUID()).log")
        let capture = check == "capture"
        process.arguments?.append(contentsOf: ["-UltraSmoke", "-unattended", "-NoCrashDialog",
                                               "-nop4", "-corelimit=2", "-abslog=\(log.path)"])
        process.arguments?.append(contentsOf: capture ? ["-UltraCapture", "-RenderOffscreen"] : ["-nullrhi"])
        let channel = try UltraChannel()
        process.standardInput = channel.input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        var road = UltraRoad()
        var ride = Ride(rider: Rider(), source: .demo, mode: .free, world: .azure)
        ride.distance = 94
        ride.speed = 9
        ride.watts = 214
        ride.rpm = 87
        let packet = try XCTUnwrap(road.packet(ride, moving: true))
        let started = Date()
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        try channel.input.close()
        let deadline = ProcessInfo.processInfo.systemUptime + (capture ? 900 : 120)
        var ready = false
        while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
            channel.publish(packet)
            if channel.acknowledged() { ready = true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertTrue(ready || channel.acknowledged())
        guard !process.isRunning, process.terminationStatus == 0,
              let output = try? String(contentsOf: log),
              output.contains("OBU1 road ready: samples=129 distance=94.00 speed=9.00") else {
            return XCTFail("Unreal did not confirm the road. See \(log.path)")
        }
        let materials = try XCTUnwrap(output.components(separatedBy: "\n").first { $0.contains("OBU1 road materials") })
        print(materials)
        let project = try XCTUnwrap(process.arguments?.first)
        let root = URL(fileURLWithPath: project).deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: root.appendingPathComponent("Content/RoadKit/Tree.uasset").path) {
            XCTAssertTrue(materials.contains("Asphalt Grass"))
            XCTAssertFalse(materials.contains("rocks=0"))
            XCTAssertFalse(materials.contains("trees=0"))
        }
        if capture {
            let file = root.appendingPathComponent("Saved/UltraCheck.png")
            if output.components(separatedBy: "\n").contains(where: {
                $0.contains("/Game/RoadKit/") && ($0.contains("missing usage flag") || $0.contains("Failed to compile"))
            }) {
                return XCTFail("Unreal could not render the imported kit. See \(log.path)")
            }
            let modified = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            XCTAssertGreaterThan(try XCTUnwrap(modified), started)
            XCTAssertTrue(try Data(contentsOf: file).starts(with: [137, 80, 78, 71]))
        }
        try? FileManager.default.removeItem(at: log)
    }
    #endif

    private func fields(_ packet: Data) -> [Float] {
        XCTAssertEqual(packet.prefix(4), Data("OBU1".utf8))
        XCTAssertEqual(packet.count, 4 + (6 + 129 * 3) * 4)
        return stride(from: 4, to: packet.count, by: 4).map { offset in
            packet.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Float.self) }
        }
    }

    func testRoadMatchesTheRideAtLapAndBlockBoundaries() throws {
        var road = UltraRoad()
        for world in RideWorld.allCases {
            var ride = Ride(rider: Rider(), source: .demo, mode: .free, world: world)
            for d in [0.0, 30, 32, world.length, world.length + 2] {
                ride.distance = d
                ride.speed = 9
                let frame = fields(try XCTUnwrap(road.packet(ride, moving: true)))
                let p = world.sample(Float(d)).p
                let i = 6 + 3 * Int((Float(d) - frame[0]) / 2)
                XCTAssertEqual(Array(frame[i...i+2]), [-p.z, p.x, p.y])
                XCTAssertEqual(frame[1], Float(d))
                XCTAssertEqual(frame[2], 9)
                XCTAssertEqual(frame[3], Float(ride.grade))
                XCTAssertEqual(fields(try XCTUnwrap(road.packet(ride, moving: false)))[2], 0)
                XCTAssertEqual(ride.speed, 9)
            }
        }
    }

    func testGPXAndUnsupportedPositions() throws {
        var road = UltraRoad()
        let track = try RealTrack(name: "Private", coordinates: [
            GeoPoint(latitude: 53.55, longitude: 10, elevation: 3),
            GeoPoint(latitude: 53.552, longitude: 10.001, elevation: 10)
        ])
        var ride = Ride(rider: Rider(), source: .demo, mode: .free, world: .real(track))
        let frame = fields(try XCTUnwrap(road.packet(ride, moving: true)))
        XCTAssertEqual(frame[6 + 8 * 3 + 2], track.sample(0).p.y)
        ride.distance = .nan
        XCTAssertNil(road.packet(ride, moving: true))
        let roam = try RealTrack(roam: RoamStart(name: "Test", latitude: 0, longitude: 0, bearing: 0))
        XCTAssertNil(road.packet(Ride(rider: Rider(), source: .demo, mode: .free, world: .real(roam)), moving: true))
    }

    func testSlowRendererDropsFramesWithoutBlocking() throws {
        let channel = try UltraChannel()
        var road = UltraRoad()
        let packet = try XCTUnwrap(road.packet(Ride(rider: Rider(), source: .demo, mode: .free, world: .azure), moving: true))
        XCTAssertTrue(channel.publish(packet))
        var bytes = [UInt8](repeating: 0, count: 2048)
        let count = recv(channel.input.fileDescriptor, &bytes, bytes.count, MSG_DONTWAIT)
        XCTAssertEqual(count, packet.count)
        XCTAssertEqual(Data(bytes.prefix(max(0, count))), packet)
        XCTAssertTrue((0..<4096).contains { _ in !channel.publish(packet) })
        try channel.input.close()
        XCTAssertFalse(channel.publish(packet))
    }
}
#endif
