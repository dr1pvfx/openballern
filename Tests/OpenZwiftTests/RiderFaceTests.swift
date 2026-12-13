import XCTest
import Metal
@testable import OpenZwift

final class RiderFaceTests: XCTestCase {
    private func render(_ settings: [String:String], shell: RiderKit.Shell = .vented) throws -> [WorldVertex] {
        var kit = try DesignCatalog.applying(settings,to:.standard)
        kit.shell = shell
        var mesh = WorldMesh()
        RiderMesh(kit:kit).head(&mesh)
        return mesh.vertices
    }

    func testMetalMaterialsCompileAndBlinksHaveMovingLids() throws {
        if let device = MTLCreateSystemDefaultDevice() {
            let library = try device.makeLibrary(source: RideShaders.source, options: nil)
            for name in ["scene_vertex","shadow_vertex","scene_fragment","sky_fragment"] {
                XCTAssertNotNil(library.makeFunction(name:name))
            }
        }
        let vertices = try render(["glasses":"None"])
        let lids = vertices.filter { ($0.rgb & 0x0c000000) == 0x0c000000 }
        XCTAssertTrue(lids.contains { $0.x < 0 && $0.normal.x < -40 })
        XCTAssertTrue(lids.contains { $0.x > 0 && $0.normal.x < -40 })
        XCTAssertEqual(RiderMotion.blink(at:0), 0)
        XCTAssertEqual(RiderMotion.blink(at:1.40), 1)
        XCTAssertEqual(RiderMotion.blink(at:1.55), 0)
    }

    func testMaterialMasksAndHelmetFinishes() throws {
        for shell in RiderKit.Shell.allCases {
            let v = try render(["helmetColor":"#762599","skinColor":"#D9A786","lensColor":"#1618AF"],shell:shell)
            XCTAssertTrue(v.contains { $0.rgb == 0x80762599 })
            XCTAssertTrue(v.contains { $0.rgb == 0x40d9a786 })
            XCTAssertTrue(v.contains { $0.rgb == 0x201618af })
            XCTAssertLessThan(v.count,16_000)
        }
    }

    func testEyesFollowOpenFramesAndStayInsideLids() throws {
        for glasses in ["Round","None","Sport","Shield"] {
            var heights = [Float]()
            for style in ["Narrow","Open"] {
                let v = try render(["glasses":glasses,"eyeColor":"#9A8254","eyeStyle":style])
                let eyes = v.filter { $0.rgb == 0x9a8254 }
                if glasses == "Round" || glasses == "None" {
                    XCTAssertFalse(v.contains { $0.rgb & 0x20000000 != 0 })
                    XCTAssertTrue(eyes.contains { $0.x < 0 })
                    XCTAssertTrue(eyes.contains { $0.x > 0 })
                    XCTAssertTrue(eyes.allSatisfy { abs($0.x)<0.042 && abs($0.y)<0.015 && $0.z > -0.105 })
                    let top = try XCTUnwrap(eyes.map(\.y).max())
                    let bottom = try XCTUnwrap(eyes.map(\.y).min())
                    heights.append(top-bottom)
                } else {
                    XCTAssertTrue(eyes.isEmpty)
                    XCTAssertTrue(v.contains { $0.rgb & 0x20000000 != 0 })
                }
            }
            if heights.count == 2 { XCTAssertLessThan(heights[0],heights[1]) }
        }
    }

    func testFacialLandmarksAndJawShape() throws {
        // Head space is in metres, with the nose facing negative Z.
        func surface(_ settings: [String:String]) throws -> [WorldVertex] {
            try render(settings).filter { $0.rgb & 0x40000000 != 0 }
        }
        let skin = try surface([:])
        func depth(_ range: ClosedRange<Float>) throws -> Float {
            let strip = skin.filter { abs($0.x) < 0.001 && range.contains($0.y) }
            return try XCTUnwrap(strip.map(\.z).min())
        }
        let tip = try depth(-0.044 ... -0.032)
        let lip = try depth(-0.067 ... -0.060)
        let crease = try depth(-0.080 ... -0.076)
        let chin = try depth(-0.103 ... -0.087)
        XCTAssertLessThan(tip, lip - 0.012)
        XCTAssertLessThan(lip, crease - 0.003)
        XCTAssertLessThan(chin, crease - 0.002)
        func jaw(_ shape: String) throws -> Float {
            let jaw = try surface(["faceShape":shape]).filter { $0.y < -0.075 && $0.y > -0.086 }
            return try XCTUnwrap(jaw.map(\.x).max())
        }
        XCTAssertGreaterThan(try jaw("Angular"), try jaw("Oval") + 0.005)
    }

    func testStubbleFollowsSkinWithoutAnOverlappingShell() throws {
        let clean = try render(["faceShape":"Oval"])
        let shaded = try render(["faceShape":"Oval","beard":"Stubble","beardColor":"#173045"])
        XCTAssertEqual(clean.count,shaded.count)
        var tinted = [WorldVertex]()
        for (a,b) in zip(clean,shaded) where a.rgb != b.rgb {
            XCTAssertEqual(V3(a.x,a.y,a.z),V3(b.x,b.y,b.z))
            XCTAssertEqual(a.normal,b.normal)
            tinted.append(b)
        }
        XCTAssertTrue(tinted.contains { $0.y < -0.09 && abs($0.x) < 0.02 })
        XCTAssertTrue(tinted.contains { $0.y > -0.062 && abs($0.x) < 0.02 })
        XCTAssertTrue(tinted.allSatisfy { $0.y < -0.02 && $0.rgb & 0x40000000 != 0 })
    }

    func testDetailedStylesStayWithinHeadAndHairBudget() throws {
        let hair = ["Shaved","Crop","Curls","Ponytail","Braid","Long","Bun"]
        let beard = ["Stubble","Moustache","Full","Long","Goatee"]
        for (i,style) in hair.enumerated() {
            let settings = ["hair":style,"beard":beard[i%beard.count],"freckles":"Dense",
                            "glasses":"Round","helmetLogo":"Wings","faceShape":i%2 == 0 ? "Angular" : "Oval"]
            let v = try render(settings)
            XCTAssertLessThan(v.count,24_000)
            XCTAssertEqual(v.count % 3,0)
            XCTAssertTrue(v.allSatisfy {
                abs($0.x)<0.16 && abs($0.y)<0.20 && abs($0.z)<0.42 && $0.normal.w == 15 &&
                ($0.normal.x != 0 || $0.normal.y != 0 || $0.normal.z != 0)
            },style)
        }
    }
}
