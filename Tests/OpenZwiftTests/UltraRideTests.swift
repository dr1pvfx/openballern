#if DEBUG
import XCTest
import Darwin
import simd
@testable import OpenZwift

final class UltraRideTests: XCTestCase {
    #if OPENBALLERN_ULTRA
    func testUnrealReceivesTheRide() async throws {
        guard let check = ProcessInfo.processInfo.environment["OPENBALLERN_ULTRA_CHECK"] else {
            throw XCTSkip("Run scripts/ultra.sh check to launch the editor.")
        }
        let process = try XCTUnwrap(ultraEditor())
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("ultra-\(UUID()).log")
        let hamburg = check == "hamburg"
        let capture = check == "capture" || hamburg
        let files = try UltraScenery()
        defer { withExtendedLifetime(files) {} }
        process.arguments?.append("-UltraData=" + files.directory.path)
        process.arguments?.append(contentsOf: ["-UltraSmoke", "-unattended", "-NoCrashDialog",
                                               "-nop4", "-corelimit=2", "-abslog=\(log.path)"])
        process.arguments?.append(contentsOf: capture ? ["-UltraCapture", "-RenderOffscreen"] : ["-nullrhi"])
        let channel = try UltraChannel()
        process.standardInput = channel.input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        var road = UltraRoad()
        var world = RideWorld.azure
        var page: UInt32 = 0
        var tileCount = 0
        var start = 94.0
        if hamburg {
            let track = try await RealResources.read(RealResources.url("Hamburg.gpx"), online: false)
            world = .real(track)
            let photos = RealScenerySource()
            let first = await PhotoMapLibrary.shared.firstDistance(on: track)
            start = try XCTUnwrap(first, "Import the Hamburg pack before this test") + 94
            let result = await photos.load(track: track, distance: start, revision: 1, online: false, look: .realistic)
            let scene = try XCTUnwrap(result)
            tileCount = scene.context.photogrammetry.count
            page = try await files.page(scene.context.photogrammetry, credits: scene.mapCredits)
            XCTAssertNotEqual(page, 0)
            print("Projected \(scene.context.photogrammetry.count) survey tiles")
        }
        var ride = Ride(rider: Rider(), source: .demo, mode: .free, world: world)
        let rig = try await files.rider(ride.rider.kit ?? .standard, body: ride.rider.body)
        ride.speed = 9
        ride.watts = 214
        ride.rpm = 87
        let started = Date()
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        try channel.input.close()
        let deadline = ProcessInfo.processInfo.systemUptime + (capture ? 900 : 120)
        var ready = false
        var step = 0
        while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
            ride.elapsed = Double(step)/30
            ride.distance = start + ride.elapsed * ride.speed
            let phase = ride.elapsed * 87 * .pi / 30
            let view = step < tileCount + 78 ? 4 : 0
            let packet = try XCTUnwrap(road.packet(ride, moving: true, phase: phase, camera: view, rig: rig, page: page))
            channel.publish(packet)
            if channel.acknowledged() {
                ready = true
                step += 1
            }
            try await Task.sleep(nanoseconds: 33_333_333)
        }
        XCTAssertTrue(ready || channel.acknowledged())
        guard !process.isRunning, process.terminationStatus == 0,
              let output = try? String(contentsOf: log),
              output.contains("OBU2 road ready: samples=129"), output.contains("ULTRA rig: bike=") else {
            return XCTFail("Unreal did not confirm the road. See \(log.path)")
        }
        let lines = output.components(separatedBy: "\n")
        let materials = try XCTUnwrap(lines.last { $0.contains("OBU2 road materials") })
        for line in lines where line.contains("ULTRA ") || line.contains("OBU2 ") { print(line) }
        let project = try XCTUnwrap(process.arguments?.first)
        let root = URL(fileURLWithPath: project).deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: root.appendingPathComponent("Content/Ride/Sprinter.uasset").path) {
            XCTAssertTrue(output.contains("ULTRA MetaHuman: fitted head on joint 11"))
        }
        if hamburg {
            XCTAssertTrue(output.contains("ULTRA survey: tiles=\(tileCount) "))
            XCTAssertTrue(materials.contains("rocks=0"))
        } else if FileManager.default.fileExists(atPath: root.appendingPathComponent("Content/RoadKit/Tree.uasset").path) {
            XCTAssertTrue(materials.contains("Asphalt Grass"))
            XCTAssertFalse(materials.contains("rocks=0"))
            XCTAssertFalse(materials.contains("trees=0"))
        }
        if capture {
            let file = root.appendingPathComponent("Saved/UltraCheck.png")
            if output.components(separatedBy: "\n").contains(where: {
                $0.contains("/Game/") && ($0.contains("missing usage flag") || $0.contains("Failed to compile"))
            }) {
                return XCTFail("Unreal could not render the imported kit. See \(log.path)")
            }
            let modified = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            XCTAssertGreaterThan(try XCTUnwrap(modified), started)
            XCTAssertTrue(try Data(contentsOf: file).starts(with: [137, 80, 78, 71]))
            let earlier = root.appendingPathComponent("Saved/UltraMotion.png")
            let firstDate = try earlier.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            XCTAssertGreaterThan(try XCTUnwrap(firstDate), started)
            let portrait = root.appendingPathComponent("Saved/UltraPortrait.png")
            let portraitDate = try portrait.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            XCTAssertGreaterThan(try XCTUnwrap(portraitDate), started)
            XCTAssertNotEqual(try Data(contentsOf: earlier), try Data(contentsOf: file))
            XCTAssertGreaterThan(step, 60)
        }
        try? FileManager.default.removeItem(at: log)
    }
    #endif

    private func fields(_ packet: Data) -> [Float] {
        XCTAssertEqual(packet.prefix(4), Data("OBU2".utf8))
        XCTAssertEqual(packet.count, 2036)
        return stride(from: 4, to: 1576, by: 4).map { offset in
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

    func testCadenceAndWheelMotionAreIndependent() throws {
        var road = UltraRoad()
        var ride = Ride(rider: Rider(), source: .demo, mode: .free)
        func pose(_ phase: Double, _ joint: Int) throws -> Data {
            let frame = try XCTUnwrap(road.packet(ride, moving: true, phase: phase))
            let start = 1588 + joint * 14
            return frame.subdata(in: start..<start+14)
        }
        let rear = try pose(0, 2), crank = try pose(0, 4)
        XCTAssertNotEqual(try pose(.pi, 4), crank)
        XCTAssertNotEqual(try pose(0, 5), try pose(.pi, 5))
        ride.distance = 1
        XCTAssertNotEqual(try pose(0, 2), rear)
        XCTAssertEqual(try pose(0, 4), crank)
        XCTAssertNil(road.packet(ride, moving: true, phase: .nan))
    }

    func testEncodedCleatsMeetTheMovingPedalsAcrossGarageFits() throws {
        var road = UltraRoad()
        for model in ClubBike.allCases {
            var rider = Rider()
            rider.kit = RiderKit(clubBike: model)
            var ride = Ride(rider: rider, source: .demo, mode: .free)
            ride.speed = 8
            for phase in [0.37, 2.44, 4.85] {
                let packet = try XCTUnwrap(road.packet(ride, moving: true, phase: phase, rpm: 83), model.rawValue)
                func word(_ joint: Int, _ i: Int) -> Float {
                    packet.withUnsafeBytes {
                        Float($0.loadUnaligned(fromByteOffset: 1588 + joint*14 + i*2, as: Int16.self))
                    }
                }
                func position(_ joint: Int) -> V3 {
                    V3(word(joint,0), word(joint,1), word(joint,2)) / 10_000
                }
                let crank = simd_normalize(simd_quatf(ix: word(4,3), iy: word(4,4),
                                                       iz: word(4,5), r: word(4,6)))
                let offset = V3(0, model.fit.pedalOffset, model.fit.crankLength)
                XCTAssertLessThan(distance(position(4) + crank.act(offset), position(7)), 0.00025)
                XCTAssertLessThan(distance(position(4) - crank.act(offset), position(10)), 0.00025)
            }
        }
    }

    func testSurveyPageReusesTilesAndReleasesStaleOnes() async throws {
        let store = try UltraScenery()
        let vertices = [PhotogrammetryVertex(.zero, .zero), PhotogrammetryVertex(up, .zero),
                        PhotogrammetryVertex(east, .zero)]
        func tile() throws -> PhotogrammetrySurface {
            try XCTUnwrap(PhotogrammetrySurface(vertices: vertices, indices: [0,1,2], width: 1,
                                                height: 1, rgba: Data([1,2,3,255])))
        }
        let a = try tile(), b = try tile()
        func read(_ id: UInt32) throws -> Data {
            try Data(contentsOf: store.directory.appendingPathComponent(String(id)))
        }
        let first = try await store.page([a,b], credits: ["Hamburg"])
        let manifest = try read(first)
        XCTAssertEqual(manifest.prefix(4), Data("MAP1".utf8))
        XCTAssertEqual(manifest.suffix(7), Data("Hamburg".utf8))
        let reused = manifest.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 16, as: UInt32.self) }
        let next = try await store.page([b], credits: [])
        XCTAssertEqual(try read(next).suffix(4), manifest.subdata(in: 16..<20))
        XCTAssertEqual(try read(reused).suffix(4), Data([1,2,3,255]))
        XCTAssertThrowsError(try read(first))
        let empty = try await store.page([], credits: [])
        XCTAssertEqual(empty, 0)
        XCTAssertThrowsError(try read(reused))
    }

    func testCloseUpMeshIsDenserAndKeepsTheGarageFit() async throws {
        let store = try UltraScenery()
        let id = try await store.rider(.starter, body: .standard)
        let data = try Data(contentsOf: store.directory.appendingPathComponent(String(id)))
        var normal = WorldMesh()
        BikeMesh.append(to: &normal, kit: .starter)
        let bike = data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 8, as: UInt32.self)) }
        XCTAssertGreaterThan(bike, normal.vertices.count)
        XCTAssertGreaterThan(data.count, 12 + bike * 20)
    }
}
#endif
