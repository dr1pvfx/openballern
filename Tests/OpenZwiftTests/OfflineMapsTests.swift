import CryptoKit
import ImageIO
import os
import XCTest
@testable import OpenZwift

private final class OfflineFixture: URLProtocol {
    static let catalog = Data(#"{"tiles":["https://tiles.openfreemap.org/planet/20261213_001/{z}/{x}/{y}.pbf"]}"#.utf8)
    static let vector = Data([26, 12, 10, 8] + Array("building".utf8) + [120, 2])

    struct State {
        var requests = [URLRequest]()
        var elevation = Data()
        var catalog = OfflineFixture.catalog
        var vector = OfflineFixture.vector
        var atlas: Data?
        var status = 200
        var declaredLength: String?
    }
    static let state = OSAllocatedUnfairLock(initialState: State())

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let captured = request
        let url = captured.url!
        let current = Self.state.withLock { state in
            state.requests.append(captured)
            return state
        }
        let data: Data
        var status = current.status
        switch (url.host, url.pathExtension) {
        case ("atlas.invalid", "") where url.path == "/v1/atlas-tiles/8193/8193":
            data = current.atlas ?? Data()
            status = current.atlas == nil ? 404 : 200
        case ("atlas.invalid", "") where url.path == "/v1/maps/auto/8193/8193":
            data = Data()
            status = 404
        case ("tiles.openfreemap.org", "") where url.path == "/planet": data = current.catalog
        case ("tiles.openfreemap.org", "pbf"): data = current.vector
        case ("s3.amazonaws.com", "png"): data = current.elevation
        default:
            XCTFail("Unexpected request")
            data = Data()
        }
        var headers = [String:String]()
        if url.path.hasPrefix("/v1/atlas-tiles/") {
            headers["X-Atlas-SHA256"] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        headers["Content-Length"] = current.declaredLength
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class OfflineMapsTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let terrain = RealTileID(z: 12, x: 2048, y: 2048)
    private let streets = RealTileID(z: 14, x: 8193, y: 8193)

    override func setUpWithError() throws {
        let image = try XCTUnwrap(CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8,
                                            bytesPerRow: 1024, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        image.setFillColor(red: 128/255, green: 0, blue: 0, alpha: 1)
        image.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
        let png = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try XCTUnwrap(image.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let elevation = png as Data
        OfflineFixture.state.withLock { $0 = OfflineFixture.State(elevation: elevation) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func track(longitude: Double = 0.033) throws -> RealTrack {
        try RealTrack(name: "Private file", coordinates: [
            GeoPoint(latitude: -0.033, longitude: longitude, elevation: 5),
            GeoPoint(latitude: -0.032, longitude: longitude, elevation: 5)
        ])
    }

    private func store(requests: Int = 3000, bytes: Int = 50_000_000) -> OfflineMaps {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OfflineFixture.self]
        return OfflineMaps(directory: directory, session: URLSession(configuration: config),
                           pacing: .zero, requestLimit: requests, byteLimit: bytes)
    }

    func testShorterCourseInsidePremadeCoverageNeverRequestsTilesOrDuplicatesFiles() async throws {
        let alster = try XCTUnwrap(RealTrack.premade().first { $0.name == "Hamburg · Außenalster" })
        let points = stride(from: 0.0, through: 2350.0, by: 10).map { alster.coordinate(at: $0) }
        let personal = try RealTrack(name: "Morning ride", coordinates: points)
        XCTAssertFalse(alster.covers(personal))
        let maps = store()
        try await maps.prepare(personal)
        let status = await maps.status(for: try personal.reversed())
        XCTAssertTrue(status.complete)
        XCTAssertEqual(status.included, status.total)
        XCTAssertEqual(status.downloaded, 0)
        XCTAssertTrue(OfflineFixture.state.withLock { $0.requests.isEmpty })
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    func testAtlasGapUsesOfflineStreetAndTerrainFallback() async throws {
        let route = try track()
        let server = try XCTUnwrap(OnlineServer("https://atlas.invalid"))
        let maps = store()
        try await maps.prepare(route, server: server)
        let saved = await maps.status(for: route, server: server)
        XCTAssertTrue(saved.complete)
        XCTAssertEqual(saved.downloaded, 2)
        try await maps.prepare(route, server: server)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OfflineFixture.self]
        let source = RealScenerySource(library: MapLibrary(directory: directory),
                                       community: CommunityMaps(session: URLSession(configuration: config)),
                                       offline: maps, stream: AtlasStream(session: URLSession(configuration: config)))
        let frame = await source.load(track: route, distance: 0, revision: 1, online: false, server: server)
        XCTAssertEqual(frame?.pendingAtlas, [])
        XCTAssertEqual(frame?.partial, false)
        let requests = OfflineFixture.state.withLock { $0.requests }
        XCTAssertEqual(requests.count, 4)
        XCTAssertEqual(requests.first?.url?.host, "atlas.invalid")
        XCTAssertTrue(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
        let online = await source.load(track: route, distance: 0, revision: 2, online: true, server: server)
        XCTAssertEqual(online?.pendingAtlas, [streets])
        XCTAssertEqual(online?.partial, false)
        XCTAssertEqual(OfflineFixture.state.withLock { $0.requests.count }, 6)
    }

    func testNewAtlasWinsOverBasicDownloadAndCanBeSavedWithoutDeletingIt() async throws {
        let route = try track()
        let reverse = try route.reversed()
        let server = try XCTUnwrap(OnlineServer("https://atlas.invalid"))
        let maps = store()
        // A legacy preload contains only the original streets and elevation.
        try await maps.prepare(route)
        let basic = await maps.status(for: route, server: server)
        XCTAssertEqual(basic.basicAreas, [streets])
        let library = MapLibrary(directory: directory)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OfflineFixture.self]
        let source = RealScenerySource(library: library,
                                       community: CommunityMaps(session: URLSession(configuration: config)),
                                       offline: maps, stream: AtlasStream(session: URLSession(configuration: config)))
        let grid = Array(repeating: "10", count: 4225).joined(separator: ",")
        let bytes = Data("""
        {"version":1,"credits":["Survey"],"look":[],"trees":[],"lamps":[],"solids":[],"ways":[],
         "tile":{"x":8193,"y":8193,"style":"game","version":1,"credit":"Fixture","heights":[\(grid)],
         "objects":[{"kind":"road","points":[[0.5,0.2],[0.5,0.8]]}]}}
        """.utf8)
        let atlas = try (bytes as NSData).compressed(using: .zlib) as Data
        OfflineFixture.state.withLock { $0.atlas = atlas }
        let online = await source.load(track: reverse, distance: 0, revision: 1, online: true, server: server)
        XCTAssertEqual(online?.atlasLabel, "Live Atlas")
        XCTAssertEqual(online?.mapRoads.count, 1)
        let offline = await source.load(track: reverse, distance: 0, revision: 2, online: false, server: server)
        XCTAssertNil(offline?.atlasLabel)
        XCTAssertEqual(offline?.partial, false)
        let updated = try await maps.upgrade(route, server: server, library: library)
        XCTAssertEqual(updated, 1)
        let saved = await maps.status(for: reverse, server: server)
        XCTAssertTrue(saved.complete)
        XCTAssertTrue(saved.basicAreas.isEmpty)
        let upgraded = await source.load(track: reverse, distance: 0, revision: 3, online: false, server: server)
        XCTAssertEqual(upgraded?.atlasLabel, "Atlas")
        XCTAssertEqual(upgraded?.mapRoads.count, 1)
        let other = await source.load(track: reverse, distance: 0, revision: 4, online: false, server: .defaultMaps)
        XCTAssertNil(other?.atlasLabel)
        XCTAssertEqual(other?.partial, false)
        XCTAssertEqual(OfflineFixture.state.withLock { $0.requests.compactMap { $0.url?.path } }, [
            "/elevation-tiles-prod/terrarium/12/2048/2048.png", "/planet", "/planet/20261213_001/14/8193/8193.pbf",
            "/v1/atlas-tiles/8193/8193", "/v1/atlas-tiles/8193/8193"
        ])
    }

    func testPlanDownloadAndReverseFromDiskWithoutAnotherNetworkCall() async throws {
        let track = try track(), reverse = try track.reversed()
        let maps = store()
        XCTAssertEqual(OfflineMaps.plan(for: track), [terrain, streets])
        XCTAssertEqual(OfflineMaps.plan(for: reverse), [terrain, streets])
        let results = OSAllocatedUnfairLock(initialState: [OfflineMapStatus]())
        try await maps.prepare(track) { current in results.withLock { $0.append(current) } }
        let log = results.withLock { $0 }
        XCTAssertEqual(log.map(\.saved), [0, 1, 2])
        let saved = try XCTUnwrap(log.last)
        let png = OfflineFixture.state.withLock { $0.elevation }
        XCTAssertTrue(saved.complete)
        XCTAssertEqual(saved.bytes, OfflineFixture.vector.count + png.count)
        let reopened = store()
        try await reopened.prepare(reverse)
        let restored = await reopened.status(for: reverse)
        XCTAssertEqual(restored, saved)
        let vector = await reopened.data(streets)
        let elevation = await reopened.data(terrain)
        XCTAssertEqual(vector, OfflineFixture.vector)
        XCTAssertEqual(elevation, png)
        let requests = OfflineFixture.state.withLock { $0.requests }
        XCTAssertEqual(requests.compactMap { $0.url?.absoluteString }, [
            "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/12/2048/2048.png",
            "https://tiles.openfreemap.org/planet",
            "https://tiles.openfreemap.org/planet/20261213_001/14/8193/8193.pbf"
        ])
        for req in requests {
            XCTAssertEqual(req.httpMethod, "GET")
            XCTAssertNil(req.httpBody)
            XCTAssertNil(req.value(forHTTPHeaderField: "Authorization"))
            XCTAssertNil(req.value(forHTTPHeaderField: "Cookie"))
            let agent = req.value(forHTTPHeaderField: "User-Agent") ?? ""
            XCTAssertTrue(agent.contains("openballern"))
            XCTAssertFalse(agent.contains(track.name))
        }
    }

    func testLimitsIncludeCatalogAndRequireExplicitContinuation() async throws {
        let route = try track()
        let bytes = 6_000_000 + OfflineFixture.catalog.count + OfflineFixture.state.withLock { $0.elevation.count } - 1
        for maps in [store(requests: 2), store(bytes: bytes)] {
            OfflineFixture.state.withLock { $0.requests = [] }
            do {
                try await maps.prepare(route)
                XCTFail("A new batch must wait for an explicit action")
            } catch OfflineMapError.limit {}
            let partial = await maps.status(for: route)
            XCTAssertEqual(partial.saved, 1)
            XCTAssertFalse(partial.complete)
            XCTAssertEqual(OfflineFixture.state.withLock { $0.requests.count }, 2)
            try await maps.prepare(route)
            let complete = await maps.status(for: route)
            XCTAssertTrue(complete.complete)
            XCTAssertEqual(OfflineFixture.state.withLock { $0.requests.count }, 4)
            try await maps.remove(route)
        }
    }

    func testCancellationRetainsCompletedTilesAndBlocksOverlappingWrites() async throws {
        let maps = store(), route = try track()
        let task = Task {
            try await maps.prepare(route) { progress in
                guard progress.saved == 1 else { return }
                do {
                    try await maps.remove(route)
                    XCTFail("Remove raced an active download")
                } catch OfflineMapError.busy {} catch { XCTFail("Unexpected failure") }
                do {
                    try await maps.prepare(route)
                    XCTFail("Reentrant downloads must not start")
                } catch OfflineMapError.busy {} catch { XCTFail("Unexpected failure") }
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            try await task.value
            XCTFail("Cancellation ignored")
        } catch is CancellationError {}
        let partial = await maps.status(for: route)
        XCTAssertEqual(partial.saved, 1)
        XCTAssertEqual(OfflineFixture.state.withLock { $0.requests.count }, 1)
        try await maps.prepare(route)
        XCTAssertEqual(OfflineFixture.state.withLock { $0.requests.count }, 3)
    }

    func testDamagedDataGetsRepairedAndRemovalLeavesOtherFilesAlone() async throws {
        let maps = store(), route = try track(), neighbor = try track(longitude: 0.055)
        try await maps.prepare(route)
        let vector = directory.appendingPathComponent("v1-14-8193-8193.tile")
        var data = try Data(contentsOf: vector)
        data[0] ^= 1
        try data.write(to: vector)
        let missing = await maps.data(streets)
        XCTAssertNil(missing)
        let partial = await maps.status(for: route)
        XCTAssertEqual(partial.saved, 1)
        try await maps.prepare(route)
        try await maps.prepare(neighbor)
        let paths = OfflineFixture.state.withLock { $0.requests.compactMap { $0.url?.pathExtension } }
        XCTAssertEqual(paths.filter { $0 == "png" }.count, 1)
        XCTAssertEqual(paths.filter { $0 == "pbf" }.count, 3)
        let other = directory.appendingPathComponent("notes.txt")
        try Data([1]).write(to: other)
        try await maps.remove(route)
        let cleared = await maps.status(for: route)
        let shared = await maps.status(for: neighbor)
        XCTAssertEqual(cleared.saved, 0)
        XCTAssertEqual(shared.saved, 1)
        XCTAssertEqual(try Data(contentsOf: other), Data([1]))
        try FileManager.default.createDirectory(at: vector, withIntermediateDirectories: false)
        try await maps.remove(route)
        XCTAssertTrue(FileManager.default.fileExists(atPath: vector.path))
    }

    func testTileLinksCannotReadOrOverwriteOtherData() async throws {
        let maps = store(), route = try track()
        let other = directory.appendingPathComponent("private.file")
        try Data([1]).write(to: other)
        let file = directory.appendingPathComponent("v1-12-2048-2048.tile")
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
        let read = await maps.data(terrain)
        XCTAssertNil(read)
        do {
            try await maps.prepare(route)
            XCTFail("Replaced a symbolic link")
        } catch OfflineMapError.storage {}
        try await maps.remove(route)
        XCTAssertEqual(try Data(contentsOf: other), Data([1]))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: file.path), other.path)
    }

    func testMalformedInputHostAndResponseLengthLimits() async throws {
        let maps = store(), route = try track()
        OfflineFixture.state.withLock { $0.declaredLength = "1000001" }
        do {
            try await maps.prepare(route)
            XCTFail("Oversized elevation response accepted")
        } catch OfflineMapError.unavailable {}
        OfflineFixture.state.withLock {
            $0.declaredLength = nil
            $0.elevation = Data(repeating: 0, count: 1_000_001)
        }
        do {
            try await maps.prepare(route)
            XCTFail("Unbounded stream accepted")
        } catch OfflineMapError.unavailable {}
        OfflineFixture.state.withLock {
            $0.elevation = Data([1, 2])
            $0.vector = Data([26, 255])
        }
        do {
            try await maps.prepare(route)
            XCTFail("Corrupt PNG or PBF accepted")
        } catch OfflineMapError.incomplete {}
        let empty = await maps.status(for: route)
        XCTAssertEqual(empty.saved, 0)
        OfflineFixture.state.withLock {
            $0.catalog = Data(#"{"tiles":["https://tiles.openfreemap.org/planet/../{z}/{x}/{y}.pbf"]}"#.utf8)
            $0.requests = []
        }
        do {
            try await maps.prepare(route)
            XCTFail("Untrusted template accepted")
        } catch OfflineMapError.unavailable {}
        XCTAssertEqual(OfflineFixture.state.withLock { $0.requests.count }, 2)
        OfflineFixture.state.withLock {
            $0.status = 429
            $0.requests = []
        }
        for _ in 0..<2 {
            do {
                try await maps.prepare(route)
                XCTFail("Throttle ignored")
            } catch OfflineMapError.unavailable {}
        }
        XCTAssertEqual(OfflineFixture.state.withLock { $0.requests.count }, 1)
    }
}
