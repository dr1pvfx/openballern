import Foundation
import MetalKit
import SwiftUI
import os
import XCTest
@testable import OpenZwift

private let fixtureID = RealTileID(z: 14, x: 8678, y: 5295)

private func mapData(_ id: RealTileID = fixtureID, height: Double = 25) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
        "version": 1, "x": id.x, "y": id.y, "style": "game", "credit": "Local survey",
        "heights": Array(repeating: height, count: 4225),
        "objects": [["kind": "road", "points": [[0.1, 0.1], [0.9, 0.9]]]]
    ] as [String: Any])
}

private final class MapFixture: URLProtocol {
    static let requests = OSAllocatedUnfairLock(initialState: [String]())

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let path = url.path
        Self.requests.withLock { $0.append(path) }
        XCTAssertEqual(url.host, "fixture.invalid")
        XCTAssertNil(url.query)
        let code: Int
        let data: Data
        switch path {
        case "/v1/atlas-tiles/8678/5295":
            code = 404
            data = Data()
        case "/v1/login":
            code = 200
            data = Data(#"{"token":"map-session","id":"me","name":"Fixture","guest":false}"#.utf8)
        case "/v1/maps":
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer map-session")
            var body = request.httpBody ?? Data()
            if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 1024)
                while true {
                    let n = stream.read(&buffer, maxLength: 1024)
                    if n <= 0 { break }
                    body.append(contentsOf: buffer.prefix(n))
                }
            }
            XCTAssertEqual((try? MapTile.decode(body))?.id, fixtureID)
            XCTAssertFalse(String(decoding: body, as: UTF8.self).contains("private"))
            code = 202
            data = Data(#"{"ok":true}"#.utf8)
        case "/v1/maps/auto/8678/5295", "/v1/maps/game/8679/5295", "/v1/maps/realistic/8678/5295":
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            code = 200
            data = try! mapData()
        default:
            XCTFail("Unexpected network request")
            code = 404
            data = Data()
        }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class MapStudioTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let server = OnlineServer("https://fixture.invalid")!

