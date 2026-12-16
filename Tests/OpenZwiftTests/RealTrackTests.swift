import CryptoKit
import Foundation
import simd
import XCTest
@testable import OpenZwift

final class RealTrackTests: XCTestCase {
    private let measured = """
    <?xml version="1.0" encoding="UTF-8"?>
    <g:gpx xmlns:g="http://www.topografix.com/GPX/1/1" xmlns:custom="urn:example">
      <g:metadata><g:name>DO_NOT_KEEP</g:name></g:metadata>
      <g:trk><g:trkseg>
        <g:trkpt lat="0" lon="0"><g:ele><![CDATA[100]]></g:ele><g:time>2023-01-02T03:04:05Z</g:time></g:trkpt>
        <g:trkpt lat="0" lon="0"><g:ele>907</g:ele></g:trkpt>
        <g:trkpt lat="0.01" lon="0"><g:ele>150</g:ele>
          <g:extensions><custom:ele>400</custom:ele><g:trkpt lat="60" lon="14"/></g:extensions>
        </g:trkpt>
      </g:trkseg></g:trk>
    </g:gpx>
    """

    private func parse(_ xml: String, name: String = "Sample") async throws -> RealTrack {
        try await RealTrack.parse(Data(xml.utf8), name: name, online: false)
    }

    func testNamespacedTrackGeometryIDAndRunout() async throws {
        let t = try await parse(measured, name: "  Test\nRoute ")
        XCTAssertEqual(t.name, "Test Route")
        XCTAssertEqual(t.id, "8c814c46eefefdaf221b7593715ad0a1")
        XCTAssertEqual(t.length, hypot(1111.95, 50), accuracy: 0.02)
        XCTAssertEqual(t.ascent, 50)
        XCTAssertEqual(t.minElevation, 100, accuracy: 0.001)
        XCTAssertEqual(t.maxElevation, 150, accuracy: 0.001)
        XCTAssertEqual(t.elevation(at: t.length * 0.5), 125, accuracy: 0.01)
        XCTAssertEqual(t.grade(at: 500), 50 / 1111.95 * 100, accuracy: 0.001)
        let point = t.coordinate(at: t.length * 0.5)
        XCTAssertEqual(point.latitude, 0.005, accuracy: 1e-8)
        XCTAssertEqual(point.longitude, 0, accuracy: 1e-8)
        XCTAssertEqual(point.elevation, 125, accuracy: 0.01)
        let halfway = t.sample(Float(t.length * 0.5))
        XCTAssertEqual(halfway.right.x, 1, accuracy: 0.001)
        XCTAssertEqual(halfway.p.z, -555.975, accuracy: 0.01)
        XCTAssertEqual(halfway.p.y, 125, accuracy: 0.01)
        XCTAssertEqual(t.coordinate(at: -40).latitude, 0, accuracy: 1e-8)
        XCTAssertEqual(t.coordinate(at: t.length + 100).latitude, 0.01, accuracy: 1e-8)
        XCTAssertGreaterThan(t.sample(-10).p.z, 9.9)
        XCTAssertLessThan(t.sample(Float(t.length) + 10).p.z, -1121)
        XCTAssertEqual(t.sample(.nan).p, t.sample(0).p)
        let copy = try await parse(measured.replacingOccurrences(of: "DO_NOT_KEEP", with: "Other"), name: "Renamed")
        XCTAssertEqual(Set([copy,t]).count, 1)
    }

    func testReverseAndAntimeridian() throws {
        let t = try RealTrack(name: "East", coordinates: [
            GeoPoint(latitude: 51, longitude: 179.99, elevation: 50),
            GeoPoint(latitude: 51, longitude: -179.99, elevation: 80)
        ])
        XCTAssertEqual(t.length, 1400, accuracy: 2)
        XCTAssertGreaterThan(t.sample(100).forward.x, 0.99)
        XCTAssertGreaterThan(t.sample(100).right.z, 0.99)
        let back = try t.reversed()
        XCTAssertNotEqual(back.id, t.id)
        XCTAssertEqual(back.ascent, 0)
        XCTAssertEqual(back.length, t.length)
        XCTAssertEqual(back.coordinate(at: 0).longitude, -179.99, accuracy: 1e-8)
        XCTAssertLessThan(back.sample(100).forward.x, -0.99)
        XCTAssertEqual(back.grade(at: 100), -t.grade(at: t.length - 100), accuracy: 1e-7)
        XCTAssertEqual(try back.reversed().id, t.id)
        for d in stride(from: 0.0, through: t.length, by: 3.25) {
            let p = back.coordinate(at: d)
            let en = back.project(latitude: p.latitude, longitude: p.longitude)
            let road = back.sample(Float(d))
            XCTAssertEqual(en.x, Double(road.p.x), accuracy: 0.001)
            XCTAssertEqual(en.y, -Double(road.p.z), accuracy: 0.001)
            XCTAssertEqual(simd_length(road.forward), 1, accuracy: 1e-6)
            XCTAssertEqual(simd_dot(road.forward, road.right), 0, accuracy: 1e-6)
        }
    }

