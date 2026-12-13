import Foundation
import simd
import XCTest
@testable import OpenZwift

final class PremadeTracksTests: XCTestCase {
    func testAllPremadeRidesResolveOfflineAndKeepTheirFullProfiles() throws {
        let tracks = RealTrack.premade()
        // The two Norden Hausrunde rides used the exact same plan.
        XCTAssertEqual(tracks.map(\.name), [
            "Nikolausfahrt", "Norden Hausrunde", "Deichrundfahrt",
            "Sonntagsrunde · 50 km", "Sonntagsrunde · 100 km", "Hamburg · Außenalster"
        ])
        XCTAssertEqual(Set(tracks.map(\.id)).count, 6)
        for (track, km) in zip(tracks, [5.44, 50.32, 52.26, 50.06, 98.97, 8.31]) {
            XCTAssertEqual(track.length / 1_000, km, accuracy: 0.1, track.name)
            XCTAssertGreaterThan(track.ascent, 0)
            XCTAssertGreaterThan(track.maxElevation - track.minElevation, 4)
            XCTAssertEqual(RideWorld(rawValue: "gpx-" + track.id)?.track, track)
            let reverse = try XCTUnwrap(RealTrack.premade(id: track.reverseID))
            XCTAssertTrue(track.covers(reverse))
            XCTAssertEqual(reverse.id, track.reverseID)
            XCTAssertEqual(reverse.samples.first, track.samples.last)
            XCTAssertEqual(try track.reversed().reversed().id, track.id)
        }
    }

    func testAlsterTurnaroundUsesOneRoadHeightInBothDirections() throws {
        let url = RealResources.url("Hamburg.gpx")
        let points = try GPXReader.read(Data(contentsOf: url)).points
        let junction = points.filter { $0.latitude == 53.572128 && $0.longitude == 9.997153 }
        XCTAssertEqual(junction.count, 2)
        XCTAssertEqual(junction.first?.height, junction.last?.height)
        // The returning deck used to hide the rider just before the turn.
        let track = try XCTUnwrap(RealTrack.premade().last)
        let road = track.roadXY(at: 5990)
        let back = try XCTUnwrap(stride(from: 6005.0, through: 6160, by: 0.25).min {
            distance_squared(track.roadXY(at: $0), road) < distance_squared(track.roadXY(at: $1), road)
        })
        XCTAssertLessThan(distance(track.roadXY(at: back), road), 0.5)
        XCTAssertEqual(track.elevation(at: back), track.elevation(at: 5990), accuracy: 0.1)
    }

    func testOnlyCourseGeometryShipsInTheBundle() async throws {
        let files = ["Nikolausfahrt", "Hausrunde", "Deichrundfahrt", "Sonntagsrunde50", "Sonntagsrunde100"]
        let tracks = RealTrack.premade()
        XCTAssertEqual(tracks.count, files.count + 1)
        let sample = try await RealResources.read(RealResources.url("Hamburg.gpx"), online: false)
        XCTAssertEqual(sample, tracks.last)
        for (track, file) in zip(tracks, files) {
            let url = RealResources.url(file + ".gpx", in: "RSVE/Tracks")
            let data = try Data(contentsOf: url)
            let xml = String(decoding: data, as: UTF8.self)
            let lines = xml.split(separator: "\n")
            XCTAssertEqual(lines.prefix(3), [
                #"<?xml version="1.0" encoding="UTF-8"?>"#,
                #"<gpx version="1.1" creator="openballern" xmlns="http://www.topografix.com/GPX/1/1">"#,
                "<trk><trkseg>"
            ])
            XCTAssertEqual(lines.last, "</trkseg></trk></gpx>")
            let point = #/^<trkpt lat="[0-9.]+" lon="[0-9.]+"><ele>-?[0-9.]+<\/ele><\/trkpt>$/#
            XCTAssertTrue(lines.dropFirst(3).dropLast().allSatisfy { $0.wholeMatch(of: point) != nil })
            let parsed = try await RealTrack.parse(data, name: "GPX", online: false)
            XCTAssertEqual(parsed.elevationNote, "GPX elevation")
            XCTAssertEqual(parsed.id, track.id)
        }
    }
}
