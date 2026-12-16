import SwiftUI
import XCTest
@testable import OpenZwift

final class RideOptionsTests: XCTestCase {
    func testEverySetupDestinationHasHelp() {
        let pages = Panel.setupTabs + Panel.moreTabs
        XCTAssertEqual(Set(pages).count, pages.count)
        XCTAssertEqual(Set(pages), [.setup, .devices, .riders, .workouts, .coach, .history, .friends, .speed])
        for page in Panel.allCases {
            XCTAssertFalse(page.tips.isEmpty)
            XCTAssertTrue(page.tips.allSatisfy { !$0.0.isEmpty && !$0.1.isEmpty })
        }
    }

    @MainActor
    func testOfflineManualWeatherAppliesAtStartAndClearsIndependently() throws {
        let game = Game(previewOnly: true)
        let track = try RealTrack(name: "Morning ride", coordinates: [
            GeoPoint(latitude: -0.011, longitude: 0.011, elevation: 10),
            GeoPoint(latitude: -0.009, longitude: 0.011, elevation: 12)
        ])
        game.chooseRoute(track)
        game.weatherSettings = RideWeatherSettings(mode: .manual, windKPH: 18, fromDegrees: 90, rainMM: 5, hour: 21)
        game.chooseRoute(track, turnAround: false)
        XCTAssertFalse(game.liveEarth)
        game.start()
        XCTAssertEqual(game.ride.weather?.manualHour, 21)
        XCTAssertEqual(game.ride.weather?.wind, 5)
        XCTAssertNotNil(game.visiblePrecipitation)
        XCTAssertNil(game.conditions.current)
        game.liveEarth = true
        game.weatherSettings.mode = .off
        XCTAssertTrue(game.liveEarth)
        XCTAssertNil(game.ride.weather)
        XCTAssertNil(game.visiblePrecipitation)
    }

    @MainActor
    func testWeatherConsentResetsWithProfileAndRoute() throws {
        let game = Game(previewOnly: true)
        let track = try XCTUnwrap(RealTrack.premade().first)
        game.chooseRoute(track)
        game.liveEarth = true
        game.weatherSettings.mode = .live
        XCTAssertTrue(game.saveRider(Rider(name: "Other rider")))
        XCTAssertEqual(game.weatherSettings.mode, .off)
        XCTAssertFalse(game.liveEarth)
        game.chooseRoute(track)
        game.weatherSettings.mode = .manual
        game.chooseWorld(.azure)
        XCTAssertNil(game.ride.weather)
        XCTAssertEqual(game.weatherSettings.mode, .off)
    }

    func testManualWindRainAndLighting() throws {
        var settings = RideWeatherSettings()
        XCTAssertEqual(settings.mode, .off)
        XCTAssertNil(settings.manual)
        settings.mode = .manual
        settings.windKPH = 36
        settings.fromDegrees = 90
        settings.hour = 22
        let dry = try XCTUnwrap(settings.manual)
        XCTAssertEqual(dry.components(heading: .pi / 2).head, 10, accuracy: 0.001)
        XCTAssertEqual(dry.components(heading: -.pi / 2).head, -10, accuracy: 0.001)
        XCTAssertEqual(dry.compass, "E")
        XCTAssertFalse(dry.daylight)
        XCTAssertEqual(dry.manualHour, 22)
        XCTAssertEqual(dry.precipitationIntensity, 0)
        settings.rainMM = 3
        settings.hour = 8
        let wet = try XCTUnwrap(settings.manual)
        XCTAssertTrue(wet.daylight)
        XCTAssertEqual(wet.millimetersPerHour, 3)
        XCTAssertEqual(wet.precipitationIntensity, 0.5, accuracy: 0.001)
        XCTAssertGreaterThan(wet.wetRollingResistance, dry.wetRollingResistance)
        settings.mode = .live
        XCTAssertNil(settings.manual)
    }
}
