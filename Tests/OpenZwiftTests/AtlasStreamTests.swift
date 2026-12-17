import AppKit
import CryptoKit
import Metal
import os
import XCTest
@testable import OpenZwift

private final class AtlasFixture: URLProtocol {
    struct State {
        var time = Date()
        var tile: Data?
        var badHash = false
        var paths = [String]()
    }
    static let state = OSAllocatedUnfairLock(initialState: State())
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        XCTAssertNil(url.query)
        XCTAssertNil(request.value(forHTTPHeaderField:"Authorization"))
        XCTAssertNil(request.value(forHTTPHeaderField:"Cookie"))
        let state = Self.state.withLock { value in
            value.paths.append(url.path)
            return value
        }
        let bytes: Data?
        if url.path == "/v1/maps/auto/8192/8192" {
            bytes = Self.base
        } else {
            XCTAssertEqual(url.path, "/v1/atlas-tiles/8192/8192")
            bytes = state.tile
        }
        let data = bytes ?? Data()
        let hash = SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
        let headers = ["Content-Length":String(data.count),"X-Atlas-SHA256":state.badHash ? "bad" : hash]
        let response = HTTPURLResponse(url:url,statusCode:bytes == nil ? 404 : 200,httpVersion:nil,headerFields:headers)!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:data)
        client?.urlProtocolDidFinishLoading(self)
    }

    static let base = Data("""
    {"version":1,"style":"game","x":8192,"y":8192,"credit":"Fixture",
    "heights":[\(Array(repeating:"10",count:4225).joined(separator:","))],
    "objects":[{"kind":"road","points":[[0.5,0.2],[0.5,0.8]]}]}
    """.utf8)
    static func pack(x: Int = 8192, pro: Bool = false) throws -> Data {
        let tile = String(decoding:base,as:UTF8.self).replacingOccurrences(of:"\"x\":8192",with:"\"x\":\(x)")
        let overlay = pro ? #","pro":{"version":1,"streets":[],"points":[],"areas":[],"roofs":[],"facades":[]}"# : ""
        let json = Data("""
        {"version":1,"tile":\(tile)\(overlay),"credits":["Canopy"],"look":[],"trees":[[0.53,0.46,6,3]],
         "lamps":[],"solids":[],"ways":[]}
        """.utf8)
        return try (json as NSData).compressed(using:.zlib) as Data
    }
}

final class AtlasStreamTests: XCTestCase {
    let server = OnlineServer("https://atlas.invalid")!
    let id = RealTileID(z:14,x:8192,y:8192)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUp() {
        AtlasFixture.state.withLock { $0 = AtlasFixture.State() }
    }

