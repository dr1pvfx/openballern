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