    func testLongestSectionAndJoinedCloseRestart() async throws {
        let t = try await parse("""
        <gpx><trk>
          <trkseg><trkpt lat="40" lon="7"/><trkpt lat="40.002" lon="7"/></trkseg>
          <trkseg><trkpt lat="0" lon="0"/><trkpt lat="0" lon=".01"/></trkseg>
          <trkseg><trkpt lat="0" lon=".01001"/><trkpt lat="0" lon=".012"/></trkseg>
        </trk><trk><trkseg><trkpt lat="55" lon="4"/><trkpt lat="55" lon="4.003"/></trkseg></trk></gpx>
        """)
        XCTAssertEqual(t.length, 1334.34, accuracy: 0.05)
        XCTAssertTrue(t.elevationNote.contains("Longest"))
        XCTAssertTrue(t.elevationNote.contains("Flat"))
        XCTAssertEqual(t.coordinate(at: 0).latitude, 0, accuracy: 1e-7)
        XCTAssertEqual(t.grade(at: 300), 0)
    }

    func testRouteInterpolatedHeightAndSmoothedTurn() async throws {
        let t = try await parse("""
        <gpx><rte>
          <rtept lat="0" lon="0"><ele>-5</ele></rtept>
          <rtept lat="0.002" lon="0"/>
          <rtept lat="0.002" lon="0.002"><ele>15</ele></rtept>
        </rte></gpx>
        """)
        XCTAssertEqual(t.ascent, 20)
        XCTAssertTrue(t.elevationNote.contains("interpolated"))
        XCTAssertEqual(t.elevation(at: t.length / 2), 5, accuracy: 0.1)
        let bend = t.sample(Float(t.length / 2))
        XCTAssertGreaterThan(bend.forward.x, 0.5)
        XCTAssertLessThan(bend.forward.z, -0.5)
        var previous = t.sample(0)
        for d in stride(from: 0.5, through: t.length, by: 0.5) {
            let p = t.sample(Float(d))
            XCTAssertGreaterThan(simd_dot(previous.forward, p.forward), 0.95)
            previous = p
        }
    }

    func testNoiseAndElevationSpike() throws {
        var fixes = [GeoPoint]()
        for i in 0...200 {
            let elevation = i == 99 ? 4_000.0 : 60 + (i.isMultiple(of: 2) ? 0.5 : -0.5)
            fixes.append(GeoPoint(latitude: 42 + Double(i) * 0.00005, longitude: 8, elevation: elevation))
        }
        let t = try RealTrack(name: "", coordinates: fixes)
        XCTAssertLessThan(t.ascent, 8)
        XCTAssertLessThan(t.maxElevation, 62)
        XCTAssertEqual(t.name, "GPX route")
    }

    func testSparsePlanningFileAndSteepHairpin() async throws {
        let sparse = try await parse("""
        <gpx><trk><trkseg>
          <trkpt lat="0" lon="0"/><trkpt lat="0.07" lon="0"/>
        </trkseg></trk></gpx>
        """)
        XCTAssertEqual(sparse.length, 7783.66, accuracy: 1)
        let t = try RealTrack(name: "Hairpin", coordinates: [
            GeoPoint(latitude: 0, longitude: 0, elevation: 5_000),
            GeoPoint(latitude: 0.0001, longitude: 0, elevation: 100),
            GeoPoint(latitude: 0.001, longitude: 0, elevation: 122),
            GeoPoint(latitude: 0.0001, longitude: 0.00001, elevation: 144),
            GeoPoint(latitude: 0, longitude: 0.00001, elevation: -300)
        ])
        XCTAssertEqual(t.minElevation, 100, accuracy: 0.1)
        XCTAssertEqual(t.maxElevation, 144, accuracy: 1)
        for d in stride(from: 0.0, through: t.length, by: 0.1) {
            let s = t.sample(Float(d))
            XCTAssertEqual(simd_length(s.forward), 1, accuracy: 1e-5)
            XCTAssertEqual(simd_length(s.right), 1, accuracy: 1e-5)
            XCTAssertLessThanOrEqual(abs(t.grade(at: d)), 25.0001)
        }
    }

    func testInvalidInputAndBounds() async {
        let malformed = [
            "<gpx>", "<notgpx/>", "<gpx><wpt lat='10' lon='10'/></gpx>",
            "<!DOCTYPE gpx [<!ENTITY sample '0'>]><gpx/>",
            "<gpx><rte><rtept lon='NaN' lat='0'/><rtept lat='0' lon='1'/></rte></gpx>",
            "<gpx><rte><rtept lon='0' lat='91'/><rtept lat='0' lon='1'/></rte></gpx>",
            "<gpx><rte><rtept lon='0' lat='0'/><rtept lat='0' lon='11'/></rte></gpx>",
            "<gpx><rte><rtept lon='0' lat='0'/><rtept lat='0' lon='.00001'/></rte></gpx>",
            "<gpx>" + String(repeating: "<x>", count: 60) + String(repeating: "</x>", count: 60) + "</gpx>"
        ]
        for xml in malformed {
            do {
                _ = try await parse(xml)
                XCTFail("Accepted invalid GPX")
            } catch { XCTAssertTrue(error is RealTrackError) }
        }
        XCTAssertThrowsError(try GPXReader.read(Data(repeating: 0, count: 32 * 1024 * 1024 + 1)))
    }

