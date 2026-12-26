import MetalKit
import XCTest
@testable import OpenZwift

final class RideGraphicsTests: XCTestCase {
    func testAutoIsDefaultAndManualChoiceIsLocal() throws {
        let suite = "RideGraphicsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(RideGraphics.saved(in: defaults), .auto)
        defaults.set("unknown", forKey: RideGraphics.key)
        XCTAssertEqual(RideGraphics.saved(in: defaults), .auto)
        for choice in RideGraphics.allCases {
            defaults.set(choice.rawValue, forKey: RideGraphics.key)
            XCTAssertEqual(RideGraphics.saved(in: defaults), choice)
        }
    }

    func testAutoChecksDeviceBudgetAndPowerMode() {
        let gib: UInt64 = 1024 * 1024 * 1024
        XCTAssertTrue(RideGraphics.auto.requestsUHD(fastGPU: true, workingSet: 4*gib, lowPower: false))
        XCTAssertFalse(RideGraphics.auto.requestsUHD(fastGPU: false, workingSet: 4*gib, lowPower: false))
        XCTAssertFalse(RideGraphics.auto.requestsUHD(fastGPU: true, workingSet: 2*gib, lowPower: false))
        XCTAssertFalse(RideGraphics.auto.requestsUHD(fastGPU: true, workingSet: 4*gib, lowPower: true))
        XCTAssertTrue(RideGraphics.uhd.requestsUHD(fastGPU: false, workingSet: 2*gib, lowPower: true))
        XCTAssertFalse(RideGraphics.standard.requestsUHD(fastGPU: true, workingSet: 4*gib, lowPower: false))
    }

    func testSupersamplingRespectsAspectAndNativeRetinaResolution() {
        let hd = CGSize(width: 1920, height: 1080)
        let uhd = CGSize(width: 3840, height: 2160)
        XCTAssertEqual(RideGraphics.drawableSize(points: hd, backingScale: 1, uhd: false), hd)
        XCTAssertEqual(RideGraphics.drawableSize(points: hd, backingScale: 1, uhd: true), uhd)
        XCTAssertEqual(RideGraphics.drawableSize(points: hd, backingScale: 2, uhd: true), uhd)
        let large = CGSize(width: 2560, height: 1440)
        XCTAssertEqual(RideGraphics.drawableSize(points: large, backingScale: 1, uhd: true), uhd)
        XCTAssertEqual(RideGraphics.drawableSize(points: large, backingScale: 2, uhd: true),
                       CGSize(width: 5120, height: 2880))
        XCTAssertEqual(RideGraphics.drawableSize(points: .zero, backingScale: 2, uhd: true), .zero)
    }

    func testOnlySustainedGPUOverloadTriggersFallback() {
        var budget = RideFrameBudget()
        for _ in 0..<90 {
            XCTAssertFalse(budget.overloaded(seconds: 0.045))
            XCTAssertFalse(budget.overloaded(seconds: 0.012))
        }
        for seconds in [Double.nan, .infinity, -1.0, 0.0] {
            XCTAssertFalse(budget.overloaded(seconds: seconds))
        }
        for _ in 1..<60 { XCTAssertFalse(budget.overloaded(seconds: 0.040)) }
        XCTAssertTrue(budget.overloaded(seconds: 0.040))
    }

    private func nearbyRiders(at distance: Double) -> [PackPose] {
        var pack = RiderPack()
        let rider = OnlineRider(id: "peer", name: "Rider", distance: distance + 2.5,
                                speed: 9, watts: 210, rpm: 82, bike: ClubBike.terraRace.rawValue,
                                color: 0x3278df, green: false, demo: true)
        return pack.update([rider], distance: distance, world: .azure, now: 1)
    }

    @MainActor func testSwitchGraphicsOnAnExistingRide() throws {
        guard let gpu = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Requires Metal") }
        _ = NSApplication.shared
        let view = RideSceneView(frame: CGRect(x: 0, y: 0, width: 960, height: 540), graphics: .auto)
        XCTAssertEqual(view.usingUHD, RideGraphics.auto.requestsUHD(on: gpu))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }
        view.update(distance: 24, speed: 9, cadence: 88, grade: view.world.grade(at: 24))
        view.pack = nearbyRiders(at: 24)
        XCTAssertEqual(view.pack.count, 1)
        func pixels(_ graphics: RideGraphics) throws -> Data {
            view.graphics = graphics
            XCTAssertEqual(view.usingUHD, graphics == .uhd)
            XCTAssertEqual(view.drawableSize, RideGraphics.drawableSize(
                points: view.bounds.size, backingScale: window.backingScaleFactor, uhd: view.usingUHD))
            let image = try XCTUnwrap(view.snapshot().cgImage(forProposedRect: nil, context: nil, hints: nil))
            XCTAssertEqual(image.width, 960)
            XCTAssertEqual(image.height, 540)
            return try XCTUnwrap(image.dataProvider?.data) as Data
        }
        let standard = try pixels(.standard)
        let high = try pixels(.uhd)
        guard standard.count == high.count else { return XCTFail("Frame format changed") }
        let changed = stride(from: 0, to: standard.count, by: 64).filter {
            abs(Int(standard[$0]) - Int(high[$0])) > 3
        }
        XCTAssertGreaterThan(changed.count, standard.count / 640)
        XCTAssertEqual(try pixels(.standard), standard)
        if let path = ProcessInfo.processInfo.environment["OPENBALLERN_GRAPHICS_PREVIEWS"] {
            try capturePreviews(in: URL(fileURLWithPath: path, isDirectory: true))
        }
    }

    // Opt in to paired, full-resolution Metal captures for visual review.
    @MainActor private func capturePreviews(in dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let view = RideSceneView(frame: .init(x:0,y:0,width:3840,height:2160), graphics: .auto)
        print("Metal Auto UHD",view.usingUHD, "MSAA",view.sampleCount)
        view.kit = .standard
        let examples: [(RideWorld,Double,Int)] = [
            (.azure,24,0), (.azure,216,1), (.blossom,130,0), (.fjord,300,0),
            (.ember,120,0), (.midnight,530,0), (.glenmore,100,4)
        ]
        for (i,example) in examples.enumerated() {
            try autoreleasepool {
                let (world,d,cam) = example
                view.world = world
                view.cameraMode = cam
                view.update(distance:d,speed:9,cadence:88,grade:world.grade(at:d))
                view.pack = i == 1 ? nearbyRiders(at: d) : []
                for graphics in [RideGraphics.standard,.uhd] {
                    view.graphics = graphics
                    XCTAssertEqual(view.usingUHD, graphics == .uhd)
                    let image = try XCTUnwrap(view.snapshot().cgImage(forProposedRect: nil, context: nil, hints: nil))
                    XCTAssertEqual(image.width, 3840)
                    XCTAssertEqual(image.height, 2160)
                    let data = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                    let name = "\(i)-\(world.rawValue)-\(graphics.rawValue)"
                    try data.write(to: dir.appendingPathComponent(name+".png"))
                }
            }
        }
    }
}
