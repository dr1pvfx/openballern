import XCTest

final class RideTests: XCTestCase {
    let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        if app.buttons["Continue offline"].waitForExistence(timeout: 10) {
            tap("Continue offline")
            #if DEBUG
            XCTAssertTrue(app.buttons["Start demo"].waitForExistence(timeout: 10))
            #else
            XCTAssertTrue(app.buttons["Pair trainer"].waitForExistence(timeout: 10))
            #endif
        }
    }

    private func tap(_ title: String) {
        let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 20), "Missing button \(title)")
        button.tap()
    }

    private func capture(_ name: String) {
        // The application snapshot can crop landscape windows to a square.
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testRouteDirectionAndWeather() {
        tap("Real world")
        let reverse = app.switches["Reverse"].firstMatch
        XCTAssertTrue(reverse.waitForExistence(timeout: 10))
        func toggleReverse() {
            // The accessibility frame includes the label. Tap the switch itself.
            reverse.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.5)).tap()
        }
        func waitForDirection(_ value: String) {
            let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: reverse)
            wait(for: [matches], timeout: 10)
        }
        let original = reverse.value as? String ?? ""
        XCTAssertTrue(original == "0" || original == "1")
        let changed = original == "0" ? "1" : "0"
        toggleReverse()
        waitForDirection(changed)
        capture("Direction")
        tap("Use route")
        XCTAssertTrue(app.buttons["Manual"].waitForExistence(timeout: 5))
        tap("Real world")
        waitForDirection(changed)
        toggleReverse()
        waitForDirection(original)
        tap("Use route")
        tap("Manual")
        tap("Done")
        XCTAssertTrue(app.buttons["Edit manual weather"].waitForExistence(timeout: 5))
        capture("RideWeather")
        tap("Advanced options")
        XCTAssertTrue(app.buttons["Edit manual weather"].waitForExistence(timeout: 5))
        app.buttons["Off"].tap()
        tap("Ride setup")
        XCTAssertTrue(app.buttons["Off"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Off"].isSelected)
        XCTAssertFalse(app.buttons["Edit manual weather"].exists)
    }

    #if !DEBUG
    func testProductionSetupRequiresTrainer() {
        tap("Worlds")
        tap("Azure Coast")
        XCTAssertTrue(app.buttons["Pair trainer"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Start demo"].exists)
        XCTAssertFalse(app.buttons["Back to demo"].exists)
        capture("TrainerOnly")
        tap("Pair trainer")
        XCTAssertTrue(app.buttons["Scan Bluetooth"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Demo"].exists)
        tap("Ride setup")
        tap("Settings")
        let guide = app.buttons["First ride"]
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
        guide.tap()
        XCTAssertTrue(app.buttons["Browse routes"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Try with simulated power"].exists)
        tap("Browse routes")
        tap("Review ride")
        XCTAssertTrue(app.buttons["Pair trainer"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Start demo"].exists)
    }
    #else
    func testEditors() {
        tap("Garage")
        XCTAssertTrue(app.buttons["Close Garage"].waitForExistence(timeout: 10))
        capture("Garage")
        tap("Close Garage")
        XCTAssertTrue(app.buttons["Start demo"].waitForExistence(timeout: 5))
        capture("RideHome")
        tap("Settings")
        tap("Devices")
        XCTAssertTrue(app.buttons["Scan Bluetooth"].waitForExistence(timeout: 5))
        capture("Devices")
        tap("Ride setup")
        tap("ERG workout")
        tap("Builder")
        capture("Builder")
        tap("Profile")
        tap("Riders")
        capture("Profile")
        tap("Settings")
        tap("Coach")
        capture("Coach")
        tap("Multiplayer")
        capture("Online")
    }

    func testFirstRideGuide() {
        tap("Worlds")
        tap("Azure Coast")
        tap("Settings")
        tap("First ride")
        XCTAssertTrue(app.buttons["Scan Bluetooth"].waitForExistence(timeout: 5))
        tap("Try with simulated power")
        tap("Suncrest Dunes")
        tap("Review ride")
        tap("Back")
        tap("Review ride")
        tap("Start demo")
        tap("Finish ride")
        XCTAssertTrue(app.buttons["New ride"].waitForExistence(timeout: 10))
    }

    func testFTPTestKeepsLocationAndCanReturnToFreeRide() {
        tap("Worlds")
        tap("Glacier Fjord")
        tap("ERG workout")
        tap("FTP tests")
        tap("Ramp test · Lite")
        XCTAssertTrue(app.staticTexts["Glacier Fjord"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Ramp test · Lite"].exists)
        tap("Advanced options")
        tap("Ride setup")
        tap("Free ride")
        XCTAssertFalse(app.staticTexts["Ramp test · Lite"].exists)
        XCTAssertTrue(app.staticTexts["Glacier Fjord"].exists)
    }

    func testBikeComputerAndCompactHistory() {
        tap("Settings")
        tap("Bike computer")
        tap("Page 1,")
        tap("Reset page")
        tap("split, 2 fields")
        tap("Left field")
        tap("5 min power")
        tap("Save pages")
        tap("Start demo")
        tap("Edit bike computer pages")
        let field = app.buttons["Left field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "5 min power")
        capture("ComputerEditor")
        tap("Reset page")
        tap("Save pages")
        tap("Ride history graph")
        tap("Compact graph under live power")
        capture("CompactHistory")
        tap("Expand ride graph")
        tap("Hide ride graph")
        tap("Finish ride")
        tap("New ride")
    }

    func testDemoRide() {
        XCTAssertTrue(app.buttons["Start demo"].waitForExistence(timeout: 30))
        capture("Setup")
        tap("Worlds")
        capture("Worlds")
        tap("Glacier Fjord")
        tap("Start demo")
        tap("Harder")
        tap("Change camera")
        tap("Free ride ERG")
        capture("Ride")
        tap("Pause or resume")
        XCTAssertTrue(app.staticTexts["Ride paused"].waitForExistence(timeout: 5))
        tap("Resume")
        tap("Finish ride")
        XCTAssertTrue(app.buttons["New ride"].waitForExistence(timeout: 10))
        capture("Summary")
        tap("New ride")
        XCTAssertTrue(app.buttons["Start demo"].waitForExistence(timeout: 10))
    }

    func testOfflineRouteAndWorkout() {
        tap("Real world")
        XCTAssertTrue(app.buttons["Use route"].waitForExistence(timeout: 15))
        capture("RealLife")
        tap("Use route")
        tap("ERG workout")
        tap("Steady endurance")
        tap("Start demo")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Finish ride'")).firstMatch.waitForExistence(timeout: 15))
        capture("Workout")
        tap("Finish ride")
        XCTAssertTrue(app.buttons["New ride"].waitForExistence(timeout: 10))
    }
    #endif
}
