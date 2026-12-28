import XCTest
@testable import OpenZwift

final class RideActionsTests: XCTestCase {
    @MainActor
    private func configured(_ bindings: [String: RideAction]) -> Game {
        let game = Game(previewOnly: true)
        game.showPreviewRide(Ride(rider: Rider(), source: .bluetooth, mode: .free))
        var hud = game.hudSettings.hud
        hud.bindings = bindings
        XCTAssertTrue(game.hudSettings.saveHUD(hud))
        return game
    }

    func testEveryActionAndInputIsSelectable() {
        XCTAssertEqual(Set(RideAction.titles.keys), Set(RideAction.allCases))
        for button in RideButton.allCases {
            XCTAssertEqual(RideControl.inputs[button.rawValue], button.label)
        }
        XCTAssertEqual(RideControl.key("\u{f702}"), "left")
        XCTAssertEqual(RideControl.key("F"), "f")
        XCTAssertEqual(RideControl.key(" "), "space")
        XCTAssertEqual(RideControl.key("="), "plus")
        XCTAssertNil(RideControl.key("\u{1b}"))
        XCTAssertNil(RideControl.inputs["key.escape"])
        XCTAssertNotNil(RideControl.inputs["shift.9"])
    }

    @MainActor
    func testShortcutHintsFollowRemappingAndDisable() async {
        let settings = configured(["key.f": .graph, "shift.z": .finish, "key.c": .disabled, "padA": .camera]).hudSettings
        XCTAssertEqual(settings.hint("Finish ride", .finish, "key.f"), "Finish ride  ·  ⇧Z")
        XCTAssertEqual(settings.hint("Camera", .camera, "key.c"), "Camera")
        XCTAssertEqual(settings.shortcut(.graph, fallback: "shift.g"), "⇧G")
        XCTAssertEqual(settings.shortcut(.graph, fallback: nil), "F")
    }

    @MainActor
    func testReleasingShiftBeforeMappedArrowDoesNotShiftGears() async {
        let game = configured(["shift.up": .stats])
        XCTAssertTrue(game.handleRideKey("\u{f700}", shift: true, repeating: false, code: 126))
        XCTAssertTrue(game.hudSettings.showStats)
        XCTAssertTrue(game.handleRideKey("\u{f700}", shift: false, repeating: true, code: 126))
        XCTAssertTrue(game.hudSettings.showStats)
        XCTAssertFalse(game.handleRideKey("\u{f700}", shift: false, repeating: false, code: 126))
    }

    @MainActor
    func testClickPadAndKeysShareTheSameActions() async {
        let game = configured(["clickPlus": .nextPage, "padA": .nextPage, "shift.g": .nextPage,
                               "key.f": .previousPage, "key.1": .page1, "key.4": .page4, "key.c": .disabled])
        let settings = game.hudSettings
        let gear = game.ride.gear
        XCTAssertTrue(game.devices.onRideButton?(.clickPlus) == true)
        XCTAssertEqual(settings.page, .averages)
        XCTAssertTrue(game.handleRideButton(.padA))
        XCTAssertEqual(settings.page, .fiveMinutes)
        XCTAssertFalse(game.handleRideKey("g", shift: false, repeating: false))
        XCTAssertTrue(game.handleRideKey("G", shift: true, repeating: false))
        XCTAssertEqual(settings.page, .heart)
        XCTAssertTrue(game.handleRideKey("f", shift: false, repeating: true))
        XCTAssertEqual(settings.page, .heart)
        XCTAssertTrue(game.handleRideKey("f", shift: false, repeating: false))
        XCTAssertEqual(settings.page, .fiveMinutes)
        XCTAssertNil(game.result)
        XCTAssertTrue(game.handleRideKey("1", shift: false, repeating: false))
        XCTAssertEqual(settings.page, .averages)
        XCTAssertTrue(game.handleRideKey("4", shift: false, repeating: false))
        XCTAssertEqual(settings.page, .power)
        XCTAssertTrue(game.handleRideButton(.clickPlus))
        XCTAssertEqual(settings.page, .rider)
        XCTAssertFalse(game.handleRideButton(.clickMinus))
        XCTAssertTrue(game.handleRideKey("c", shift: false, repeating: false))
        XCTAssertEqual(game.camera, 0)
        XCTAssertEqual(game.ride.gear, gear)
    }

