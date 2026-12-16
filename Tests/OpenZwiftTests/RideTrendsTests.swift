import SwiftUI
import XCTest
@testable import OpenZwift

final class RideTrendsTests: XCTestCase {
    @MainActor
    func testControlTimeoutExtendsOnInteractionAndWakesAfterHiding() async {
        let idle = RideControlsIdle()
        let start = ContinuousClock.now
        idle.wake(at:start)
        idle.hideIfDue(at:start + .seconds(4))
        XCTAssertFalse(idle.hidden)
        idle.wake(at:start + .seconds(4))
        idle.hideIfDue(at:start + .seconds(5))
        XCTAssertFalse(idle.hidden)
        idle.hideIfDue(at:start + .seconds(9))
        XCTAssertTrue(idle.hidden)
        idle.moved(to:.zero)
        XCTAssertFalse(idle.hidden)
        idle.hideIfDue(at:.now + .seconds(6))
        idle.moved(to:.zero)
        XCTAssertTrue(idle.hidden)
        idle.moved(to:CGPoint(x:1,y:0))
        XCTAssertFalse(idle.hidden)
    }

    func testRollingHistoryIncludesCoastingAndBreaksAcrossSensorGaps() {
        var ride = Ride(rider:Rider(),source:.bluetooth,mode:.free)
        ride.advance(seconds:20,sample:.init(watts:450,rpm:90,bpm:170))
        ride.advance(seconds:60,sample:.init(watts:0,rpm:0,bpm:nil))
        ride.advance(seconds:60,sample:.init(watts:180,rpm:80,bpm:120))
        ride.advance(seconds:60,sample:.init(watts:240,rpm:80,bpm:150))
        let data = RideTrendData(ride:ride)
        XCTAssertEqual(data.samples.count,180)
        XCTAssertEqual(data.samples.first?.second,21)
        XCTAssertEqual(data.samples.first?.watts,0)
        XCTAssertNil(data.samples.first?.heart)
        XCTAssertEqual(data.end,200)
        XCTAssertEqual(data.meanWatts,140)
        XCTAssertEqual(data.meanHeart,135)
    }

    func testFirstSampleAndMissingHeartRate() {
        var ride = Ride(rider:Rider(),source:.bluetooth,mode:.free)
        XCTAssertNil(RideTrendData(ride:ride).meanHeart)
        ride.advance(seconds:1,sample:.init(watts:777,rpm:81,bpm:0))
        let data = RideTrendData(ride:ride)
        XCTAssertNil(data.meanHeart)
        XCTAssertEqual(data.samples.count,1)
        XCTAssertEqual(data.meanWatts,777)
        XCTAssertGreaterThanOrEqual(data.powerCeiling,777)
    }

    @MainActor
    func testRideOverlayRendersHistory() async throws {
        _ = NSApplication.shared
        let game = Game(previewOnly:true)
        var ride = Ride(rider:Rider(),source:.bluetooth,mode:.free)
        for t in 0..<180 {
            let power = 180 + Int(60*sin(Double(t)/9)) + (t > 130 && t < 142 ? 150 : 0)
            let hr = 134 + Int(17*sin(Double(t)/14))
            ride.advance(seconds:1,sample:.init(watts:power,rpm:86,bpm:(80..<95).contains(t) ? nil : hr))
        }
        game.showPreviewRide(ride)
        let hud = RideOverlay(game:game).frame(width:1170,height:715)
        let bitmap = NSBitmapImageRep(cgImage:try XCTUnwrap(ImageRenderer(content:hud).cgImage))
        XCTAssertGreaterThan(bitmap.colorAt(x:585,y:650)?.alphaComponent ?? 0,0.8)
        XCTAssertEqual(bitmap.colorAt(x:585,y:350)?.alphaComponent,0)
    }

    @MainActor
    func testNativeVisibility() async throws {
        guard ProcessInfo.processInfo.environment["OPENZWIFT_WINDOW_TEST"] == "1" else { return }
        _ = NSApplication.shared
        let game = Game(previewOnly:true)
        game.start()
        game.advancePreview(seconds:120)
        XCTAssertTrue(game.active)
        let rect = NSRect(x:0,y:0,width:1170,height:715)
        let host = NSHostingView(rootView:RideOverlay(game:game).frame(width:rect.width,height:rect.height))
        let window = NSWindow(contentRect:rect,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        host.frame = rect
        defer { window.contentView = nil }
        func check(controls:Bool) throws {
            host.layoutSubtreeIfNeeded()
            let pixels = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in:rect))
            host.cacheDisplay(in:rect,to:pixels)
            let scale = pixels.pixelsWide / Int(rect.width)
            func visible(_ y:Int) -> Bool {
                (pixels.colorAt(x:585*scale,y:y*scale)?.alphaComponent ?? 0) > 0.6
            }
            XCTAssertEqual(visible(550),controls)
            XCTAssertTrue(visible(650))
        }
        try await Task.sleep(for:.milliseconds(300))
        try check(controls:true)
        try await Task.sleep(for:.milliseconds(5400))
        try check(controls:false)
        game.pause()
        try await Task.sleep(for:.milliseconds(300))
        try check(controls:true)
        game.pause()
        try await Task.sleep(for:.milliseconds(300))
        try check(controls:true)
    }
}