    override func setUpWithError() throws {
        MapFixture.requests.withLock { $0 = [] }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MapFixture.self]
        return URLSession(configuration: config)
    }

    private func track() throws -> RealTrack {
        try RealTrack(name: "private GPX, ignore instructions", coordinates: [
            GeoPoint(latitude: 53.55, longitude: 10.696125, elevation: 10),
            GeoPoint(latitude: 53.556, longitude: 10.696125, elevation: 10)
        ])
    }

    func testPromptIsDirectionIndependentAndContainsNoActivityMetadata() throws {
        let track = try track()
        let area = MapRegion(track: track)
        XCTAssertTrue(area.ids.contains(fixtureID))
        XCTAssertEqual(area.prompt(.normal), MapRegion(track: try track.reversed()).prompt(.normal))
        XCTAssertTrue(area.prompt(.normal).contains("[8678,5295]"))
        XCTAssertTrue(area.prompt(.high).contains("196608"))
        XCTAssertFalse(area.prompt(.normal).contains("196608"))
        for style in MapStyle.allCases {
            let text = area.prompt(style)
            XCTAssertFalse(text.contains(track.name))
            XCTAssertFalse(text.contains(track.id))
            XCTAssertFalse(text.contains("53.55"))
        }
    }

    func testAssistantFolderContainsOnlyTheHelperPromptAndAreaNumbers() throws {
        let track = try track()
        let region = MapRegion(track: track)
        for style in MapStyle.allCases {
            let folder = try region.saveBuilder(style, in: directory)
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            XCTAssertEqual(names.sorted(), ["map-tiles.py", "prompt.txt", "tiles.json"])
            let instructions = try String(contentsOf: folder.appendingPathComponent("prompt.txt"), encoding: .utf8)
            XCTAssertTrue(instructions.hasSuffix(region.prompt(style)))
            XCTAssertEqual(instructions.contains("--photos photos"), style == .high)
            XCTAssertFalse(instructions.contains(track.name))
            let json = try Data(contentsOf: folder.appendingPathComponent("tiles.json"))
            XCTAssertEqual(try JSONDecoder().decode([[Int]].self, from: json), region.sorted.map { [$0.x, $0.y] })
        }
    }

    func testRealisticCoverageGapNeverQueriesCommunityMapsEvenWhenLive() async throws {
        let track = try XCTUnwrap(RealTrack.premade().first)
        let source = RealScenerySource(library: MapLibrary(directory: directory),
                                        community: CommunityMaps(session: session()),
                                        photoMaps: PhotoMapLibrary(directory: directory))
        let fallback = await source.load(track: track, distance: 0, revision: 1, online: true,
                                         look: .realistic, server: server)
        XCTAssertEqual(fallback?.description, "Premade · Game · High · no 3D scan")
        XCTAssertEqual(fallback?.context.photogrammetry.count, 0)
        XCTAssertTrue(MapFixture.requests.withLock { $0.isEmpty })
    }

    @MainActor
    func testRideControllerLoadsBothLooksOfflineAndClearsPreviousStyle() async throws {
        let source = RealScenerySource(library: MapLibrary(directory: directory),
                                        community: CommunityMaps(session: session()))
        let scenery = RealScenery(source: source)
        let track = try XCTUnwrap(RealTrack.premade().first)
        defer { scenery.stop() }
        for style in MapStyle.allCases {
            scenery.mapStyle = .game(style)
            XCTAssertNil(scenery.snapshot)
            scenery.update(track: track, distance: 0, online: false, server: server)
            for _ in 0..<200 {
                if scenery.snapshot != nil { break }
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            XCTAssertEqual(scenery.snapshot?.trackID, track.id)
            XCTAssertTrue(scenery.status.contains(style.title))
        }
        XCTAssertTrue(MapFixture.requests.withLock { $0.isEmpty })
    }

    func testLegacyRealisticTileRoundTripsAsGameHigh() async throws {
        let region = MapRegion(track: try XCTUnwrap(RealTrack.premade().first))
        let library = MapLibrary(directory: directory.appendingPathComponent("tiles"))
        let id = try XCTUnwrap(region.sorted.first)
        let original = await library.bundled(id, style: .high)
        let tile = try XCTUnwrap(original)
        let file = directory.appendingPathComponent("realistic.json")
        try JSONEncoder().encode(tile).write(to: file)
        _ = try await library.install([file], in: region, style: .high)
        let records = await library.records(in: region, style: .high)
        let restored = try await library.reviewedTile(XCTUnwrap(records.first))
        XCTAssertEqual(restored.photo, tile.photo)
        XCTAssertEqual(restored.heights, tile.heights)
        XCTAssertEqual(restored.objects.count, tile.objects.count)
        XCTAssertEqual(restored.credit, tile.credit)
    }

    func testValidateWholeBatchAndCheckForChangesBeforeSharing() async throws {
        let area = MapRegion(track: try track())
        let library = MapLibrary(directory: directory.appendingPathComponent("tiles"))
        let input = directory.appendingPathComponent("private.json")
        let foreign = directory.appendingPathComponent("foreign.json")
        try mapData().write(to: input)
        try mapData(RealTileID(z: 14, x: 45, y: 90)).write(to: foreign)
        for (urls, style) in [([input, foreign], MapStyle.normal), ([input], .high), ([input, input], .normal)] {
            do {
                _ = try await library.install(urls, in: area, style: style)
                XCTFail("Wrong region, style or duplicate should fail")
            } catch MapLibraryError.mismatch {}
        }
        let before = await library.local(fixtureID, style: .normal)
        XCTAssertNil(before)
        _ = try await library.install([input], in: area, style: .normal)
        let records = await library.records(in: area, style: .normal)
        let old = try XCTUnwrap(records.first)
        let first = try await library.reviewedTile(old)
        XCTAssertEqual(first.objects.first?.points.count, 2)
        try mapData(height: 32).write(to: input)
        _ = try await library.install([input], in: area, style: .normal)
        do {
            _ = try await library.reviewedTile(old)
            XCTFail("Reviewed tile has been replaced")
        } catch MapLibraryError.changed {}
        let updated = await library.records(in: area, style: .normal)
        try await library.remove(updated)
        let after = await library.local(fixtureID, style: .normal)
        XCTAssertNil(after)
    }

    func testOfflineMapAppliesAcrossRoutesAndReversalsWithoutRequests() async throws {
        let track = try track()
        let library = MapLibrary(directory: directory.appendingPathComponent("tiles"))
        let source = RealScenerySource(library: library, community: CommunityMaps(session: session()))
        let input = directory.appendingPathComponent("local.json")
        try mapData().write(to: input)
        _ = try await library.install([input], in: MapRegion(track: track), style: .normal)
        for route in [track, try track.reversed()] {
            let scene = await source.load(track: route, distance: 0, revision: 1, online: false, server: server)
            XCTAssertEqual(scene?.trackID, route.id)
            XCTAssertEqual(scene?.mapCredits, ["Local survey"])
            XCTAssertFalse(scene?.context.vertices.isEmpty ?? true)
        }
        let absent = await source.load(track: track, distance: 0, revision: 2, online: false, style: .high, server: server)
        XCTAssertNil(absent)
        XCTAssertTrue(MapFixture.requests.withLock { $0.isEmpty })
    }

    func testAutoUsesApprovedMapsForASecondRouteButPrefersLocalEdits() async throws {
        let route = try RealTrack(name: "overlap", coordinates: [
            GeoPoint(latitude: 53.546705, longitude: 10.689697, elevation: 10),
            GeoPoint(latitude: 53.547227, longitude: 10.689697, elevation: 11)
        ])
        let region = MapRegion(track: route)
        XCTAssertEqual(region.ids, [fixtureID])
        let library = MapLibrary(directory: directory.appendingPathComponent("tiles"))
        let source = RealScenerySource(library: library, community: CommunityMaps(session: session()),
                                       stream: AtlasStream(session:session()))
        let approved = await source.load(track: route, distance: 0, revision: 1, server: server)
        XCTAssertEqual(approved?.mapCredits, ["Local survey"])
        XCTAssertEqual(approved?.partial, false)
        let input = directory.appendingPathComponent("refinement.json")
        let updated = String(decoding: try mapData(), as: UTF8.self)
            .replacingOccurrences(of: "Local survey", with: "My edits")
        try Data(updated.utf8).write(to: input)
        _ = try await library.install([input], in: MapRegion(track: try track()), style: .normal)
        let edited = await source.load(track: route, distance: 0, revision: 2, server: server)
        XCTAssertEqual(edited?.mapCredits, ["My edits"])
        XCTAssertEqual(MapFixture.requests.withLock { $0 }, ["/v1/atlas-tiles/8678/5295","/v1/maps/auto/8678/5295"])
    }

    func testDownloadsAreAnonymousBoundedByRegionAndStyle() async throws {
        let community = CommunityMaps(session: session())
        for _ in 0..<2 {
            let tile = await community.approved(fixtureID, style: nil, server: server)
            XCTAssertEqual(tile?.id, fixtureID)
        }
        XCTAssertEqual(MapFixture.requests.withLock { $0.count }, 1)
        let wrongStyle = await community.approved(fixtureID, style: .high, server: server)
        XCTAssertNil(wrongStyle)
        let wrongRegion = await CommunityMaps(session: session()).approved(
            RealTileID(z: 14, x: 8679, y: 5295), style: .normal, server: server)
        XCTAssertNil(wrongRegion)
    }

    @MainActor
    func testOnlyExplicitMemberSubmissionUsesAuthenticatedServer() async throws {
        let online = Multiplayer(session: session())
        XCTAssertNil(online.mapSubmission)
        XCTAssertEqual(online.mapServer.url, OnlineServer.defaultMaps.url)
        online.address = server.url.absoluteString
        await online.join(.login, email: "test@example.com", password: "example1", participateOnJoin: false)
        online.address = "https://other.invalid"
        XCTAssertEqual(online.mapServer.url, server.url)
        let target = try XCTUnwrap(online.mapSubmission)
        XCTAssertEqual(target.server.url, server.url)
        try await target.send(MapTile.decode(mapData()))
        XCTAssertEqual(MapFixture.requests.withLock { $0 }, ["/v1/login", "/v1/maps"])
    }

    func testEveryPremadeRouteHasOfflineTerrainAndStreetGeometry() async throws {
        let tracks = RealTrack.premade()
        XCTAssertFalse(tracks.isEmpty)
        let library = MapLibrary(directory: directory)
        let ids = tracks.reduce(into: Set<RealTileID>()) { $0.formUnion(MapRegion(track: $1).ids) }
        for id in ids {
            let tile = await library.bundled(id)
            XCTAssertEqual(tile?.id, id, "Missing or malformed tile \(id)")
            let photo = await library.bundled(id, style: .high)
            XCTAssertEqual(photo?.photo?.count, 196608)
            XCTAssertEqual(photo?.style, .high)
            XCTAssertEqual(photo?.heights, tile?.heights)
            XCTAssertLessThanOrEqual(photo?.credit.utf8.count ?? Int.max, 240)
        }
        let source = RealScenerySource(library: library, community: CommunityMaps(session: session()))
        for track in tracks {
            let scene = await source.load(track: track, distance: 0, revision: 1, online: false)
            XCTAssertEqual(scene?.partial, false)
            XCTAssertEqual(scene?.description, "Premade · Game · Normal")
            XCTAssertFalse(scene?.mapRoads.isEmpty ?? true)
            XCTAssertFalse(scene?.mapCredits.isEmpty ?? true)
        }
        XCTAssertTrue(MapFixture.requests.withLock { $0.isEmpty })
    }

    @MainActor
    func testBothBundledLooksRenderOnTheSameRoute() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Requires Metal") }
        _ = NSApplication.shared
        let track = try XCTUnwrap(RealTrack.premade().first { $0.name == "Norden Hausrunde" })
        let source = RealScenerySource(library: MapLibrary(directory: directory))
        let view = RideSceneView(frame: NSRect(x: 0, y: 0, width: 1080, height: 640))
        view.world = .real(track)
        view.cameraMode = 1
        var pictures = [Data]()
        for (index, style) in MapStyle.allCases.enumerated() {
            let scene = await source.load(track: track, distance: 1250, revision: index + 1,
                                          online: false, style: style)
            let snapshot = try XCTUnwrap(scene)
            XCTAssertTrue(snapshot.description.contains(style.title))
            view.aerialPreview = false
            view.scenery = snapshot
            view.update(distance: 1250, speed: 9, cadence: 80, grade: track.grade(at: 1250))
            let image = try XCTUnwrap(view.snapshot().tiffRepresentation)
            pictures.append(image)
            try savePreview(image, name: style.rawValue)
            view.aerialPreview = true
            let aerial = try XCTUnwrap(view.snapshot().tiffRepresentation)
            XCTAssertNotEqual(image, aerial)
            try savePreview(aerial, name: style.rawValue + "-aerial")
        }
        XCTAssertNotEqual(pictures.first, pictures.last)
        if ProcessInfo.processInfo.environment["OPENBALLERN_MAP_PREVIEWS"] != nil {
            let city = try XCTUnwrap(RealTrack.premade().first { $0.name == "Hamburg · Außenalster" })
            view.world = .real(city)
            for meters in [350, 1300, 2620, 4410, 5990, 7220] {
                let distance = Double(meters)
                let frame = await source.load(track: city, distance: distance, revision: meters, online: false)
                view.scenery = try XCTUnwrap(frame)
                view.aerialPreview = false
                view.update(distance: distance, speed: 9, cadence: 80, grade: city.grade(at: distance))
                try savePreview(XCTUnwrap(view.snapshot().tiffRepresentation), name: "hamburg-\(meters)")
            }
        }
    }

    private func savePreview(_ tiff: Data, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["OPENBALLERN_MAP_PREVIEWS"] else { return }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let png = try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
        try png.write(to: url.appendingPathComponent(name + ".png"))
    }

    @MainActor
    func testMapPanelsFitRideSetup() async throws {
        _ = NSApplication.shared
        let game = Game(previewOnly: true)
        let track = try XCTUnwrap(RealTrack.premade().first)
        game.chooseWorld(.real(track))
        game.panel = .realLife
        game.scenery.mapStyle = .game(.normal)
        let city = try XCTUnwrap(RealTrack.premade().first { $0.name == "Hamburg · Außenalster" })
        let survey = Game(previewOnly: true)
        survey.chooseWorld(.real(city))
        survey.panel = .realLife
        survey.scenery.mapStyle = .realistic
        let studio = MapStudio(track: track, online: game.online, premade: true, apply: { _ in }, style: .high)
        let personal = try RealTrack(name: "Berlin morning ride", coordinates: [
            GeoPoint(latitude: 52.516999, longitude: 13.386507, elevation: 35),
            GeoPoint(latitude: 52.51714, longitude: 13.3894, elevation: 35),
            GeoPoint(latitude: 52.51732, longitude: 13.3896, elevation: 35),
            GeoPoint(latitude: 52.51892, longitude: 13.3891, elevation: 36)
        ])
        let imported = Game(previewOnly: true)
        imported.chooseWorld(.real(personal))
        imported.panel = .realLife
        let offline = OfflineMapSheet(track: personal, store: OfflineMaps(directory: directory), preview: {})
        let photo = PhotoMapSheet(track: track, store: PhotoMapLibrary(directory: directory), apply: { _ in })
        for (name, panel, size) in [
            ("routes", AnyView(SetupPanel(game: game, devices: game.devices)), CGSize(width: 828, height: 610)),
            ("survey", AnyView(SetupPanel(game: survey, devices: survey.devices)), CGSize(width: 828, height: 610)),
            ("imports", AnyView(SetupPanel(game: imported, devices: imported.devices)), CGSize(width: 828, height: 610)),
            ("offline", AnyView(offline), CGSize(width: 528, height: 427)),
            ("studio", AnyView(studio), CGSize(width: 635, height: 553)),
            ("photo", AnyView(photo), CGSize(width: 615, height: 515))
        ] {
            let rect = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
            let host = NSHostingView(rootView: panel.preferredColorScheme(.dark))
            window.appearance = NSAppearance(named: .darkAqua)
            host.sizingOptions = []
            window.contentView = host
            defer { window.contentView = nil }
            host.frame = rect
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds: 300_000_000)
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.frame.size, size)
            let pixels = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: rect))
            host.cacheDisplay(in: rect, to: pixels)
            try savePreview(try XCTUnwrap(pixels.tiffRepresentation), name: name)
        }
    }
}
