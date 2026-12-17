import SwiftUI
import XCTest
@testable import OpenZwift

final class FirstRideGuideTests: XCTestCase {
    @MainActor
    func testWelcomeAndSkipAreLocalToTheRider() throws {
        let game = Game(previewOnly: true)
        game.open(.welcome)
        XCTAssertFalse(FirstRidePlan.shouldOffer(in: game))
        game.close()
        XCTAssertTrue(FirstRidePlan.shouldOffer(in: game))
        let original = game.world
        FirstRidePlan.skip(in: game)
        XCTAssertFalse(FirstRidePlan.shouldOffer(in: game))
        XCTAssertEqual(game.world, original)
        XCTAssertTrue(game.preview)
        XCTAssertFalse(game.devices.scanning)
        let saved = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(game.library))
        let next = Game(previewOnly: true, previewLibrary: saved)
        next.open(.setup)
        XCTAssertFalse(FirstRidePlan.shouldOffer(in: next))
        XCTAssertTrue(next.saveRider(Rider(name: "New rider")))
        XCTAssertTrue(FirstRidePlan.shouldOffer(in: next))
    }

    @MainActor
    func testExistingRidesAndOtherScreensBypassGuide() {
        var library = Library()
        library.history = [Ride(rider: library.rider, source: .bluetooth, mode: .free, world: .azure).summary]
        let game = Game(previewOnly: true, previewLibrary: library)
        game.open(.setup)
        XCTAssertFalse(FirstRidePlan.shouldOffer(in: game))
        XCTAssertTrue(game.saveRider(Rider(name: "New rider")))
        game.open(.history)
        XCTAssertFalse(FirstRidePlan.shouldOffer(in: game))
        game.open(.setup)
        XCTAssertTrue(FirstRidePlan.shouldOffer(in: game))
    }

    @MainActor
    func testExplicitReviewAndAvailableInputRequired() {
        let game = Game(previewOnly: true)
        game.open(.setup)
        var plan = FirstRidePlan()
        XCTAssertEqual(plan.world, .dunes)
        plan.step = .ride
        XCTAssertFalse(plan.ready(in: game))
        plan.start(in: game)
        XCTAssertTrue(game.preview)
        XCTAssertNil(game.library.rider.hasSeenFirstRide)
        plan.input = .demo
        plan.step = .route
        plan.world = .fjord
        plan.start(in: game)
        XCTAssertTrue(game.preview)
        XCTAssertEqual(game.world, .azure)
        plan.step = .ride
        let trainerOnly = Game(previewOnly: true, previewDemo: false)
        plan.start(in: trainerOnly)
        XCTAssertTrue(trainerOnly.preview)
        XCTAssertFalse(plan.ready(in: trainerOnly))
        game.startFreeERG = true
        plan.start(in: game)
        XCTAssertFalse(game.preview)
        XCTAssertNil(game.panel)
        XCTAssertEqual(game.ride.mode, .free)
        XCTAssertNil(game.ride.target)
        XCTAssertEqual(game.ride.source, .demo)
        XCTAssertEqual(game.ride.world, .fjord)
        XCTAssertEqual(game.library.rider.hasSeenFirstRide, true)
        XCTAssertFalse(game.usesControl)
    }

    @MainActor
    func testGuideLayout() async throws {
        _ = NSApplication.shared
        let game = Game(previewOnly: true)
        game.open(.setup)
        for step in FirstRidePlan.Step.allCases {
            let guide = FirstRideGuide(game: game, devices: game.devices, online: game.online,
                                       plan: FirstRidePlan(step: step), dismiss: {})
            try await checkPanel(guide, name: step.title)
        }
        try await checkPanel(SetupPanel(game: game, devices: game.devices), name: "Setup")
        game.open(.worlds)
        try await checkPanel(SetupPanel(game: game, devices: game.devices), name: "Worlds")
        game.open(.training)
        try await checkPanel(SetupPanel(game: game, devices: game.devices), name: "Workouts")
        game.mode = .ramp
        try await checkPanel(SetupPanel(game: game, devices: game.devices), name: "Tests")
        game.open(.setup)
        game.source = .bluetooth
        try await checkPanel(SetupPanel(game: game, devices: game.devices), name: "Ramp")
        game.mode = .free
        let route = try RealTrack(name: "Morning loop", coordinates: [
            GeoPoint(latitude: -0.011, longitude: 0.011, elevation: 10),
            GeoPoint(latitude: -0.009, longitude: 0.011, elevation: 12)
        ])
        game.chooseRoute(route)
        game.weatherSettings.mode = .manual
        try await checkPanel(SetupPanel(game: game, devices: game.devices), name: "GPX")
        game.chooseRoute(route, turnAround: false)
        game.weatherSettings.mode = .live
        try await checkPanel(SetupPanel(game: game, devices: game.devices), name: "OneWay")
        let hamburg = try XCTUnwrap(RealTrack.cityRoutes().first)
        game.chooseRoute(hamburg)
        game.weatherSettings.mode = .manual
        try await checkPanel(SetupPanel(game: game, devices: game.devices), name: "Return")
        game.open(.realLife)
        try await checkPanel(SetupPanel(game: game, devices: game.devices), name: "ReturnRoutes")
        game.chooseRoute(try hamburg.reversed(), turnAround: false)
        game.weatherSettings.mode = .live
        try await checkPanel(SetupPanel(game: game, devices: game.devices), name: "Reverse")
        game.open(.advanced)
        try await checkPanel(SetupPanel(game: game, devices: game.devices), name: "Advanced")
        game.open(.realLife)
        try await checkPanel(SetupPanel(game: game, devices: game.devices), name: "Routes")
        let manual = RideWeatherSettings(mode: .manual, windKPH: 23, fromDegrees: 315, rainMM: 2, hour: 18)
        try await checkPanel(ManualWeatherEditor(settings: .constant(manual)).background(Paint.ink)
            .frame(width: 828, height: 610), name: "Weather")
        game.chooseRoam(RoamStart(name: "City", latitude: 53.55, longitude: 10, bearing: 0))
        try await checkPanel(SetupPanel(game: game, devices: game.devices), name: "RoamHome")
        game.open(.realLife)
        try await checkPanel(SetupPanel(game: game, devices: game.devices), name: "Roam")
    }

    @MainActor
    func testSignedInRideSetupShowsPresenceWithoutPublishingAPreview() async throws {
        _ = NSApplication.shared
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubLobby.self]
        let online = Multiplayer(session: URLSession(configuration: config))
        defer { online.reset() }
        let game = Game(previewOnly: true, previewDemo: false, previewOnline: online)
        online.address = "https://fixture.invalid"
        await online.join(.login, email: "rider@example.com", password: "pass-for-test")
        XCTAssertTrue(online.enabled)
        let panel = SetupPanel(game: game, devices: game.devices)
        game.chooseWorld(.azure)
        try await checkPanel(panel, name: "SignedInWorld")
        game.chooseRoute(try XCTUnwrap(RealTrack.cityRoutes().first))
        try await checkPanel(panel, name: "SignedInGPX")
        game.open(.advanced)
        try await checkPanel(panel, name: "Scenery")
        game.open(.online)
        try await checkPanel(panel, name: "SignedInLobby")
        XCTAssertFalse(online.shareLocation)
        XCTAssertFalse(online.riding)
        XCTAssertFalse(online.suggestMapImprovements)
        XCTAssertFalse(online.uploadNewRides)
    }

    @MainActor
    private func checkPanel(_ panel: some View, name: String) async throws {
        let rect = NSRect(x: 0, y: 0, width: 828, height: 610)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: panel.foregroundStyle(.white).preferredColorScheme(.dark).tint(Paint.orange))
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.fittingSize, rect.size, name)
        guard let directory = ProcessInfo.processInfo.environment["OPENBALLERN_SETUP_PREVIEWS"] else { return }
        try await Task.sleep(for: .milliseconds(350))
        host.layoutSubtreeIfNeeded()
        let pixels = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: rect))
        host.cacheDisplay(in: rect, to: pixels)
        let png = try XCTUnwrap(pixels.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }
}
