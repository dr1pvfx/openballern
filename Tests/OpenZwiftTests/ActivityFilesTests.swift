import Foundation
import XCTest
@testable import OpenZwift

final class ActivityFilesTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var track: RealTrack!
    private var ride: Ride!
    private var summary: RideSummary!

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        track = try RealTrack(name:"Shared route",coordinates:[
            .init(latitude:53,longitude:10,elevation:0), .init(latitude:53.16,longitude:10,elevation:50)
        ])
        ride = Ride(rider:Rider(),source:.bluetooth,mode:.free,world:.real(track),routeOffset:230)
        ride.advance(seconds:3.4,sample:SensorSample(watts:185,rpm:78,bpm:123))
        summary = ride.summary
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at:folder)
    }

    private func csv() throws {
        try """
        time_s,power_W,cadence_rpm,heart_rate_bpm,distance_m,speed_kph,grade_percent,gear,target_W
        1,185,78,123,0.35,2.52,0.03,12,
        2,185,78,123,1.25,4.32,0.03,12,
        3,185,78,123,2.56,6.12,0.03,12,
        """.write(to:folder.appendingPathComponent(summary.id.uuidString + ".csv"), atomically:true, encoding:.utf8)
    }

    func testRealLifeMapSurvivesDeletingTrackWithoutLeakingIntoMapFreeCopy() throws {
        let files = ActivityFiles(directory:folder) { _ in XCTFail("Should use in-memory track or cached FIT"); return nil }
        XCTAssertEqual(summary.exportKind,.realLife)
        let mapped = try files.write(summary,points:ride.points,track:track,kind:summary.exportKind)
        let safe = try files.write(summary,points:ride.points,track:track,kind:.virtual)
        XCTAssertNotEqual(mapped,safe)
        XCTAssertEqual(try files.export(summary,kind:.realLife),mapped)
        XCTAssertEqual(try files.export(summary,kind:.virtual),safe)
        XCTAssertEqual(try Data(contentsOf:safe),ActivityFIT.encode(summary:summary,points:ride.points))
        XCTAssertEqual(try Data(contentsOf:mapped),ActivityFIT.encode(summary:summary,points:ride.points,track:track))
        XCTAssertNotEqual(try Data(contentsOf:mapped),try Data(contentsOf:safe))
        let attributes = try FileManager.default.attributesOfItem(atPath:mapped.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int,0o600)
    }

    func testOldGPSFreeFileIsPreservedWhenRebuildingMapFromCSV() throws {
        let files = ActivityFiles(directory:folder) { id in
            XCTAssertEqual(id,self.track.id)
            return self.track
        }
        let legacy = folder.appendingPathComponent(summary.id.uuidString + ".fit")
        let bytes = ActivityFIT.encode(summary:summary,points:ride.points)
        try bytes.write(to:legacy)
        try csv()
        let mapped = try files.export(summary,kind:summary.exportKind)
        XCTAssertNotEqual(legacy,mapped)
        XCTAssertEqual(try files.export(summary,kind:.virtual),legacy)
        XCTAssertEqual(try Data(contentsOf:legacy),bytes)
        let samples = try Library.decodeCSV(String(contentsOf:folder.appendingPathComponent(summary.id.uuidString + ".csv"),encoding:.utf8))
        XCTAssertEqual(try Data(contentsOf:mapped), ActivityFIT.encode(summary:summary,points:samples,track:track))
    }

    func testMissingOrReversedRouteDoesNotUploadOldVirtualFileAsRoad() throws {
        try csv()
        let files = ActivityFiles(directory:folder) { _ in nil }
        let safe = try files.export(summary,kind:.virtual)
        XCTAssertTrue(FileManager.default.fileExists(atPath:safe.path))
        XCTAssertThrowsError(try files.export(summary,kind:.realLife))
        let wrong = try track.reversed()
        let reversed = ActivityFiles(directory:folder) { _ in wrong }
        XCTAssertThrowsError(try reversed.export(summary,kind:.realLife))
        XCTAssertFalse(FileManager.default.fileExists(atPath:files.url(for:summary,kind:.realLife).path))
    }

    func testBuiltInCoursesUseTheirOwnMapAndStationaryRidesStayMapFree() throws {
        let stationary = Ride(rider:Rider(),source:.bluetooth,mode:.free,world:.real(track))
        XCTAssertEqual(stationary.summary.exportKind,.virtual)
        let files = ActivityFiles(directory:folder) { _ in XCTFail("Unexpected access to the GPX library"); return nil }
        var virtual = Ride(rider:Rider(),source:.bluetooth,mode:.free,world:.azure)
        virtual.advance(seconds:3,sample:SensorSample(watts:200,rpm:80))
        let item = virtual.summary
        XCTAssertEqual(item.exportKind,.realLife)
        let url = try files.write(item,points:virtual.points,track:nil,kind:item.exportKind)
        XCTAssertEqual(try files.export(item,kind:.realLife), url)
        XCTAssertNotEqual(url, files.url(for: item, kind: .virtual))
    }

    @MainActor
    func testVelodromeShortcutRebuildsOldMapAndKeepsMapFreeChoice() throws {
        var ride = Ride(rider: Rider(), source: .bluetooth, mode: .free, world: .glenmore)
        XCTAssertEqual(ride.summary.exportKind, .virtual)
        ride.advance(seconds: 3.4, sample: SensorSample(watts: 185, rpm: 78, bpm: 123))
        let saved = ride.summary
        let files = ActivityFiles(directory: folder) { _ in XCTFail("No GPX needed"); return nil }
        var library = Library()
        try library.record(saved, points: ride.points, in: folder)
        let mapped = files.url(for: saved, kind: .realLife)
        let plain = files.url(for: saved, kind: .virtual)
        let original = try Data(contentsOf: plain)
        XCTAssertEqual(original, ActivityFIT.encode(summary: saved, points: ride.points, includeCourseMap: false))
        XCTAssertEqual(try Data(contentsOf: mapped), ActivityFIT.encode(summary: saved, points: ride.points))
        XCTAssertNotEqual(try Data(contentsOf: mapped), original)
        try FileManager.default.removeItem(at: mapped)
        XCTAssertNotNil(library.archivedFiles(saved, in: folder))
        let shortcut = ManualStravaButton(ride: saved) { XCTFail($0) }
        XCTAssertEqual(shortcut.kind, .realLife)
        let download = try shortcut.download(to: folder, files: files)
        XCTAssertTrue(download.lastPathComponent.hasSuffix("-map.fit"))
        XCTAssertTrue(try Data(contentsOf: download).count > original.count)
        XCTAssertEqual(try Data(contentsOf: files.export(saved, kind: .virtual)), original)
    }

    func testLegacyAndMappedUploadReceipts() throws {
        let old = try JSONDecoder().decode(UploadReceipt.self,from:Data(#"{"upload":12,"activity":34}"#.utf8))
        XCTAssertEqual(old.activity,34)
        XCTAssertNil(old.kind)
        let submitted = UploadReceipt(upload:12,activity:nil,kind:.realLife)
        let data = try JSONEncoder().encode(submitted)
        XCTAssertEqual(try JSONDecoder().decode(UploadReceipt.self,from:data).kind,.realLife)
    }
}
