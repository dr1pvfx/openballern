import SwiftUI
import XCTest
@testable import OpenZwift

final class RideOptionsTests: XCTestCase {
    func testEverySetupDestinationHasHelp() {
        let pages = Panel.profilePages + Panel.settingsPages
        XCTAssertEqual(Set(pages).count, pages.count)
        XCTAssertEqual(Set(pages), [.devices, .riders, .coach, .history, .career, .speed])
        for page in Panel.allCases {
            XCTAssertFalse(page.tips.isEmpty)
            XCTAssertTrue(page.tips.allSatisfy { !$0.0.isEmpty && !$0.1.isEmpty })
        }
    }

    @MainActor
    func testWorkoutAndLocationAreIndependentUntilStart() throws {
        let game = Game(previewOnly: true)
        game.open(.setup)
        RideChoice.workouts.select(in: game)
        XCTAssertEqual(game.panel, .training)
        XCTAssertEqual(game.mode, .free)
        RideSession.workout(.endurance).select(in: game)
        XCTAssertEqual(game.panel, .setup)
        RideChoice.worlds.select(in: game)
        game.chooseWorld(.blossom)
        XCTAssertEqual(game.mode, .workout)
        RideChoice.realWorld.select(in: game)
        game.chooseRoam(RoamDraft.presets[0])
        XCTAssertEqual(game.mode, .workout)
        XCTAssertFalse(game.canStart)
        RideChoice.start.select(in: game)
        XCTAssertEqual(game.panel, .realLife)
        XCTAssertTrue(game.preview)
        let track = try XCTUnwrap(RealTrack.premade().first)
        game.chooseRoute(track)
        XCTAssertEqual(game.selected, .endurance)
        RideChoice.start.select(in: game)
        XCTAssertFalse(game.preview)
        XCTAssertEqual(game.ride.mode, .workout)
        XCTAssertEqual(game.ride.world, game.world)
        XCTAssertEqual(game.ride.world.track?.sourceRoute, track)
        RideChoice.free.select(in: game)
        XCTAssertEqual(game.mode, .workout)
    }

    @MainActor
    func testFTPTestsAndPairingReturnToTheSameSetup() {
        let game = Game(previewOnly: true, previewDemo: false)
        game.open(.setup)
        game.chooseWorld(.dunes)
        RideChoice.workouts.select(in: game)
        RideSession.ramp(.lite).select(in: game)
        XCTAssertEqual(game.rampProtocol, .lite)
        XCTAssertEqual(game.mode, .ramp)
        RideChoice.start.select(in: game)
        XCTAssertEqual(game.panel, .devices)
        XCTAssertFalse(game.usesControl)
        game.close()
        XCTAssertEqual(game.panel, .setup)
        XCTAssertEqual(game.mode, .ramp)
        RideChoice.workouts.select(in: game)
        RideSession.twenty.select(in: game)
        XCTAssertEqual(game.mode, .twenty)
        XCTAssertEqual(game.world, .dunes)
        RideChoice.free.select(in: game)
        XCTAssertEqual(game.mode, .free)
    }

    @MainActor
    func testClosingGarageReturnsToTheRideCard() {
        let game = Game(previewOnly: true)
        game.open(.setup)
        game.openCareer(.garage, showBikes: true)
        game.close()
        XCTAssertEqual(game.panel, .setup)
        game.close()
        XCTAssertNil(game.panel)
    }

    @MainActor
    func testControllerNeedsNeutralOnEntryAndReconnection() {
        let controller = NSObject()
        var pad = RoamControls.Pad(id: ObjectIdentifier(controller), name: "Test", confirm: true)
        var input = RideMenuPad()
        XCTAssertNil(input.update(pad))
        pad.confirm = false
        XCTAssertNil(input.update(pad))
        pad.stickY = -0.8
        XCTAssertEqual(input.update(pad), .down)
        XCTAssertNil(input.update(pad))
        pad.stickY = 0.1
        XCTAssertNil(input.update(pad))
        pad.confirm = true
        XCTAssertEqual(input.update(pad), .confirm)
        XCTAssertNil(input.update(pad))
        XCTAssertNil(input.update(nil))
        XCTAssertNil(input.update(pad))
        XCTAssertEqual(RideChoice.free.moving(.right).moving(.down), .realWorld)
        XCTAssertEqual(RideChoice.realWorld.moving(.down), .start)
        XCTAssertEqual(RideChoice.start.moving(.right), .start)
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
