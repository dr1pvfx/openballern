import XCTest

final class RideTests: XCTestCase {
    let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
    }

    private func tap(_ title: String) {
        let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 20), "Missing button \(title)")
        button.tap()
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testEditors() {
        tap("Garage")
        XCTAssertTrue(app.buttons["Close Garage"].waitForExistence(timeout: 10))
        capture("Garage")
        tap("Close Garage")
        if !app.buttons["Start demo"].exists { tap("Ride menu") }
        tap("Devices")
        XCTAssertTrue(app.buttons["Scan Bluetooth"].waitForExistence(timeout: 5))
        capture("Devices")
        tap("Builder")
        capture("Builder")
        tap("Riders")
        capture("Profile")
        tap("Coach")
        capture("Coach")
        tap("Multiplayer")
        capture("Online")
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
        tap("Real Life")
        XCTAssertTrue(app.buttons["Use route"].waitForExistence(timeout: 15))
        capture("RealLife")
        tap("Use route")
        tap("ERG workout")
        tap("Start demo")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Finish ride'")).firstMatch.waitForExistence(timeout: 15))
        capture("Workout")
        tap("Finish ride")
        XCTAssertTrue(app.buttons["New ride"].waitForExistence(timeout: 10))
    }
}
