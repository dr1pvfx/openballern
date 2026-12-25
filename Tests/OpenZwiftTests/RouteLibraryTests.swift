import Foundation
import XCTest
@testable import OpenZwift

final class RouteLibraryTests: XCTestCase {
    private func local(_ name: String, latitude: Double = 51) throws -> RealTrack {
        try RealTrack(name: name, coordinates: [
            GeoPoint(latitude: latitude, longitude: 1, elevation: 3),
            GeoPoint(latitude: latitude + 0.01, longitude: 1, elevation: 9)
        ])
    }

    private func remote(_ track: RealTrack, slug: String, legacy: Bool = false) -> AtlasStream.Route {
        let footprint = [0, track.length].map { distance in
            let point = RealTileID.position(track.coordinate(at: distance), zoom: 14)
            return [Int(point.x), Int(point.y)]
        }
        return AtlasStream.Route(id: slug, name: track.name, country: "France", metres: Int(track.length),
                                 trackID: legacy ? nil : track.id, cells: footprint)
    }

    func testDirectionSwitchReusesOriginalAndKeepsReturnLegIndependent() throws {
        let original = try local(String(repeating: "A", count: 77))
        let reverse = try original.reversed()
        let catalog = RouteCatalog(saved: [reverse, original], classics: [remote(original, slug: "col")])
        XCTAssertTrue(reverse.isReversed)
        XCTAssertTrue(reverse.rideRoute().isReversed)
        XCTAssertTrue(catalog.storedDirection(true, of: original.rideRoute()) === reverse)
        XCTAssertTrue(catalog.storedDirection(true, of: reverse.rideRoute()) === reverse)
        XCTAssertTrue(catalog.storedDirection(false, of: reverse) === original)
        XCTAssertEqual(catalog.sections.flatMap(\.entries).count, 1)
        let bundled = try XCTUnwrap(RealTrack.rsveRoutes().first)
        let library = RouteCatalog(rsve: [bundled])
        XCTAssertNil(library.storedDirection(true, of: bundled))
        XCTAssertTrue(try library.storedDirection(false, of: bundled.reversed()) === bundled)
    }

    func testOverviewMarkersDescribeWhereTheRideActuallyEnds() throws {
        let track = try local("Pass")
        let oneWay = RouteMarker.stops(for: track)
        XCTAssertEqual(oneWay.map(\.marker), [.start, .finish])
        XCTAssertEqual(oneWay.map(\.distance), [0, track.length])
        let reversed = try track.reversed()
        let back = RouteMarker.stops(for: reversed.rideRoute())
        XCTAssertEqual(back.map(\.marker), [.shared, .turn])
        XCTAssertEqual(back.map(\.distance), [0, reversed.length])
        let loop = try RealTrack(name: "Loop", coordinates: [
            .init(latitude: 51, longitude: 8, elevation: 10),
            .init(latitude: 51.001, longitude: 8, elevation: 10),
            .init(latitude: 51, longitude: 8.002, elevation: 10),
            .init(latitude: 51, longitude: 8, elevation: 10)
        ])
        XCTAssertEqual(RouteMarker.stops(for: loop).map(\.marker), [.shared])
        XCTAssertEqual(try RouteMarker.stops(for: loop.reversed()).map(\.marker), [.shared])
        XCTAssertTrue(try RouteMarker.stops(for: RealTrack(roam: RoamDraft.presets[0])).isEmpty)
    }

    func testBundledCoursesAndTheirSavedCopiesOnlyAppearOnceOffline() throws {
        let city = RealTrack.cityRoutes(), club = RealTrack.rsveRoutes()
        let imported = try local("Ride")
        let sameFile = try local("Another name")
        let catalog = RouteCatalog(cities: city, rsve: club,
                                   saved: try [XCTUnwrap(club.first).reversed(), XCTUnwrap(city.first),
                                               imported, imported.reversed(), imported.rideRoute(), sameFile])
        let groups = catalog.sections
        XCTAssertEqual(groups.map(\.id), ["Atlas classics", "RSVE", "Saved"])
        XCTAssertEqual(groups.map { $0.entries.count }, [1, 5, 1])
        XCTAssertEqual(catalog.first, city.first)
        XCTAssertEqual(groups.last?.entries.first?.id, RouteCatalog.key(imported))
        XCTAssertEqual(Set(groups.flatMap(\.entries).map(\.id)).count, 7)
    }

