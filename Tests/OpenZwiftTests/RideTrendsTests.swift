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

    func testGraphUsesActiveWindowsAndRetainsRawSamplesForInspection() throws {
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        let empty = RideHistoryData(points: [], ftp: 220, range: .ride, width: 0)
        XCTAssertNil(empty.point(at: 0))
        XCTAssertNil(empty.average.watts)
        ride.advance(seconds: 1, sample: .init(watts: 770, rpm: 120, bpm: 170))
        ride.advance(seconds: 150, sample: .init(watts: 0, rpm: 0, bpm: 0))
        ride.advance(seconds: 150, sample: .init(watts: 240, rpm: 84, bpm: 145))
        let five = RideHistoryData(points: ride.points, ftp: 220, range: .five, width: 47)
        XCTAssertEqual(five.start, 1)
        XCTAssertEqual(five.end, 301)
        XCTAssertEqual(five.average.watts, 120)
        XCTAssertEqual(five.average.cadence, 42)
        XCTAssertEqual(five.average.heart, 145)
        XCTAssertEqual(five.point(at: -1)?.second, 2)
        XCTAssertEqual(five.point(at: 0.5)?.second, 151)
        XCTAssertEqual(five.point(at: 1)?.second, 301)
        XCTAssertNil(five.columns.first?.heart)
        XCTAssertEqual(five.columns.first?.cadence, 0)
        let all = RideHistoryData(points: ride.points, ftp: 220, range: .ride, width: 47)
        XCTAssertEqual(all.start, 0)
        XCTAssertEqual(all.columns.count, 47)
        XCTAssertEqual(all.columns.first?.peak, 770)
        XCTAssertEqual(all.point(at: 0)?.watts, 770)
        XCTAssertGreaterThanOrEqual(all.powerCeiling, 770)
        XCTAssertEqual(all.average.watts, 122)
    }

    func testFullRideAverageMatchesComputerBetweenSamples() {
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        ride.advance(seconds: 0.5, sample: .init(watts: 100))
        ride.advance(seconds: 0.5, sample: .init(watts: 300))
        let all = RideHistoryData(points: ride.points, ftp: 220, range: .ride, width: 120, rideMean: ride.meanPower)
        XCTAssertEqual(all.average.watts, 200)
        XCTAssertEqual(all.point(at: 1)?.watts, 300)
        XCTAssertNil(all.point(at: 0))
    }

    func testLongGraphPreservesSpikesAndSensorGapsInCompressedData() {
        let points = (1...7200).map { second in
            RidePoint(second: second, watts: second == 7190 ? 880 : 190, cadence: second == 7191 ? nil : 80,
                      heart: second == 7192 ? nil : 135, distance: 0, speed: 0, grade: 0, gear: 9, erg: nil)
        }
        for range in RideHistoryRange.allCases {
            let graph = RideHistoryData(points: points, ftp: 220, range: range, width: 24)
            XCTAssertEqual(graph.span, range.seconds ?? 7200)
            XCTAssertEqual(graph.columns.count, 24)
            XCTAssertEqual(graph.columns.last?.peak, 880)
            XCTAssertEqual(graph.point(at: 1 - 10.5 / Double(graph.span))?.watts, 880)
            XCTAssertNil(graph.columns.last?.heart)
            XCTAssertNil(graph.columns.last?.cadence)
            XCTAssertEqual(graph.average.heart, 135)
            XCTAssertEqual(graph.average.cadence, 80)
        }
    }

    @MainActor
    func testWideHistoryStaysBelowControlsAndReplacesOnlyTheSmallPlot() async throws {
        _ = NSApplication.shared
        let game = Game(previewOnly: true)
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free)
        ride.advance(seconds: 10, sample: .init(watts: 200))
        game.showPreviewRide(ride)
        game.hudSettings.showGraph = true
        for (width, height) in [(940, 632), (1170, 715), (1440, 850), (1920, 900)] {
            game.hudSettings.showStats = width != 940
            let content = RideOverlay(game: game).frame(width: CGFloat(width), height: CGFloat(height))
            let pixels = NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: content).cgImage))
            let scale = min(1.3, min(Double(width) / 1170, Double(height) / 715))
            for x in [80, width / 2, width - 80] {
                for y in [45, 99] {
                    let alpha = pixels.colorAt(x: x, y: height - Int(Double(y) * scale))?.alphaComponent ?? 0
                    XCTAssertGreaterThan(alpha, 0.5, "\(width) at \(x), \(y)")
                }
            }
            let toolbarY = height - Int(192 * scale)
            for x in [Int(310 * scale), width - Int(310 * scale)] {
                XCTAssertGreaterThan(pixels.colorAt(x: x, y: toolbarY)?.alphaComponent ?? 0, 0.5)
            }
            XCTAssertEqual(pixels.colorAt(x: width / 2, y: toolbarY)?.alphaComponent, 0)
            XCTAssertEqual(pixels.colorAt(x: width / 2, y: height / 2)?.alphaComponent, 0)
            XCTAssertEqual(pixels.colorAt(x: Int(145 * scale), y: Int(210 * scale))?.alphaComponent, 0)
        }
        game.minimal = true
        let content = RideOverlay(game: game).frame(width: 1170, height: 715)
        let pixels = NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: content).cgImage))
        XCTAssertEqual(pixels.colorAt(x: 80, y: 670)?.alphaComponent, 0)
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
        game.hudSettings.showStats = true
        let hud = RideOverlay(game:game).frame(width:1170,height:715)
        let bitmap = NSBitmapImageRep(cgImage:try XCTUnwrap(ImageRenderer(content:hud).cgImage))
        // The live history sits under power. The old full-width chart area is clear.
        XCTAssertGreaterThan(bitmap.colorAt(x:145,y:185)?.alphaComponent ?? 0,0.5)
        XCTAssertEqual(bitmap.colorAt(x:400,y:600)?.alphaComponent,0)
        XCTAssertEqual(bitmap.colorAt(x:585,y:350)?.alphaComponent,0)
    }

    @MainActor
    func testRoadAndBikeStayVisibleDuringWorkoutCountdown() throws {
        _ = NSApplication.shared
        let game = Game(previewOnly:true)
        var ride = Ride(rider:Rider(),source:.bluetooth,mode:.workout,workout:.endurance)
        ride.advance(seconds:294,sample:.init(watts:110,rpm:85,bpm:126))
        game.showPreviewRide(ride)
        XCTAssertEqual(ride.workoutCallout?.countdown,6)
        for (width,height) in [(940,632),(1170,715),(1440,850),(1920,900)] {
            let hud = RideOverlay(game:game).frame(width:CGFloat(width),height:CGFloat(height))
            let pixels = NSBitmapImageRep(cgImage:try XCTUnwrap(ImageRenderer(content:hud).cgImage))
            let scale = min(1.3, min(Double(width)/1170,Double(height)/715))
            let center = width/2
            // Check the interval, cue and toolbar as well as the space between them.
            for y in [Int(82*scale), Int(215*scale), height-Int(44*scale)] {
                XCTAssertGreaterThan(pixels.colorAt(x:center,y:y)?.alphaComponent ?? 0,0.5,"\(width) at \(y)")
            }
            for y in stride(from:height*38/100,through:height*86/100,by:10) {
                for x in [center-width/8, center, center+width/8] {
                    XCTAssertLessThan(pixels.colorAt(x:x,y:y)?.alphaComponent ?? 1,0.05,"\(width) at \(x), \(y)")
                }
            }
        }
    }

    @MainActor
    func testNativeVisibility() async throws {
        guard ProcessInfo.processInfo.environment["OPENZWIFT_WINDOW_TEST"] == "1" else { return }
        _ = NSApplication.shared
        let game = Game(previewOnly:true)
        game.hudSettings.showStats = true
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
            func visible(_ x:Int, _ y:Int) -> Bool {
                (pixels.colorAt(x:x*scale,y:y*scale)?.alphaComponent ?? 0) > 0.5
            }
            XCTAssertEqual(visible(585,670),controls)
            XCTAssertTrue(visible(145,185))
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