    func testDEMConsentLimitsFallbackAndStableID() async throws {
        let line = try TrackLine([TrackFix(latitude: 40, longitude: 10), TrackFix(latitude: 41, longitude: 10)])
        let offline = try await line.elevations(online: false) { _ in
            XCTFail("No network request allowed")
            return []
        }
        XCTAssertTrue(offline.values.isEmpty)
        let filled = try await line.elevations(online: true) { points in
            XCTAssertLessThanOrEqual(points.count, 480)
            return points.map { ($0.latitude - 40) * 100 }
        }
        XCTAssertTrue(filled.note.contains("Copernicus"))
        let a = try line.makeTrack(name: "Online", heights: filled.values, note: filled.note)
        let b = try line.makeTrack(name: "Offline", heights: offline.values, note: offline.note)
        XCTAssertEqual(a.id, b.id)
        XCTAssertEqual(a.ascent, 100)
        XCTAssertEqual(b.ascent, 0)
        let failed = try await line.elevations(online: true) { _ in [Double.infinity] }
        XCTAssertTrue(failed.note.contains("unavailable"))
        XCTAssertTrue(failed.values.isEmpty)
        let complete = try TrackLine([TrackFix(latitude: 41, longitude: 11, height: 110),
                                      TrackFix(latitude: 41.03, longitude: 11, height: 130)])
        let real = try await complete.elevations(online: true) { _ in
            XCTFail("Already has GPX elevations")
            return []
        }
        XCTAssertEqual(real.values.count, 2)
    }

    func testSavedDirectionDistinguishesImportedNamesFromLegacyReversals() async throws {
        let imported = try await parse(measured, name: "Hill · Reverse")
        let bytes = try RealTrackStore.encodeArchive(imported)
        let stored = try RealTrackStore.decodeArchive(bytes, id: imported.id)
        XCTAssertFalse(stored.isReversed)
        XCTAssertEqual(stored.routeTitle, imported.name)
        XCTAssertEqual(try stored.reversed().routeTitle, imported.name)

        // Archives written before the switch existed only stored the title.
        let payload = try PropertyListSerialization.propertyList(from: bytes.dropLast(32), format: nil)
        var legacy = try XCTUnwrap(payload as? [String: Any])
        legacy.removeValue(forKey: "isReversed")
        var data = try PropertyListSerialization.data(fromPropertyList: legacy, format: .binary, options: 0)
        data.append(contentsOf: SHA256.hash(data: data))
        let restored = try RealTrackStore.decodeArchive(data, id: imported.id)
        XCTAssertTrue(restored.isReversed)
        XCTAssertEqual(restored.routeTitle, "Hill")
        XCTAssertEqual(try restored.reversed().name, "Hill")
    }

    func testPersistenceCorruptionAndIDValidation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = RealTrackStore(directory: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let t = try await parse(measured)
        try store.save(t)
        try store.save(t)
        let back = try t.reversed()
        try store.save(back)
        XCTAssertEqual(store.saved().count, 2)
        let restored = try XCTUnwrap(RealTrackStore(directory: root).load(id: t.id))
        XCTAssertFalse(restored.isReversed)
        let restoredReverse = try XCTUnwrap(RealTrackStore(directory: root).load(id: back.id))
        XCTAssertTrue(restoredReverse.isReversed)
        XCTAssertFalse(try restoredReverse.reversed().isReversed)
        XCTAssertEqual(restored.id, t.id)
        XCTAssertEqual(restored.name, t.name)
        XCTAssertEqual(restored.length, t.length)
        XCTAssertEqual(restored.ascent, t.ascent)
        XCTAssertEqual(restored.coordinate(at: 57.5), t.coordinate(at: 57.5))
        XCTAssertEqual(try restored.reversed().id, back.id)
        for key in ["../other", "", String(repeating: "a", count: 31), t.id.uppercased(), String(repeating: "z", count: 32)] {
            XCTAssertNil(store.load(id: key))
            XCTAssertThrowsError(try store.delete(id: key))
        }
        try store.delete(id: back.id)
        XCTAssertNil(store.load(id: back.id))
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first)
        var bytes = try Data(contentsOf: file)
        XCTAssertNil(bytes.range(of: Data("DO_NOT_KEEP".utf8)))
        XCTAssertNil(bytes.range(of: Data("2023-01-02".utf8)))
        bytes[bytes.count / 2] ^= 0x80
        try bytes.write(to: file)
        XCTAssertNil(RealTrackStore(directory: root).load(id: t.id))
        try store.delete(id: t.id)
        XCTAssertTrue(store.saved().isEmpty)
    }
}