    private func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AtlasFixture.self]
        return URLSession(configuration:config)
    }

    private func loader() -> AtlasStream {
        AtlasStream(session:session(),now:{ AtlasFixture.state.withLock { $0.time } })
    }

    private func track() throws -> RealTrack {
        try RealTrack(name:"Private route",coordinates:[
            GeoPoint(latitude:-0.011,longitude:0.011,elevation:10),
            GeoPoint(latitude:-0.009,longitude:0.011,elevation:10)])
    }

    func testPreloadUsesInstalledProWithoutRequestAndRechecksReplacements() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let route = try track()
        let reverse = try route.reversed()
        let file = directory.appendingPathComponent("8192/8192.atlas")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try AtlasFixture.pack(pro: true).write(to: file)
        let library = MapLibrary(directory: directory, atlasDirectory: directory)
        let store = OfflineMaps(directory: directory, library: library, session: session(), pacing: .zero)
        try await store.prepare(route, server: server)
        let ready = await store.status(for: reverse, server: server)
        XCTAssertTrue(ready.complete)
        XCTAssertEqual(ready.total, 1)
        XCTAssertEqual(ready.installedPro, 1)
        XCTAssertEqual(ready.downloaded, 0)
        XCTAssertEqual(ready.bytes, 0)
        let source = RealScenerySource(library: library, offline: store, stream: loader())
        let frame = await source.load(track: reverse, distance: 0, revision: 1, online: false, style: .high, server: server)
        XCTAssertEqual(frame?.atlasLabel, "Atlas PRO")
        try await store.remove(route, server: server)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(AtlasFixture.state.withLock { $0.paths }, [])

        try Data([1, 2]).write(to: file, options: .atomic)
        let broken = await store.status(for: route, server: server)
        XCTAssertFalse(broken.complete)
        let medium = try AtlasFixture.pack()
        AtlasFixture.state.withLock { $0.tile = medium }
        try await store.prepare(route, server: server)
        XCTAssertEqual(AtlasFixture.state.withLock { $0.paths }, ["/v1/atlas-tiles/8192/8192"])
        try AtlasFixture.pack(pro: true).write(to: file, options: .atomic)
        let replaced = await store.status(for: route, server: server)
        XCTAssertEqual(replaced, ready)
    }

    func testPreloadedAtlasCoversBothDirectionsWithoutStreaming() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let route = try track()
        let bytes = try AtlasFixture.pack()
        AtlasFixture.state.withLock { $0.tile = bytes }
        let store = OfflineMaps(directory: directory, session: session(), pacing: .zero)
        try await store.prepare(route, server: server)
        let reopened = OfflineMaps(directory: directory, session: session(), pacing: .zero)
        let reverse = try route.reversed()
        let saved = await reopened.status(for: reverse, server: server)
        XCTAssertTrue(saved.complete)
        XCTAssertEqual(saved.bytes, bytes.count)
        XCTAssertEqual(saved.downloaded, 1)
        let other = await reopened.status(for: route, server: .defaultMaps)
        XCTAssertFalse(other.complete)
        try await reopened.prepare(reverse, server: server)
        let source = RealScenerySource(library: MapLibrary(directory: directory),
                                       community: CommunityMaps(session: session()), offline: reopened, stream: loader())
        for online in [false, true] {
            let frame = await source.load(track: reverse, distance: 0, revision: 1, online: online, server: server)
            XCTAssertEqual(frame?.pendingAtlas, [])
            XCTAssertEqual(frame?.partial, false)
            XCTAssertTrue(frame?.mapCredits.contains("Canopy") == true)
        }
        XCTAssertEqual(AtlasFixture.state.withLock { $0.paths }, ["/v1/atlas-tiles/8192/8192"])
        try await reopened.remove(reverse, server: server)
        let removed = await reopened.status(for: route, server: server)
        XCTAssertFalse(removed.complete)
    }

    func testPreviewAndRideShareVerifiedAtlasButNotOfflineOrAcrossServers() async throws {
        let bytes = try AtlasFixture.pack(pro: true)
        AtlasFixture.state.withLock { $0.tile = bytes }
        let source = RealScenerySource(library: MapLibrary(directory: directory),
                                       community: CommunityMaps(session: session()),
                                       offline: OfflineMaps(directory: directory), stream: loader())
        let route = try track()
        let preview = await source.previewSource().load(track: route, distance: 0, revision: 1, server: server)
        XCTAssertEqual(preview?.atlasLabel, "Live Atlas PRO")
        AtlasFixture.state.withLock { $0.tile = nil }
        let reverse = try route.reversed()
        let ride = await source.load(track: reverse, distance: 0, revision: 1, server: server)
        XCTAssertEqual(ride?.atlasLabel, "Live Atlas PRO")
        XCTAssertEqual(ride?.trackID, reverse.id)
        XCTAssertEqual(ride?.mapRoads.count, 1)
        let offline = await source.load(track: reverse, distance: 0, revision: 2, online: false, server: server)
        XCTAssertNil(offline)
        XCTAssertEqual(AtlasFixture.state.withLock { $0.paths.count }, 1)
        let other = await source.load(track: route, distance: 0, revision: 3, server: OnlineServer("https://other.invalid")!)
        XCTAssertNil(other?.atlasLabel)
        XCTAssertEqual(AtlasFixture.state.withLock { $0.paths.count }, 3)
    }

    @MainActor
    func testInstalledProReplacesPreloadWhileStoppedOffline() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let route = try track()
        let bytes = try AtlasFixture.pack()
        AtlasFixture.state.withLock { $0.tile = bytes }
        let store = OfflineMaps(directory: directory, session: session(), pacing: .zero)
        try await store.prepare(route, server: server)
        let source = RealScenerySource(library: MapLibrary(directory: directory, atlasDirectory: directory),
                                       community: CommunityMaps(session: session()), offline: store, stream: loader())
        let controller = RealScenery(source: source, clock: { AtlasFixture.state.withLock { $0.time } })
        defer { controller.stop() }
        func waitForMap(_ expected: String) async throws {
            for _ in 0..<200 {
                controller.update(track: route, distance: 0, online: false, server: server)
                if controller.snapshot?.atlasLabel == expected { return }
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTFail("Did not switch to \(expected)")
        }
        try await waitForMap("Atlas")
        let file = directory.appendingPathComponent("8192/8192.atlas")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try AtlasFixture.pack(pro: true).write(to: file, options: .atomic)
        AtlasFixture.state.withLock { $0.time.addTimeInterval(31) }
        try await waitForMap("Atlas PRO")
        XCTAssertEqual(controller.status, "Atlas PRO")
        try Data([1, 2]).write(to: file, options: .atomic)
        AtlasFixture.state.withLock { $0.time.addTimeInterval(31) }
        try await waitForMap("Atlas")
        XCTAssertEqual(AtlasFixture.state.withLock { $0.paths }, ["/v1/atlas-tiles/8192/8192"])
    }

    func testMissingThenPublishedAndOfflineIsolation() async throws {
        let library = MapLibrary(directory:directory)
        let source = RealScenerySource(library:library,community:CommunityMaps(session:session()),
                                       offline:OfflineMaps(directory:directory),stream:loader())
        let track = try track()
        let first = await source.load(track:track,distance:0,revision:1,server:server)
        XCTAssertEqual(first?.pendingAtlas,[id])
        XCTAssertEqual(first?.partial,false)
        let bytes = try AtlasFixture.pack()
        AtlasFixture.state.withLock { $0.tile = bytes }
        let early = await source.hasNewAtlas([id],server:server)
        XCTAssertFalse(early)
        AtlasFixture.state.withLock { $0.time.addTimeInterval(31) }
        let arrived = await source.hasNewAtlas([id],server:server)
        XCTAssertTrue(arrived)
        let live = await source.load(track:track,distance:0,revision:2,server:server)
        XCTAssertEqual(live?.description,"Live Atlas · Game · Normal")
        XCTAssertTrue(live?.mapCredits.contains("Canopy") == true)
        XCTAssertEqual(live?.pendingAtlas,[])
        let high = await source.load(track:track,distance:0,revision:3,style:.high,server:server)
        XCTAssertEqual(high?.description,live?.description)
        let offline = await source.load(track:track,distance:0,revision:4,online:false,server:server)
        XCTAssertNil(offline)
        let records = await library.records(in:MapRegion(track:track),style:.normal)
        XCTAssertTrue(records.isEmpty)
        XCTAssertEqual(AtlasFixture.state.withLock { $0.paths },[
            "/v1/atlas-tiles/8192/8192","/v1/maps/auto/8192/8192","/v1/atlas-tiles/8192/8192"])
    }

    @MainActor
    func testStoppedRiderPicksUpTileWithoutRestarting() async throws {
        let source = RealScenerySource(library:MapLibrary(directory:directory),community:CommunityMaps(session:session()),
                                       offline:OfflineMaps(directory:directory),stream:loader())
        let scenery = RealScenery(source:source,clock:{ AtlasFixture.state.withLock { $0.time } })
        defer { scenery.stop() }
        let route = try track()
        scenery.update(track:route,distance:0,online:true,server:server)
        for _ in 0..<200 where scenery.snapshot == nil { try await Task.sleep(for:.milliseconds(25)) }
        let fallback = try XCTUnwrap(scenery.snapshot)
        XCTAssertEqual(fallback.pendingAtlas,[id])
        let data = try AtlasFixture.pack()
        AtlasFixture.state.withLock { $0.tile = data; $0.time.addTimeInterval(31) }
        for _ in 0..<200 {
            scenery.update(track:route,distance:0,online:true,server:server)
            if scenery.snapshot?.revision != fallback.revision { break }
            try await Task.sleep(for:.milliseconds(25))
        }
        XCTAssertTrue(scenery.status.hasPrefix("Live Atlas"))
        XCTAssertEqual(scenery.snapshot?.pendingAtlas,[])
        XCTAssertEqual(AtlasFixture.state.withLock { $0.paths.count },3)
    }

    func testDamagedMisaddressedOversizedAndCrossServerTiles() async throws {
        let stream = loader()
        let valid = try AtlasFixture.pack()
        for (payload,badHash) in [(valid,true),(try AtlasFixture.pack(x:10),false),
                                  (Data([1,2]),false),(Data(repeating:1,count:(2<<20)+1),false)] {
            AtlasFixture.state.withLock { $0.tile = payload; $0.badHash = badHash; $0.time.addTimeInterval(31) }
            let cells = await stream.nearby([id],server:server)
            XCTAssertTrue(cells.isEmpty)
        }
        AtlasFixture.state.withLock { $0.tile = valid; $0.time.addTimeInterval(31) }
        let success = await stream.nearby([id],server:server)
        XCTAssertNotNil(success[id])
        AtlasFixture.state.withLock { $0.tile = nil }
        let other = await stream.nearby([id],server:OnlineServer("https://other.invalid")!)
        XCTAssertNil(other[id])
    }

    /// Explicit operator smoke test against the configured server. No rider
    /// profile, private track, local scenery library or account is used.
    @MainActor
    func testStreamedRidePreview() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let origin = env["OPENBALLERN_TEST_ATLAS_STREAM"], let server = OnlineServer(origin),
              let folder = env["OPENBALLERN_TEST_ATLAS_OUTPUT"], MTLCreateSystemDefaultDevice() != nil
        else { throw XCTSkip("Requires a streaming test server, output directory and Metal") }
        _ = NSApplication.shared
        let stream = AtlasStream()
        let routes = try await stream.routes(server:server)
        let route = try XCTUnwrap(routes.first { $0.id == "galibier" })
        let track = try await stream.track(route,server:server)
        let source = RealScenerySource(library:MapLibrary(directory:directory),offline:OfflineMaps(directory:directory),
                                       stream:stream)
        let view = RideSceneView(frame:NSRect(x:0,y:0,width:1280,height:720))
        view.world = .real(track)
        view.cameraMode = 1
        for (index,metres) in [120.0,4800.0,13000.0].enumerated() {
            let frame = await source.load(track:track,distance:metres,revision:index,online:true,
                                          style:index == 0 ? .normal : .high,server:server)
            let scene = try XCTUnwrap(frame)
            print("Stream preview",metres,scene.description,scene.buildingCount,scene.context.plantings.count)
            XCTAssertTrue(scene.description.hasPrefix("Live Atlas"))
            XCTAssertTrue(scene.pendingAtlas.isEmpty)
            XCTAssertFalse(scene.mapRoads.isEmpty)
            view.scenery = scene
            view.update(distance:metres,speed:9,cadence:80,grade:track.grade(at:metres))
            for aerial in [false,true] {
                view.aerialPreview = aerial
                let tiff = try XCTUnwrap(view.snapshot().tiffRepresentation)
                let png = try XCTUnwrap(NSBitmapImageRep(data:tiff)?.representation(using:.png,properties:[:]))
                let name = "Galibier-\(index)-" + (aerial ? "aerial" : "road") + ".png"
                try png.write(to:URL(fileURLWithPath:folder).appendingPathComponent(name))
            }
        }
    }
}
