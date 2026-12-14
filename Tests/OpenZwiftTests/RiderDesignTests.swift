import XCTest
import simd
@testable import OpenZwift

final class RiderDesignTests: XCTestCase {
    private func render(_ settings: [String:String]) throws -> [WorldVertex] {
        let kit = try DesignCatalog.applying(settings, to: .standard)
        var mesh = WorldMesh()
        RiderMesh(kit: kit).append(to: &mesh)
        return mesh.vertices
    }

    private func identical(_ a: [WorldVertex], _ b: [WorldVertex]) -> Bool {
        a.elementsEqual(b) { $0.x == $1.x && $0.y == $1.y && $0.z == $1.z && $0.rgb == $1.rgb }
    }

    func testEveryCustomChoiceHasDistinctGeometryOrMaterial() throws {
        for field in DesignCatalog.jerseyFields + DesignCatalog.riderFields where field.kind == .choice {
            var context = ["glasses":"None", "jerseyName":"FLY", "jerseyLogo":"Peak", "jerseyNumber":"52"]
            var previous: [[WorldVertex]] = []
            for option in field.options {
                context[field.key] = option
                let vertices = try render(context)
                XCTAssertEqual(vertices.count % 3, 0)
                XCTAssertTrue(vertices.allSatisfy {
                    $0.x.isFinite && $0.y.isFinite && $0.z.isFinite &&
                        ((5...26).contains($0.normal.w) || (field.key == "cigarette" && (36...37).contains($0.normal.w)))
                }, field.key + " " + option)
                XCTAssertFalse(previous.contains { identical($0, vertices) }, field.key + " " + option)
                previous.append(vertices)
            }
        }
    }

    func testAllColorsReachTheirOwnMaterialsAndBaseFabricCanTurnGreen() throws {
        var config = ["beard":"Full", "glasses":"None", "jerseyName":"ALEX", "jerseyPattern":"Prism"]
        let fields = (DesignCatalog.jerseyFields + DesignCatalog.riderFields).filter { $0.kind == .color }
        for (i,field) in fields.enumerated() {
            config[field.key] = String(format:"#%06X", 0x233440+i)
        }
        let clear = try render(config)
        config["glasses"] = "Sport"
        let sport = try render(config)
        let palette = Set((clear+sport).map { $0.rgb & 0x00ffffff })
        for (i,field) in fields.enumerated() {
            XCTAssertTrue(palette.contains(UInt32(0x233440+i)), field.key)
        }
        XCTAssertTrue(clear.contains { $0.normal.w == 5 && $0.rgb == 0x01233440 })
        XCTAssertFalse(clear.contains { $0.normal.w == 15 && $0.rgb & 0x01000000 != 0 && $0.rgb != 0x01233440 })
    }

    func testPrintPlacementAndIndependentChestText() throws {
        var fields = ["jerseyName":"MIRA", "chestName":"PACE", "jerseyNumber":"28", "jerseyLogo":"Wings",
                      "printColor":"#BF1564", "printPanel":"Dark", "sleeveLogo":"Sun"]
        for placement in ["Chest", "Back", "Both"] {
            fields["printPlacement"] = placement
            let ink = try render(fields).filter { $0.rgb == 0xbf1564 }
            let torso = ink.filter { $0.normal.w == 5 }
            XCTAssertEqual(torso.contains { $0.z > 0 }, placement != "Chest")
            XCTAssertEqual(torso.contains { $0.z < 0 }, placement != "Back")
            XCTAssertTrue(ink.contains { $0.normal.w == 16 })
            XCTAssertTrue(ink.contains { $0.normal.w == 19 })
        }
        let original = try render(fields)
        fields["chestName"] = "RACING"
        XCTAssertFalse(identical(original, try render(fields)))
    }

    func testLongSleevesAndTallSocksKeepBothHingeRingsClosed() throws {
        let vertices = try render(["sleeveLength":"Long", "sockHeight":"Tall", "physique":"Strong",
                                   "cuffStyle":"Tricolor", "gloveStyle":"Full", "shoeStyle":"Straps"])
        for joint: Int8 in 22...25 {
            let seam = vertices.filter { $0.normal.w == joint }
            let groups = Dictionary(grouping:seam) { V3($0.x,$0.y,$0.z) }
            XCTAssertGreaterThanOrEqual(groups.count,16)
            XCTAssertTrue(groups.values.allSatisfy { $0.count == 6 })
        }
    }
}