    @MainActor
    func testMenusFocusAndSheetCannotDispatchMappedRideControls() async {
        let game = configured(["clickPlus": .harder, "clickMinus": .pause, "padY": .editLeft, "key.2": .camera])
        let gear = game.ride.gear
        XCTAssertTrue(game.handleRideButton(.padY))
        XCTAssertEqual(game.computerEditor?.section, .topLeft)
        XCTAssertTrue(game.handleRideButton(.clickPlus))
        game.devices.onShift?(1)
        XCTAssertEqual(game.ride.gear, gear)
        XCTAssertTrue(game.handleRideKey("2", shift: false, repeating: false))
        XCTAssertEqual(game.camera, 0)
        game.computerEditor = nil
        game.roamControls.focused = false
        XCTAssertTrue(game.handleRideButton(.clickPlus))
        XCTAssertEqual(game.ride.gear, gear)
        game.roamControls.focused = true
        game.open(.devices)
        XCTAssertTrue(game.handleRideButton(.clickMinus))
        XCTAssertFalse(game.paused)
        XCTAssertEqual(game.clickStatus, "Click −  Pause / resume")
        game.panel = nil
        game.desktopActive = true
        XCTAssertTrue(game.handleRideButton(.clickMinus))
        XCTAssertFalse(game.paused)
        game.desktopActive = false
        XCTAssertTrue(game.handleRideButton(.clickMinus))
        XCTAssertTrue(game.paused)
        XCTAssertTrue(game.handleRideButton(.clickPlus))
        XCTAssertEqual(game.ride.gear, gear)
        XCTAssertTrue(game.handleRideButton(.clickMinus))
        XCTAssertFalse(game.paused)
        XCTAssertTrue(game.handleRideButton(.clickPlus))
        XCTAssertEqual(game.ride.gear, gear + 1)
    }

    @MainActor
    func testTransparencyRideActionsClampAndKeepBindings() async {
        let game = configured(["padB": .increaseTransparency, "clickMinus": .decreaseTransparency,
                               "key.t": .editTransparency])
        let settings = game.hudSettings
        let original = settings.hud
        XCTAssertTrue(game.handleRideButton(.padB))
        XCTAssertEqual(settings.hud.transparency, 46)
        XCTAssertTrue(game.handleRideButton(.clickMinus))
        XCTAssertEqual(settings.hud, original)
        for _ in 0..<12 { XCTAssertTrue(game.handleRideButton(.clickMinus)) }
        XCTAssertEqual(settings.hud.transparency, 0)
        for _ in 0..<12 { XCTAssertTrue(game.handleRideButton(.padB)) }
        XCTAssertEqual(settings.hud.transparency, 100)
        XCTAssertEqual(settings.hud.bindings, original.bindings)
        XCTAssertTrue(game.handleRideKey("t", shift: false, repeating: false))
        XCTAssertEqual(game.computerEditor?.section, .transparency)
        XCTAssertTrue(game.handleRideButton(.clickMinus))
        XCTAssertEqual(settings.hud.transparency, 100)
    }

    @MainActor
    func testGraphControlsPreservePanelPreferencesAndTurnOnHUD() async {
        let game = configured(["padB": .compactGraph, "padX": .expandGraph, "padUp": .nextRange,
                               "clickRight": .stats, "key.t": .cadenceTrace, "key.h": .hideGraph])
        let settings = game.hudSettings
        game.minimal = true
        XCTAssertTrue(game.handleRideButton(.padB))
        XCTAssertFalse(game.minimal)
        XCTAssertTrue(settings.compactGraph)
        XCTAssertFalse(settings.showGraph)
        XCTAssertTrue(game.handleRideButton(.padUp))
        XCTAssertEqual(settings.graphRange, .five)
        XCTAssertTrue(game.handleRideButton(.clickRight))
        XCTAssertTrue(settings.showStats)
        XCTAssertTrue(game.handleRideButton(.padX))
        XCTAssertTrue(settings.showGraph)
        XCTAssertTrue(game.handleRideKey("t", shift: false, repeating: false))
        XCTAssertTrue(settings.graphCadence)
        XCTAssertTrue(game.handleRideKey("h", shift: false, repeating: false))
        XCTAssertFalse(settings.compactGraph)
        XCTAssertFalse(settings.showGraph)
        XCTAssertTrue(settings.showStats)
    }
}
