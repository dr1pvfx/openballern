import Foundation
import XCTest
@testable import OpenZwift

final class LogoCompatibilityTests: XCTestCase {
    private let legacyMask =
        "mask:AAAfAAAAPwAAAH4AAAB+AAAA/AAAAfwAAAP4AAAD+AAAB/AAAA/wAAAP8AAAH+AAAD/gAAA//8AAf/+AAP//wAAD//wAB//4AA//8AAAH/AAAB/gAAA/wAAAP8AAAD+AAAB/AAAAfwAAAP4AAAD8AAAB+AAAAfgAAAPwAAAD4AAA="

    func testSavedDecalsAndSharedKitsUseTheOpenBallernMark() throws {
        let name = KitDecal.openballern
        let mark = KitDecal.logo(name)
        XCTAssertTrue(mark.pixels.contains(true))
        XCTAssertFalse(KitDecal.symbols.contains("Bolt"))
        XCTAssertEqual(KitDecal.logo("Bolt").packed, mark.packed)
        XCTAssertEqual(KitDecal.logo(legacyMask).packed, mark.packed)
        XCTAssertNotEqual(legacyMask, mark.packed)

        var saved = RiderKit.standard
        saved.design = ["jerseyLogo":"Bolt", "sleeveLogo":legacyMask, "frameLogo":"Peak", "jerseyName":"Bolt"]
        saved = try JSONDecoder().decode(RiderKit.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(saved.designValue("sleeveLogo"), name)
        XCTAssertEqual(DesignCatalog.values(saved)["jerseyLogo"], name)
        let edited = try DesignCatalog.applying(["helmetLogo":"Bolt"], to:saved)
        XCTAssertEqual(edited.design?["sleeveLogo"], name)
        XCTAssertEqual(edited.design?["helmetLogo"], name)

        let shared = try XCTUnwrap(SharedDesign.encode(saved))
        let bytes = try XCTUnwrap(Data(base64Encoded:shared))
        let fields = try JSONDecoder().decode([String:String].self, from:bytes)
        XCTAssertEqual(fields["jerseyLogo"], mark.packed)
        XCTAssertEqual(fields["sleeveLogo"], mark.packed)
        XCTAssertEqual(fields["frameLogo"], "Peak")
        XCTAssertEqual(fields["jerseyName"], "Bolt")
        let received = try XCTUnwrap(SharedDesign.decode(shared, bike:saved.model.rawValue))
        XCTAssertEqual(received.designValue("sleeveLogo"), name)

        var oldFields = try XCTUnwrap(saved.design)
        oldFields["clubBike"] = saved.model.rawValue
        let oldWire = try JSONEncoder().encode(oldFields).base64EncodedString()
        let oldPeer = try XCTUnwrap(SharedDesign.decode(oldWire, bike:saved.model.rawValue))
        XCTAssertEqual(oldPeer.designValue("jerseyLogo"), name)
        XCTAssertEqual(oldPeer.designValue("sleeveLogo"), name)
    }

    func testCompanionCatalogUsesTheSameMark() throws {
        let repository = URL(fileURLWithPath:#filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf:repository.appendingPathComponent("Server/catalog.json"))
        let catalog = try JSONDecoder().decode(Catalog.self, from:data)
        XCTAssertEqual(catalog.logos[KitDecal.openballern], KitDecal.openballernMask)
        XCTAssertNil(catalog.logos["Bolt"])
        for field in catalog.fields where field.kind == "logo" {
            XCTAssertEqual(field.options, KitDecal.symbols)
        }
        XCTAssertEqual(catalog.presets["Aurora"]?["jerseyLogo"], KitDecal.openballern)
        XCTAssertEqual(catalog.presets["Aurora"]?["frameLogo"], KitDecal.openballern)
    }

    private struct Catalog: Decodable {
        struct Field: Decodable {
            let kind: String
            let options: [String]?
        }
        let fields: [Field]
        let logos: [String:String]
        let presets: [String:[String:String]]
    }
}