    func testAtlasShowsDownloadsAlongsideLocalRoutesWithNoRepeatedGeometry() throws {
        let club = try local("Club")
        let climb = try local("Col", latitude: 46)
        let renamed = try local("My copy", latitude: 46)
        let sameTitle = try local("Col", latitude: 45)
        let classic = try local("Pass", latitude: 44)
        let catalog = RouteCatalog(rsve: [club], saved: [renamed, sameTitle], classics: [
            remote(try club.reversed(), slug: "club"), remote(climb, slug: "col"),
            remote(try climb.reversed(), slug: "col-reverse"), remote(classic, slug: "pass"),
            remote(classic, slug: "same-pass")
        ])
        let groups = catalog.sections
        XCTAssertEqual(groups.map(\.id), ["Atlas classics", "Saved"])
        XCTAssertEqual(groups.map { $0.entries.count }, [3, 1])
        XCTAssertEqual(groups.first?.entries.map(\.id), [RouteCatalog.key(club), RouteCatalog.key(renamed), "atlas/pass"])
        XCTAssertEqual(groups.last?.entries.map(\.id), [RouteCatalog.key(sameTitle)])
    }

    func testStagedAtlasClassics() async throws {
        guard let address = ProcessInfo.processInfo.environment["OPENBALLERN_TEST_CLASSICS_SERVER"],
              let server = OnlineServer(address), server.url.host == "127.0.0.1" else {
            throw XCTSkip("Requires a loopback server with the 28-course Atlas collection")
        }
        let stream = AtlasStream()
        let routes = try await stream.routes(server: server)
        XCTAssertEqual(routes.count, 28)
        var catalog = RouteCatalog(cities: RealTrack.cityRoutes(), rsve: RealTrack.rsveRoutes(), classics: routes)
        let expected = routes.count + catalog.cities.count
        XCTAssertEqual(catalog.sections.first?.entries.count, expected)
        for route in routes {
            let track = try await stream.track(route, server: server)
            XCTAssertEqual(track.id, route.trackID, route.id)
            XCTAssertEqual(catalog.bundled(track), route.id == "deichrundfahrt", route.id)
            if ["laguna-seca", "al-qudra"].contains(route.id) { XCTAssertTrue(track.isLoop, route.id) }
            catalog.saved.append(track)
        }
        let featured = try XCTUnwrap(catalog.sections.first)
        XCTAssertEqual(featured.entries.count, expected)
        XCTAssertEqual(Set(featured.entries.map(\.id)).count, expected)
        XCTAssertFalse(catalog.sections.contains { $0.id == "Saved" })
    }

    func testLegacyCatalogChecksTitleDistanceAndFootprintBeforeGrouping() throws {
        let track = try local("Col")
        let namesake = try local(track.name, latitude: 46)
        let old = remote(track, slug: "col", legacy: true)
        var catalog = RouteCatalog(saved: [namesake], classics: [old])
        XCTAssertEqual(catalog.sections.flatMap(\.entries).count, 2)
        catalog.saved.append(try track.reversed())
        XCTAssertEqual(catalog.sections.flatMap(\.entries).map(\.id), [RouteCatalog.key(track), RouteCatalog.key(namesake)])
        let data = Data(#"[{"id":"old","name":"Route","country":"FR","metres":500}]"#.utf8)
        XCTAssertNil(try JSONDecoder().decode([AtlasStream.Route].self, from: data).first?.trackID)
    }
}
