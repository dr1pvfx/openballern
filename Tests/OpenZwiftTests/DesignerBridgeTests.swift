import Foundation
import XCTest
@testable import OpenZwift

final class DesignerBridgeTests: XCTestCase {
    private typealias Object = [String: Any]
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var cache: URL { home.appendingPathComponent("Library/Caches/OpenZwift") }
    private var designer: DesignerBridge { DesignerBridge(directory: cache.appendingPathComponent("Designer")) }
    private var trainer: TrainerBridge { TrainerBridge(directory: cache.appendingPathComponent("Trainer"), designer: designer) }
    private static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!

    override func tearDown() {
        try? FileManager.default.removeItem(at: home)
        super.tearDown()
    }

    private func request(_ name: String, _ args: Object = [:], id: Int = 1) throws -> Data {
        let params: Object = ["name": name, "arguments": args]
        return try JSONSerialization.data(withJSONObject: ["id": id, "jsonrpc": "2.0", "method": "tools/call", "params": params] as Object)
    }

    private func result(_ data: Data, error: Bool) throws -> Object {
        let response = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? Object)
        let result = try XCTUnwrap(response["result"] as? Object)
        let blocks = try XCTUnwrap(result["content"] as? [[String: String]])
        let text = try XCTUnwrap(blocks.first?["text"])
        XCTAssertEqual(result["isError"] as? Bool, error, text)
        if error { return [:] }
        let value = try XCTUnwrap(result["structuredContent"] as? Object)
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? Object)
        XCTAssertEqual(decoded as NSDictionary, value as NSDictionary)
        return value
    }

    @MainActor @discardableResult
    private func call(_ name: String, _ args: Object = [:], error: Bool = false) async throws -> Object {
        let server = trainer
        let input = try request(name, args)
        let reply = await Task.detached { server.handle(input) }.value
        return try result(XCTUnwrap(reply), error: error)
    }

    private func guardFields(_ draft: Object, _ extras: Object = [:]) throws -> Object {
        var fields = extras
        fields["session_id"] = try XCTUnwrap(draft["session_id"] as? String)
        fields["revision"] = try XCTUnwrap(draft["revision"] as? Int)
        return fields
    }

    @MainActor
    func testSessionAndRideIsolation() async throws {
        let session = DesignerSession(kit: .standard, level: 2, bridge: designer)
        defer { session.stop() }
        try await call("designer_read", error: true)
        let ride = Ride(rider: Rider(name: "not-shared"), source: .demo, mode: .free)
        let frame = CoachFrame(ride: ride, id: UUID())
        try trainer.publish(frame)
        try await call("designer_catalog", error: true)
        session.start(save: { _ in XCTFail("Unrequested save"); return false }, preview: { _, _ in nil })
        XCTAssertTrue(session.available)
        let first = try await call("designer_read")
        let bytes = try JSONSerialization.data(withJSONObject: first)
        let text = String(decoding: bytes, as: UTF8.self)
        XCTAssertFalse(text.contains("not-shared"))
        XCTAssertFalse(text.contains(frame.id.uuidString))
        XCTAssertFalse(text.contains(home.path))
        XCTAssertNil(first["power"])
        XCTAssertNil(first["ftp"])
        XCTAssertEqual(trainer.current()?.id, frame.id)
        trainer.clear()
        try await call("ride_stats", error: true)
        try await call("designer_read")
        try await call("designer_read", ["path": "ignored"], error: true)
        let stale = try guardFields(first, ["changes": ["jersey": "mint"]])
        session.draft.helmet = .pearl
        try await call("designer_patch", stale, error: true)
        XCTAssertEqual(session.draft.jersey, .ember)
        let second = try await call("designer_read")
        XCTAssertEqual(second["revision"] as? Int, 1)
        let previous = try guardFields(second)
        try await call("designer_reset", previous.merging(["revision": true]) { _, b in b }, error: true)
        session.stop()
        try await call("designer_read", error: true)
        session.start(save: { _ in false }, preview: { _, _ in nil })
        try await call("designer_reset", previous, error: true)
        // The original guard and the new session both have revision zero.
        try await call("designer_patch", stale, error: true)
        let fresh = try await call("designer_read")
        XCTAssertNotEqual(first["session_id"] as? String, fresh["session_id"] as? String)
        session.stop()
        XCTAssertFalse(session.available)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cache.appendingPathComponent("Designer").path), [])
    }

    @MainActor
    func testSupersededGarageCannotClearNewSession() async throws {
        let old = DesignerSession(kit: .standard, level: 2, bridge: designer)
        let current = DesignerSession(kit: .standard, level: 3, bridge: designer)
        old.start(save: { _ in false }, preview: { _, _ in nil })
        defer { old.stop(); current.stop() }
        let previous = try await call("designer_read")
        var saved: RiderKit?
        current.start(save: { saved = $0; return true }, preview: { _, _ in nil })
        old.stop()
        try await call("designer_equip", guardFields(previous), error: true)
        let pending = try await call("designer_read")
        XCTAssertEqual(pending["level"] as? Int, 3)
        try await call("designer_preview", guardFields(pending, ["view": "bike"]), error: true)
        try await call("designer_preview", guardFields(pending, ["view": "studio"]), error: true)
        XCTAssertNil(saved)
        current.draft.helmet = .mint
        let beforeSave = try await call("designer_read")
        XCTAssertTrue(current.equip())
        XCTAssertEqual(saved?.helmet, .mint)
        try await call("designer_reset", guardFields(beforeSave), error: true)
        current.draft.helmet = .ink
        let latest = try await call("designer_read")
        try await call("designer_reset", guardFields(latest))
        XCTAssertEqual(current.draft, saved)
    }

    @MainActor
    func testAtomicPatchCatalogAndEquip() async throws {
        let session = DesignerSession(kit: .standard, level: 1, bridge: designer)
        var equipped: [RiderKit] = []
        var accept = false
        session.start(save: { kit in
            if accept { equipped.append(kit) }
            return accept
        }, preview: { _, _ in nil })
        defer { session.stop() }
        for section in ["jersey", "rider", "bike"] {
            let catalog = try await call("designer_catalog", ["section": section])
            let fields = try XCTUnwrap(catalog["fields"] as? [Object])
            XCTAssertFalse(fields.isEmpty)
            XCTAssertTrue(fields.allSatisfy { $0["section"] as? String == section })
            XCTAssertEqual(catalog["presets"] as? [String], DesignCatalog.presets.keys.sorted())
        }
        try await call("designer_catalog", ["section": "outside"], error: true)
        var draft = try await call("designer_read")
        for invalid in [["unknown": "foo"], ["jersey": "mint", "hair": "missing"],
                        ["frameColor": "#1"], ["frameLogo": "mask:AAA="], ["jerseyName": "Line\nBreak"]] {
            try await call("designer_patch", guardFields(draft, ["changes": invalid]), error: true)
            XCTAssertEqual(session.draft, .standard)
        }
        try await call("designer_patch", guardFields(draft, ["changes": ["jerseyNumber": 1]]), error: true)
        try await call("designer_patch", guardFields(draft, ["preset": "missing"]), error: true)
        let mask = "mask:" + Data(repeating: 0x55, count: 128).base64EncodedString()
        let edits = ["clubBike": "brff", "jersey": "mint", "hair": "Crop", "frameLogo": mask,
                     "jerseyName": "TEST", "frameColor": "#afe009"]
        let args = try guardFields(draft, ["changes": edits])
        draft = try await call("designer_patch", args)
        XCTAssertEqual(session.draft.jersey, .mint)
        XCTAssertEqual(session.draft.model, .brff)
        XCTAssertEqual(session.draft.designValue("frameColor"), "#AFE009")
        XCTAssertEqual(session.draft.designValue("frameLogo"), mask)
        XCTAssertEqual(session.draft.designValue("hair"), "Crop")
        XCTAssertTrue(equipped.isEmpty)
        try await call("designer_patch", args, error: true)
        try await call("designer_equip", guardFields(draft), error: true)
        XCTAssertEqual(draft["equipped"] as? Bool, false)
        accept = true
        draft = try await call("designer_equip", guardFields(draft))
        XCTAssertEqual(draft["equipped"] as? Bool, true)
        XCTAssertEqual(equipped, [session.draft])
        draft = try await call("designer_patch", guardFields(draft, ["changes": ["frameColor": "", "jersey": "gold"]]))
        XCTAssertNil(session.draft.designValue("frameColor"))
        XCTAssertEqual(draft["unlocked"] as? Bool, false)
        try await call("designer_equip", guardFields(draft), error: true)
        XCTAssertEqual(equipped.count, 1)
        draft = try await call("designer_reset", guardFields(draft))
        XCTAssertEqual(session.draft, equipped.first)
        for preset in DesignCatalog.presets.keys.sorted() {
            draft = try await call("designer_patch", guardFields(draft, ["preset": preset, "changes": ["jerseyColor": "#113355"]]))
            XCTAssertEqual(session.draft.designValue("jerseyColor"), "#113355")
            XCTAssertEqual(session.draft.designValue("groupset"), DesignCatalog.presets[preset]?["groupset"])
        }
        XCTAssertEqual(equipped.count, 1)
    }

    @MainActor
    func testExecutableStdioPreviewRoundTrip() async throws {
        let session = DesignerSession(kit: .standard, level: 2, bridge: designer)
        var views: [String] = []
        session.start(save: { _ in false }, preview: { kit, view in
            XCTAssertEqual(kit.jersey, .mint)
            views.append(view)
            return Self.png
        })
        defer { session.stop() }
        let current = try await call("designer_read")
        let patch = try guardFields(current, ["changes": ["jersey": "mint"]])
        var next = try guardFields(current)
        next["revision"] = 1
        var lines = [
            Data(#"{"jsonrpc":"2.0","id":10,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}"#.utf8),
            Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8),
            Data(#"{"jsonrpc":"2.0","id":11,"method":"tools/list"}"#.utf8),
            try request("designer_patch", patch, id: 12)
        ]
        for (index, view) in ["jersey", "rider", "bike"].enumerated() {
            next["view"] = view
            lines.append(try request("designer_preview", next, id: 13 + index))
        }
        let input = lines.reduce(Data()) { $0 + $1 + Data([10]) }
        let executable = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("openballern")
        let root = home.path
        // The child has a disposable cache root. Only guarded calls carrying
        // this fixture's synthetic session ID are sent to its Garage listener.
        let output = try await Task.detached {
            let process = Process()
            process.executableURL = executable
            process.arguments = ["--mcp"]
            process.environment = ["HOME": root, "CFFIXED_USER_HOME": root]
            let reader = Pipe(), writer = Pipe()
            process.standardInput = writer
            process.standardOutput = reader
            process.standardError = FileHandle.nullDevice
            try process.run()
            try writer.fileHandleForWriting.write(contentsOf: input)
            try writer.fileHandleForWriting.close()
            let data = try reader.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw CocoaError(.executableRuntimeMismatch) }
            return data
        }.value
        let replies = output.split(separator: 10).map { Data($0) }
        XCTAssertEqual(replies.count, 6)
        guard replies.count == 6 else { return }
        let listing = try XCTUnwrap(JSONSerialization.jsonObject(with: replies[1]) as? Object)
        let listed = try XCTUnwrap(listing["result"] as? Object)
        let names = try XCTUnwrap(listed["tools"] as? [Object]).compactMap { $0["name"] as? String }
        XCTAssertEqual(Set(names), ["ride_stats", "show_hint", "clear_hint", "designer_catalog", "designer_read",
                                     "designer_preview", "designer_patch", "designer_equip", "designer_reset",
                                     "bike_computer_read", "bike_computer_save", "hud_read", "hud_save",
                                     "shifting_read", "shifting_propose", "shifting_rate",
                                     "hardware_guide", "hardware_status", "hardware_scan", "hardware_prepare", "hardware_submit"])
        let patched = try result(replies[2], error: false)
        XCTAssertEqual(patched["revision"] as? Int, 1)
        XCTAssertEqual(session.draft.jersey, .mint)
        for data in replies.dropFirst(3) {
            let response = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? Object)
            let result = try XCTUnwrap(response["result"] as? Object)
            let blocks = try XCTUnwrap(result["content"] as? [[String: String]])
            XCTAssertEqual(blocks.last?["type"], "image")
            XCTAssertEqual(blocks.last?["mimeType"], "image/png")
            XCTAssertEqual(blocks.last?["data"], Self.png.base64EncodedString())
        }
        XCTAssertEqual(views, ["jersey", "rider", "bike"])
    }
}
