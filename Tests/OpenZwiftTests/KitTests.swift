import Foundation
import XCTest
@testable import OpenZwift

final class KitTests: XCTestCase {
    func testEveryLevelAddsOneUniqueReward() {
        let levels = (2...20).map { RiderKit.unlocks(at: $0) }
        XCTAssertTrue(levels.allSatisfy { !$0.isEmpty })
        XCTAssertTrue(RiderKit.unlocks(at: 100).contains("Colnava J1RS"))
        XCTAssertTrue(RiderKit.unlocks(at: 101).isEmpty)
        XCTAssertTrue(RiderKit().isUnlocked(at: 1))
    }

    func testCombinedUnlockUsesHighestLevelAndSurvivesPersistence() throws {
        var kit = RiderKit.starter
        kit.shorts = .violet
        kit.pattern = .sash
        kit.wheels = .disc
        kit.factoryWheels = false
        XCTAssertEqual(kit.requiredLevel, 76)
        XCTAssertFalse(kit.isUnlocked(at: 75))
        XCTAssertTrue(kit.isUnlocked(at: 76))
        kit.select(.retro)
        XCTAssertEqual(kit.requiredLevel, 8)
        kit.wheels = .disc
        kit.factoryWheels = false
        XCTAssertEqual(kit.requiredLevel, 8)
        let encoded = try JSONEncoder().encode(kit)
        XCTAssertEqual(try JSONDecoder().decode(RiderKit.self, from: encoded), kit)
    }

    func testEveryGarageChoiceChangesTheRenderedMesh() {
        let reference = Cyclist.mesh().vertices
        func compare<T: KitOption>(_ key: WritableKeyPath<RiderKit, T>, customLevel: Bool = false) {
            for item in T.allCases where item != RiderKit()[keyPath: key] {
                var kit = RiderKit()
                kit[keyPath:key] = item
                XCTAssertEqual(kit.requiredLevel, customLevel ? 1 : item.level)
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
        compare(\.frame, customLevel: true)
        compare(\.bike, customLevel: true)
        compare(\.wheels, customLevel: true)
        compare(\.skin)
        compare(\.build)
        compare(\.shorts)
        compare(\.socks)
    }
}
