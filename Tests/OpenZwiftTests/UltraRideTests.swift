#if DEBUG
import XCTest
import Darwin
import simd
@testable import OpenZwift

final class UltraRideTests: XCTestCase {
    #if OPENBALLERN_ULTRA
    // Export fixed-time frames from a real offline ride. Wait for the PNG
    // before advancing the simulation, independent of GPU or disk speed.
    func testRideSequence() async throws {
        guard ultraSetting("CHECK") == "sequence" else { throw XCTSkip("Opt-in editor recording") }
        let output = URL(fileURLWithPath: try XCTUnwrap(ultraSetting("OUTPUT")), isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        let process = try XCTUnwrap(ultraEditor())
        let files = try UltraScenery()
        defer { withExtendedLifetime(files) {} }
        let width = ultraSetting("PREVIEW") == "1" ? 1280 : 3840
        process.arguments?.removeAll { $0.hasPrefix("-Res") }
        process.arguments?.append(contentsOf: ["-UltraSmoke", "-UltraSequence=" + output.path,
            "-UltraData=" + files.directory.path, "-RenderOffscreen", "-ForceRes",
            "-ResX=\(width)", "-ResY=\(width * 9 / 16)", "-corelimit=2", "-NoCrashDialog",
            "-unattended", "-nop4", "-abslog=" + output.appendingPathComponent("editor.log").path,
            "-ExecCmds=r.ScreenPercentage 100"])
        let channel = try UltraChannel()
        process.standardInput = channel.input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let track = try await RealResources.read(RealResources.url("Hamburg.gpx"), online: false)
        // A release capture can isolate a single public pack even if the
        // operator also has private or overlapping surveys installed.
        let photos: RealScenerySource
        var sourceCredit: String?
        if let source = ProcessInfo.processInfo.environment["OPENBALLERN_PHOTO_PACK"] {
            let library = PhotoMapLibrary(directory: files.directory.appendingPathComponent("survey"))
            let pack = try await library.install(URL(fileURLWithPath: source, isDirectory: true), for: track)
            sourceCredit = pack.credit
            photos = RealScenerySource(library: MapLibrary(directory: files.directory), photoMaps: library)
        } else {
            photos = RealScenerySource()
        }
        let rider = Rider()
        var road = UltraRoad()
        let rig = try await files.rider(rider.kit ?? .standard, body: rider.body)
        var shot = 0
        defer { if process.isRunning { process.terminate() } }
        for take in try XCTUnwrap(ultraSetting("TAKES")).split(separator: ",") {
            var parts = take.split(separator: "/")
            let name = parts.count == 4 ? String(parts.removeFirst()) : "survey"
            let values = parts.compactMap { Int($0) }
            guard values.count == 3, values[0] >= 0, (1...600).contains(values[2]), [0,1,2,4,5].contains(values[1]) else {
                return XCTFail("Expected [world/]metres/view/frames")
            }
            let start = Double(values[0])
            let world: RideWorld
            let starts = RoamDraft.presets + [
                RoamStart(name: "Tokyo", latitude: 35.6813, longitude: 139.7652, bearing: 180),
                RoamStart(name: "Manhattan", latitude: 40.7581, longitude: -73.9855, bearing: 29)
            ]
            if let stock = RideWorld.allCases.first(where: { $0.id == name }) { world = stock }
            else if name == "survey" || name == "gpx" { world = .real(track) }
            else if let spot = starts.first(where: { $0.name.lowercased() == name }) {
                world = .real(try RealTrack(roam: spot))
            } else { return XCTFail("Unknown world \(name)") }
            var ride = Ride(rider: rider, source: .demo, mode: .free, world: world)
            var scene: RealScenerySnapshot?
            if let route = world.track {
                let result = await photos.load(track: route, distance: start, revision: shot+1,
                    roam: ride.roam?.pose, online: route.isRoaming, look: name == "survey" ? .realistic : .game(.high))
                scene = try XCTUnwrap(result, "Missing coverage for \(name)")
                if route.isRoaming {
                    ride.installScenery(scene)
                    guard ride.roam?.ready == true else { return XCTFail("No streets at \(name)") }
                } else if name == "survey" {
                    guard scene?.context.photogrammetry.isEmpty == false else { return XCTFail("Missing survey") }
                    if let sourceCredit { scene?.mapCredits = [sourceCredit, "© OpenStreetMap contributors"] }
                }
            }
            let page = try await files.scenery(world, block: values[0]/100, scene: scene)
            XCTAssertNotEqual(page, 0)
            print("Take \(take) starts at frame \(shot+1), page \(page), buildings \(scene?.buildingCount ?? 0)")
            ride.speed = 9
            ride.watts = 214
            ride.rpm = 87
            if shot == 0 {
                try process.run()
                try channel.input.close()
            }
            for frame in 0..<values[2] {
                shot += 1
                if ride.roam != nil {
                    if frame > 0 { ride.advance(seconds: 1.0/30, sample: SensorSample(watts: 214, rpm: 87, bpm: 142)) }
                } else {
                    ride.elapsed = Double(frame)/30
                    ride.distance = start + ride.elapsed * ride.speed
                }
                let packet = try XCTUnwrap(road.packet(ride, moving: true, phase: ride.elapsed * 87 * .pi / 30,
                    camera: shot * 256 + values[1], rig: rig, page: page))
                let file = output.appendingPathComponent(String(format: "ride-%05d.png", shot))
                let deadline = Date().addingTimeInterval(180)
                while !FileManager.default.fileExists(atPath: file.path) {
                    guard process.isRunning, Date() < deadline else { return XCTFail("Missing \(file.path)") }
                    channel.publish(packet)
                    try await Task.sleep(nanoseconds: 12_000_000)
                }
            }
        }
        try await stop(process, channel)
        XCTAssertGreaterThan(shot, 0)
    }

    private func stop(_ process: Process, _ channel: UltraChannel) async throws {
        // Metal waits for outstanding pipeline compilation on a cold launch.
        let deadline = Date().addingTimeInterval(120)
        while process.isRunning && Date() < deadline {
            channel.publish(Data("STOP".utf8))
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard !process.isRunning else { return XCTFail("Renderer did not shut down") }
        XCTAssertEqual(process.terminationStatus, 0)
    }

    func testUnrealReceivesTheRide() async throws {
        guard let check = ProcessInfo.processInfo.environment["OPENBALLERN_ULTRA_CHECK"] else {
            throw XCTSkip("Run scripts/ultra.sh check to launch the editor.")
        }
        if check == "sequence" { throw XCTSkip("Running sequence instead") }
        let process: Process
        let packaged = check == "packaged"
        if packaged {
            process = Process()
            process.executableURL = URL(fileURLWithPath: try XCTUnwrap(ultraSetting("GAME")))
            process.arguments = ["-UltraStream", "-UltraVerify", "-windowed", "-ResX=1280", "-ResY=720", "-NoSound"]
        } else {
            process = try XCTUnwrap(ultraEditor())
        }
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("ultra-\(UUID()).log")
        let hamburg = check == "hamburg" || packaged
        let capture = check == "capture" || hamburg
        let files = try UltraScenery()
        defer { withExtendedLifetime(files) {} }
        process.arguments?.append("-UltraData=" + files.directory.path)
        if packaged {
            process.arguments?.append(contentsOf: ["-unattended", "-corelimit=2", "-RenderOffscreen"])
        } else {
            process.arguments?.append(contentsOf: ["-UltraSmoke", "-unattended", "-NoCrashDialog",
                                                   "-nop4", "-corelimit=2", "-abslog=\(log.path)"])
            process.arguments?.append(contentsOf: capture ? ["-UltraCapture", "-RenderOffscreen"] : ["-nullrhi"])
        }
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
        let deadline = ProcessInfo.processInfo.systemUptime + (capture && !packaged ? 900 : 120)
        var ready = false
        var status: UInt8 = 0
        var step = 0
        while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
            ride.elapsed = Double(step)/30
            ride.distance = start + ride.elapsed * ride.speed
            let phase = ride.elapsed * 87 * .pi / 30
            let view = step < tileCount + 78 ? 4 : 0
            let packet = try XCTUnwrap(road.packet(ride, moving: true, phase: phase, camera: view, rig: rig, page: page))
            channel.publish(packet)
            let reply = channel.reply()
            if let reply { status = reply }
            if reply == 1 {
                ready = true
                step += 1
                if packaged && step == tileCount + 90 {
                    try await verifyWorlds(process, channel, files, rig)
                    try await stop(process, channel)
                    return
                }
            }
            try await Task.sleep(nanoseconds: 33_333_333)
        }
        if packaged {
            let waiting = ["stream", "frames", "rig", "face", "survey"]
            return XCTFail("Packaged renderer stopped after \(step) frames waiting for \(waiting[Int(min(status, 4))])")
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

    private func verifyWorlds(_ process: Process, _ channel: UltraChannel,
                              _ files: UltraScenery, _ rig: UInt32) async throws {
        let track = try RealTrack(roam: RoamStart(name: "Crossing", latitude: 0, longitude: 0, bearing: 0))
        var road = UltraRoad()
        for world in RideWorld.allCases + [.real(track), .azure] {
            var ride = Ride(rider: Rider(), source: .demo, mode: .free, world: world)
            var scene: RealScenerySnapshot?
            if world.track != nil {
                let street = RealMapFeature(layer: "transportation", kind: 2, tags: ["class": "minor"],
                                            paths: [[.init(1,-500), .init(1,500)]])
                scene = try XCTUnwrap(RealSceneryMesh.build(track: track, distance: 0, features: [street],
                    tiles: [:], mapped: true, partial: false, revision: 1, roam: ride.roam?.pose))
                ride.installScenery(scene)
            }
            let page = try await files.scenery(world, block: 0, scene: scene)
            XCTAssertNotEqual(page, 0)
            var received = 0
            let deadline = Date().addingTimeInterval(60)
            while process.isRunning && Date() < deadline && received < 5 {
                ride.advance(seconds: 1.0/30, sample: SensorSample(watts: 185, rpm: 87, bpm: 125))
                channel.publish(try XCTUnwrap(road.packet(ride, moving: true, rig: rig, page: page)))
                if channel.reply() == UInt8(1 + world.ultraID*16) { received += 1 }
                try await Task.sleep(nanoseconds: 33_333_333)
            }
            guard received == 5 else { return XCTFail("No complete cooked page for \(world.id)") }
            print("Packaged ULTRA loaded \(world.id) and the rider")
        }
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
    }

    func testRoamFollowsSteeringAndRetiresStreetFiles() async throws {
        let track = try RealTrack(roam: RoamStart(name: "Test", latitude: 0, longitude: 0, bearing: 0))
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free, world: .real(track))
        let street = RealMapFeature(layer: "transportation", kind: 2, tags: ["class": "minor"],
                                    paths: [[.init(1,-500), .init(1,500)]])
        let scene = try XCTUnwrap(RealSceneryMesh.build(track: track, distance: 0, features: [street],
            tiles: [:], mapped: true, partial: false, revision: 1, roam: ride.roam?.pose))
        ride.installScenery(scene)
        let store = try UltraScenery()
        let page = try await store.scenery(.real(track), block: 0, scene: scene)
        let manifest = try Data(contentsOf: store.directory.appendingPathComponent(String(page)))
        let tile = manifest.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 12, as: UInt32.self) }
        let url = store.directory.appendingPathComponent(String(tile))
        let geo = try Data(contentsOf: url)
        XCTAssertEqual(geo.prefix(4), Data("GEO1".utf8))
        XCTAssertEqual(geo.count, 16 + scene.context.vertices.count * 20 + scene.context.plantings.count * 32)
        var road = UltraRoad()
        let power = SensorSample(watts: 185, rpm: 87, bpm: 125)
        ride.advance(seconds: 6, sample: power)
        ride.steer(1, brake: 0)
        ride.advance(seconds: 1.4, sample: power)
        let pose = try XCTUnwrap(ride.roam?.pose)
        XCTAssertGreaterThan(pose.bearing, 0.5)
        let packet = try XCTUnwrap(road.packet(ride, moving: true, camera: 4, page: page))
        let f = fields(packet)
        let index = 6 + 8 * 3
        XCTAssertEqual(Array(f[index...index+2]), [-pose.roadPoint.p.z, pose.roadPoint.p.x, pose.roadPoint.p.y])
        XCTAssertEqual(f[index+4]-f[index+1], pose.roadPoint.forward.x * 2, accuracy: 0.0001)
        XCTAssertEqual(packet[1584], 0x94)
        let empty = try await store.scenery(.real(track), block: 0, scene: nil)
        XCTAssertEqual(empty, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testWorldPagesReuseOverlapAndKeepCameraBits() async throws {
        var road = UltraRoad()
        let store = try UltraScenery()
        for (index, world) in RideWorld.allCases.enumerated() {
            let ride = Ride(rider: Rider(), source: .demo, mode: .free, world: world)
            let packet = try XCTUnwrap(road.packet(ride, moving: true, camera: 0x105))
            XCTAssertEqual(packet[1584], UInt8(16*(index+1)+5))
            XCTAssertEqual(packet[1585], 1)
        }
        func ids(_ page: UInt32) throws -> Set<UInt32> {
            let data = try Data(contentsOf: store.directory.appendingPathComponent(String(page)))
            return Set(stride(from: 12, to: data.count, by: 4).map { offset in
                data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
            })
        }
        let a = try ids(await store.scenery(.azure, block: 0, scene: nil))
        let b = try ids(await store.scenery(.azure, block: 1, scene: nil))
        let c = try ids(await store.scenery(.fjord, block: 1, scene: nil))
        XCTAssertGreaterThan(a.count, 3)
        XCTAssertEqual(a.intersection(b).count, a.count-1)
        XCTAssertTrue(b.isDisjoint(with: c))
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
