import Foundation
import XCTest
@testable import OpenZwift

final class KitTests: XCTestCase {
    func testEveryLevelAddsOneUniqueReward() {
        let levels = (2...20).map { RiderKit.unlocks(at: $0) }
        XCTAssertTrue(levels.allSatisfy { $0.count == 1 })
        XCTAssertEqual(Set(levels.flatMap { $0 }).count, 19)
        XCTAssertTrue(RiderKit.unlocks(at: 21).isEmpty)
        XCTAssertTrue(RiderKit().isUnlocked(at: 1))
    }

    func testCombinedUnlockUsesHighestLevelAndSurvivesPersistence() throws {
        var kit = RiderKit()
        kit.shorts = .violet
        kit.pattern = .sash
        kit.wheels = .disc
        XCTAssertEqual(kit.requiredLevel, 16)
        XCTAssertFalse(kit.isUnlocked(at: 15))
        XCTAssertTrue(kit.isUnlocked(at: 16))
        kit.frame = .gold
        XCTAssertFalse(kit.isUnlocked(at: 19))
        XCTAssertTrue(kit.isUnlocked(at: 20))
        let encoded = try JSONEncoder().encode(kit)
        XCTAssertEqual(try JSONDecoder().decode(RiderKit.self, from: encoded), kit)
    }

    func testEveryGarageChoiceChangesTheRenderedMesh() {
        let reference = Cyclist.mesh().vertices
        func compare<T: KitOption>(_ key: WritableKeyPath<RiderKit, T>) {
            for item in T.allCases where item != RiderKit()[keyPath: key] {
                var kit = RiderKit()
                kit[keyPath:key] = item
                XCTAssertEqual(kit.requiredLevel, item.level)
                let vertices = Cyclist.mesh(kit: kit).vertices
                XCTAssertEqual(vertices.count % 3, 0)
                let identical = vertices.elementsEqual(reference) { a, b in
                    a.x == b.x && a.y == b.y && a.z == b.z && a.rgb == b.rgb
                }
                XCTAssertFalse(identical, "No mesh change for \(item)")
            }
        }
        compare(\.jersey)
        compare(\.pattern)
        compare(\.helmet)
        compare(\.shell)
        compare(\.frame)
        compare(\.bike)
        compare(\.wheels)
        compare(\.skin)
        compare(\.build)
        compare(\.shorts)
        compare(\.socks)
    }
}
