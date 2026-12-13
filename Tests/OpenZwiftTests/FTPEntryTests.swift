import XCTest
@testable import OpenZwift

final class FTPEntryTests: XCTestCase {
    func testOnlyWholeWattsWithinProfileLimitsCanBeSaved() {
        for watts in 0...650 {
            let rider = Rider(ftp: watts)
            XCTAssertEqual(FTPValue.parse(String(watts)), rider.valid ? watts : nil)
        }
        XCTAssertEqual(FTPValue.parse("  255\n"), 255)
        for text in ["", " ", "2", "39", "601", "230 W", "-220", "+240", "2e2",
                     "250.1", "220,5", "2 30", "1_00", String(repeating: "5", count: 100)] {
            XCTAssertNil(FTPValue.parse(text), text)
        }
    }

    func testZoneStartsAgreeWithHUDForEveryAllowedFTP() {
        XCTAssertEqual(FTPValue.zoneStarts(220), [0, 121, 165, 198, 231, 264, 330])
        XCTAssertTrue(FTPValue.zoneStarts(0).isEmpty)
        XCTAssertTrue(FTPValue.zoneStarts(Int.max).isEmpty)
        for ftp in FTPValue.limits {
            let starts = FTPValue.zoneStarts(ftp)
            XCTAssertEqual(starts.count, Paint.zones.count)
            for (zone, watts) in starts.enumerated() {
                XCTAssertEqual(Paint.zone(Double(watts) / Double(ftp)), zone, "FTP \(ftp)")
                if watts > 0 {
                    XCTAssertEqual(Paint.zone(Double(watts - 1) / Double(ftp)), zone - 1, "FTP \(ftp)")
                }
            }
        }
    }

    func testRelativePowerUsesWeightRatherThanBikeSystemMass() {
        XCTAssertEqual(FTPValue.relative(260, kg: 80), "3.25 W/kg")
        XCTAssertEqual(FTPValue.relative(240, kg: 72.5), "3.31 W/kg")
    }
}
