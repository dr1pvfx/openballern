import Foundation
import ImageIO
import XCTest
@testable import OpenZwift

final class PhotoMapLibraryTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var destination: URL { root.appendingPathComponent("library") }
    private let centre = GeoPoint(latitude: 53.55, longitude: 10, elevation: 10)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    private func route(_ longitude: Double = 10) throws -> RealTrack {
        try RealTrack(name: "Private route", coordinates: [
            GeoPoint(latitude: 53.548, longitude: longitude, elevation: 10),
            GeoPoint(latitude: 53.552, longitude: longitude, elevation: 10)
        ])
    }

    private func atlas(_ type: String = "public.jpeg") throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8,
            bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0.9, green: 0.7, blue: 0.3, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let data = NSMutableData()
        let output = try XCTUnwrap(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
        CGImageDestinationAddImage(output, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(output))
        return data as Data
    }

    private func mesh(replacing word: Int? = nil, with value: UInt32 = 0) -> Data {
        var words: [UInt32] = [3, 1]
        let vertices: [Float] = [-12, -10, 0, 0, 1, 12, -10, 0, 1, 1, 0, 10, 5, 0.5, 0]
        words += vertices.map(\.bitPattern)
        words += [0, 1, 2]
        if let word { words[word] = value }
        return words.map(\.littleEndian).withUnsafeBytes { Data($0) }
    }

    private func folder(_ name: String = "Harbour", longitude: Double = 10, count: Int = 1) throws -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let origin = ["latitude": centre.latitude, "longitude": longitude, "altitude": centre.elevation]
        let manifest: [String: Any] = ["version": 1, "name": name, "credit": "Local scan · CC0",
                                       "tiles": Array(repeating: origin, count: count)]
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
        let jpeg = try atlas()
        for i in 0..<count {
            try mesh().write(to: folder.appendingPathComponent("\(i).mesh"))
            try jpeg.write(to: folder.appendingPathComponent("\(i).jpg"))
        }
        return folder
    }

    func testImportPersistsWithoutOriginalAndMatchesReverse() async throws {
        let library = PhotoMapLibrary(directory: destination)
        let track = try route(), folder = try folder()
        let jpeg = try Data(contentsOf: folder.appendingPathComponent("0.jpg"))
        let pack = try await library.install(folder, for: track)
        XCTAssertEqual(pack.name, "Harbour")
        XCTAssertEqual(pack.tileCount, 1)
        XCTAssertGreaterThan(pack.bytes, jpeg.count)
        let again = try await library.install(folder, for: track)
        XCTAssertEqual(pack, again)
        try FileManager.default.removeItem(at: folder)
        let reopened = PhotoMapLibrary(directory: destination)
        let packs = await reopened.packs(for: try track.reversed())
        XCTAssertEqual(packs, [pack])
        let unrelated = await reopened.packs(for: try route(11))
        XCTAssertTrue(unrelated.isEmpty)
        let start = await reopened.firstDistance(on: track)
        XCTAssertEqual(try XCTUnwrap(start), 214, accuracy: 3)
        let first = await reopened.nearby(centre, radius: 0)
        let tile = try XCTUnwrap(first.first)
        XCTAssertEqual(tile.packID, pack.id)
        XCTAssertEqual(tile.index, 0)
        XCTAssertEqual(tile.origin, centre)
        XCTAssertEqual(tile.credit, "Local scan · CC0")
        XCTAssertEqual(tile.indices, [0, 1, 2])
        XCTAssertEqual(tile.vertices[0].east, -12)
        XCTAssertEqual(tile.vertices[2].north, 10)
        XCTAssertEqual(tile.vertices[2].up, 5)
        XCTAssertEqual(tile.vertices[2].u, 0.5)
        XCTAssertEqual(tile.vertices[2].v, 0)
        XCTAssertEqual(tile.jpeg, jpeg)
        XCTAssertEqual(tile.distance(to: centre), 0)
        XCTAssertEqual(tile.distance(to: track.coordinate(at: 0)), 212, accuracy: 1)
        let next = await reopened.nearby(track.coordinate(at: 0))
        let reused = try XCTUnwrap(next.first)
        XCTAssertTrue(tile.vertices.withUnsafeBufferPointer { a in
            reused.vertices.withUnsafeBufferPointer { b in a.baseAddress == b.baseAddress }
        })
    }

    func testNearbyOnlyDoesNotClaimDirectCoverageOrHideOlderTile() async throws {
        let library = PhotoMapLibrary(directory: destination)
        let track = try route()
        let original = try await library.install(try folder(), for: track)
        let replacement = try await library.install(try folder("Update"), for: track)
        let adjacent = try await library.install(try folder("Nearby", longitude: 10.003), for: track)
        let page = await library.nearby(centre)
        XCTAssertEqual(page.map(\.packID), [replacement.id])
        try await library.remove(replacement)
        let fallback = await library.nearby(centre)
        XCTAssertEqual(fallback.map(\.packID), [original.id])
        try await library.remove(original)
        let nearby = await library.nearby(centre)
        XCTAssertEqual(nearby.map(\.packID), [adjacent.id])
        let nearOnly = await library.firstDistance(on: track)
        XCTAssertNil(nearOnly)
        let tooFar = await library.nearby(centre, radius: 100)
        XCTAssertTrue(tooFar.isEmpty)
        do {
            try await library.remove(original)
            XCTFail("Already removed")
        } catch PhotoMapError.file {}
        let remaining = await library.packs(for: track)
        XCTAssertEqual(remaining, [adjacent])
    }

    func testPageBudgetAndOrdering() async throws {
        let library = PhotoMapLibrary(directory: destination)
        try await library.install(try folder(count: 34), for: try route())
        let page = await library.nearby(centre)
        XCTAssertEqual(page.map(\.index), Array(0..<32))
    }

    func testCoverageCrossesTheAntimeridian() async throws {
        let library = PhotoMapLibrary(directory: destination)
        let track = try route(-179.99995)
        let source = try folder(longitude: 179.99995)
        try await library.install(source, for: track)
        let start = await library.firstDistance(on: track)
        XCTAssertEqual(try XCTUnwrap(start), 214, accuracy: 3)
        let page = await library.nearby(track.coordinate(at: track.length / 2), radius: 0)
        XCTAssertEqual(page.count, 1)
    }

    func testCancelledImportDoesNotReplaceInstalledMap() async throws {
        let library = PhotoMapLibrary(directory: destination)
        let track = try route()
        let existing = try await library.install(try folder(), for: track)
        let update = try folder("New")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await library.install(update, for: track)
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled import")
        } catch is CancellationError {}
        let packs = await library.packs(for: track)
        XCTAssertEqual(packs, [existing])
    }

    func testInvalidFilesAbortWholeImportAndLeaveInputsAlone() async throws {
        let library = PhotoMapLibrary(directory: destination)
        let track = try route(), source = try folder(count: 2)
        let second = source.appendingPathComponent("1.mesh")
        for bad in [
            mesh(replacing: 0, with: .max), mesh(replacing: 1, with: 500_001),
            mesh(replacing: 3, with: Float.nan.bitPattern), mesh(replacing: 2, with: Float(601).bitPattern),
            mesh(replacing: 5, with: Float(-0.1).bitPattern), mesh(replacing: 19, with: 99),
            mesh(replacing: 19, with: 0), mesh().dropLast()
        ] {
            try bad.write(to: second)
            do {
                try await library.install(source, for: track)
                XCTFail("Invalid geometry")
            } catch PhotoMapError.geometry {}
        }
        try FileManager.default.removeItem(at: second)
        let first = source.appendingPathComponent("0.mesh")
        try FileManager.default.createSymbolicLink(at: second, withDestinationURL: first)
        do {
            try await library.install(source, for: track)
            XCTFail("Symlink")
        } catch PhotoMapError.file {}
        XCTAssertEqual(try Data(contentsOf: first), mesh())
        try FileManager.default.removeItem(at: second)
        try mesh().write(to: second)
        try atlas("public.png").write(to: source.appendingPathComponent("1.jpg"))
        do {
            try await library.install(source, for: track)
            XCTFail("Renamed PNG")
        } catch PhotoMapError.texture {}
        do {
            try await library.install(try folder("Name\ncredit"), for: track)
            XCTFail("Multiline metadata")
        } catch PhotoMapError.manifest {}
        do {
            try await library.install(try folder(longitude: 11), for: track)
            XCTFail("Wrong region")
        } catch PhotoMapError.route {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
    }

    func testDamagedPayloadAndIndexDoNotReachRenderer() async throws {
        let library = PhotoMapLibrary(directory: destination)
        let track = try route()
        let source = try folder()
        let pack = try await library.install(source, for: track)
        let file = destination.appendingPathComponent(pack.id.uuidString + ".photomap")
        var data = try Data(contentsOf: file)
        data[8] ^= 1
        try data.write(to: file)
        let page = await library.nearby(centre)
        XCTAssertTrue(page.isEmpty)
        let repaired = try await library.install(source, for: track)
        XCTAssertEqual(pack, repaired)
        let restored = await library.nearby(centre)
        XCTAssertEqual(restored.map(\.packID), [pack.id])
        data[data.count-8] ^= 1
        try data.write(to: file)
        let other = PhotoMapLibrary(directory: destination)
        let visible = await other.packs(for: track)
        XCTAssertTrue(visible.isEmpty)
    }
}
