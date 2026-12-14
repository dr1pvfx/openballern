import XCTest
import MetalKit
@testable import OpenZwift

final class RiderCigaretteTests: XCTestCase {
    func testRiderChoiceSharesAndSurvivesBikeChangesWithoutAffectingPhysics() throws {
        let stock = RiderKit.standard
        XCTAssertFalse(stock.hasCigarette)
        var kit = try DesignCatalog.applying(["cigarette": "Equipped"], to: stock)
        XCTAssertTrue(kit.hasCigarette)
        XCTAssertEqual(BikePhysics(kit: kit), BikePhysics(kit: stock))
        XCTAssertEqual(try DesignCatalog.applying(["cigarette": ""], to: kit), stock)
        kit.select(.retro)
        let data = try XCTUnwrap(SharedDesign.encode(kit))
        let decoded = try XCTUnwrap(SharedDesign.decode(data, bike: kit.model.rawValue))
        XCTAssertTrue(decoded.hasCigarette)
    }

    func testEmberFollowsHeadAndTrayStaysOnBars() throws {
        for bars in ["Compact", "Flat", "TT extensions"] {
            let kit = try DesignCatalog.applying(["cigarette": "Equipped", "bars": bars], to: .standard)
            let vertices = Cyclist.mesh(kit: kit).vertices
            let tip = vertices.filter { $0.rgb == RiderCigarette.ember }
            XCTAssertFalse(tip.isEmpty)
            XCTAssertTrue(tip.allSatisfy {
                $0.normal.w == 15 && distance(V3($0.x,$0.y,$0.z), RiderCigarette.tip) < 0.007
            })
            let tray = vertices.filter { $0.rgb == RiderCigarette.enamel }
            XCTAssertFalse(tray.isEmpty)
            let grip = kit.model.fit.grip
            XCTAssertTrue(tray.allSatisfy {
                $0.normal.w == 4 && $0.x > 0 && $0.x < grip.x && abs($0.y-grip.y) < 0.10
            })
        }
        let stock = Cyclist.mesh(kit: .standard)
        XCTAssertFalse(stock.vertices.contains { $0.rgb == RiderCigarette.ember || $0.rgb == RiderCigarette.enamel })
    }

    @MainActor func testSmokeAnimation() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Requires Metal") }
        _ = NSApplication.shared
        let view = RideSceneView(frame: CGRect(x: 0, y: 0, width: 720, height: 720))
        view.cameraMode = 3
        view.studioFocus = .head
        view.garageAzimuth = .pi / 2
        // This strip is clear of the rider and the cigarette. Only the plume
        // changes its pixels when the camera and pedal phase are fixed.
        func plume(at time: Float) throws -> [CGFloat] {
            view.setStudioPhase(1.84, time: time)
            let image = try XCTUnwrap(view.snapshot().cgImage(forProposedRect: nil, context: nil, hints: nil))
            let bitmap = NSBitmapImageRep(cgImage: image)
            var samples = [CGFloat]()
            for y in stride(from: 200, to: 440, by: 8) {
                for x in stride(from: 560, to: 664, by: 8) {
                    samples.append(try XCTUnwrap(bitmap.colorAt(x: x, y: y)).redComponent)
                }
            }
            return samples
        }

        view.kit = .standard
        let background = try plume(at: 0.4)
        view.kit = try DesignCatalog.applying(["cigarette": "Equipped"], to: .standard)
        let draw = try plume(at: 0.4)
        let exhale = try plume(at: 1.88)
        XCTAssertGreaterThan(zip(draw, background).filter { $0 - $1 > 0.05 }.count, 20)
        XCTAssertGreaterThan(zip(draw, exhale).filter { abs($0 - $1) > 0.05 }.count, 20)
        view.kit = .standard
        XCTAssertEqual(try plume(at: 0.4), background)
    }
}
