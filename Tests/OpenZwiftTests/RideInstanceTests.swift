import Foundation
import XCTest
@testable import OpenZwift

final class RideInstanceTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func testOlderRideRejectsLaunchBeforeCreatingLibrary() {
        XCTAssertThrowsError(try RideInstance(directory: directory, otherRide: true)) { error in
            XCTAssertEqual(error as? RideInstance.Failure, .alreadyRunning)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testOnlyOneRideUntilOwnerExitsAndLockFileCanBeReused() throws {
        try withExtendedLifetime(try RideInstance(directory: directory, otherRide: false)) {
            for _ in 0..<2 {
                XCTAssertThrowsError(try RideInstance(directory: directory, otherRide: false)) { error in
                    XCTAssertEqual(error as? RideInstance.Failure, .alreadyRunning)
                }
            }
        }
        XCTAssertNoThrow(try RideInstance(directory: directory, otherRide: false))
    }

    func testUnavailableLibraryIsNotReportedAsAnotherRide() throws {
        try Data().write(to: directory)
        XCTAssertThrowsError(try RideInstance(directory: directory, otherRide: false)) { error in
            XCTAssertEqual(error as? RideInstance.Failure, .unavailable)
        }
    }
}
