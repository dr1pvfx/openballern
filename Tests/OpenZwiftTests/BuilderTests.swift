import XCTest
@testable import OpenZwift

final class BuilderTests: XCTestCase {
    func testRepeatingPreservesOrderUnitsAndUniqueIdentities() {
        let template = [Interval("Warm", 60, 50), Interval("Effort", 30, 275, absolute: true),
                        Interval("Rest", 90, 45), Interval("Cool", 45, 50)]
        var blocks = template
        let set = IntervalSet(first: 2, last: 3, copies: 2)
        XCTAssertTrue(set.insert(in: &blocks))
        XCTAssertEqual(blocks.map(\.name), ["Warm", "Effort", "Rest", "Effort", "Rest", "Effort", "Rest", "Cool"])
        XCTAssertEqual(blocks[5].watts(ftp: 200), 275)
        XCTAssertEqual(blocks[6].watts(ftp: 200), 90)
        XCTAssertEqual(blocks[5].seconds, 30)
        XCTAssertEqual(Set(blocks.map(\.id)).count, 8)
        XCTAssertEqual(blocks.prefix(3), template.prefix(3))
        XCTAssertEqual(blocks.last, template.last)
        blocks[3].percent = 400
        XCTAssertEqual(blocks[1].percent, 275)
    }

    func testRepeatBoundaryIsAtomic() {
        var blocks = [Interval("Work", 30, 100), Interval("Rest", 30, 55)]
        let original = blocks
        for invalid in [IntervalSet(first: 0, last: 1), IntervalSet(first: 2, last: 1),
                        IntervalSet(first: 1, last: 3), IntervalSet(first: 1, last: 2, copies: 0),
                        IntervalSet(first: 1, last: 2, copies: 50), IntervalSet(first: 1, last: 2, copies: Int.max)] {
            XCTAssertFalse(invalid.insert(in: &blocks))
            XCTAssertEqual(blocks, original)
        }
        XCTAssertTrue(IntervalSet(first: 1, last: 2, copies: 49).insert(in: &blocks))
        XCTAssertEqual(blocks.count, 100)
        XCTAssertEqual(Set(blocks.map(\.id)).count, 100)
        XCTAssertFalse(IntervalSet(first: 100, last: 100).insert(in: &blocks))
        XCTAssertEqual(blocks.count, 100)
    }

    func testGraphEditsRespectUnitsAndLimits() {
        let watts = Interval("Watts", 60, 150, absolute: true)
        let relative = Interval("FTP", 60, 75)
        XCTAssertEqual(watts.adjustedTarget(by: 20, ftp: 200), 170)
        XCTAssertEqual(relative.adjustedTarget(by: 20, ftp: 200), 85)
        XCTAssertEqual(relative.adjustedTarget(by: -20, ftp: 400), 70)
        XCTAssertEqual(watts.adjustedTarget(by: -999, ftp: 200), 30)
        XCTAssertEqual(watts.adjustedTarget(by: 999, ftp: 200), 800)
        XCTAssertEqual(relative.adjustedTarget(by: -999, ftp: 200), 20)
        XCTAssertEqual(relative.adjustedTarget(by: 999, ftp: 200), 250)
    }
}
