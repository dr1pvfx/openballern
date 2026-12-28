import XCTest
@testable import OpenZwift

final class RideComputerBridgeTests: XCTestCase {
    private typealias Object = [String: Any]
    private let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var bridge: RideComputerBridge { RideComputerBridge(directory: cache) }

    override func tearDown() {
        try? FileManager.default.removeItem(at: cache)
        super.tearDown()
    }

    @MainActor @discardableResult
    private func call(_ name: String, _ arguments: Any = Object(), error: Bool = false) async throws -> Object {
        let server = TrainerBridge(directory: cache.appendingPathComponent("Trainer"), computer: bridge)
        let request: Object = ["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                               "params": ["name": name, "arguments": arguments] as Object]
        let input = try JSONSerialization.data(withJSONObject: request)
        let output = await Task.detached { server.handle(input) }.value
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(output)) as? Object)
        let result = try XCTUnwrap(reply["result"] as? Object)
        XCTAssertEqual(result["isError"] as? Bool, error, String(describing: result["content"]))
        if error { return [:] }
        let value = try XCTUnwrap(result["structuredContent"] as? Object)
        let content = try XCTUnwrap(result["content"] as? [[String: String]])
        let message = try XCTUnwrap(content.first?["text"])
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(message.utf8)) as? Object)
        XCTAssertEqual(value as NSDictionary, decoded as NSDictionary)
        return value
    }

    private func edit(_ snapshot: Object, _ pages: [Object]) throws -> Object {
        ["session_id": try XCTUnwrap(snapshot["session_id"] as? String),
         "revision": try XCTUnwrap(snapshot["revision"] as? Int), "pages": pages]
    }

    @MainActor
    func testTransparencyIsGuardedAndAtomicWithOtherHUDSettings() async throws {
        let settings = RideHUDSettings(defaults: nil)
        let editor = ComputerSession(settings: settings, bridge: bridge)
        editor.start()
        defer { editor.stop() }
        let initial = try await call("hud_read")
        XCTAssertEqual(initial["default_transparency"] as? Int, 36)
        editor.hud.transparency = 69
        editor.hud.topLeft = HUDFields(layout: .single, fields: [.averagePower])
        editor.hud.bindings["padX"] = .camera
        let draft = try await call("hud_read")
        XCTAssertEqual(draft["transparency"] as? Int, 69)
        XCTAssertEqual(draft["saved_transparency"] as? Int, 36)
        var patch: Object = ["session_id": try XCTUnwrap(draft["session_id"]),
                             "revision": try XCTUnwrap(draft["revision"]),
                             "bindings": ["key.t": "increaseTransparency"]]
        for bad: Any in [true, -1, 101, 42.5, "12", NSNull()] {
            patch["transparency"] = bad
            try await call("hud_save", patch, error: true)
        }
        XCTAssertEqual(settings.hud, HUDConfiguration())
        patch.removeValue(forKey: "transparency")
        var result = try await call("hud_save", patch)
        XCTAssertEqual(result["transparency"] as? Int, 69)
        XCTAssertEqual(result["saved_transparency"] as? Int, 36)
        patch.removeValue(forKey: "bindings")
        for value in [0, 100, 54] {
            patch["transparency"] = value
            try await call("hud_save", patch, error: true) // Stale revision
            patch["revision"] = try XCTUnwrap(result["revision"])
            result = try await call("hud_save", patch)
            XCTAssertEqual(result["transparency"] as? Int, value)
            XCTAssertEqual(result["saved_transparency"] as? Int, value)
            XCTAssertEqual(settings.hud.transparency, value)
            XCTAssertEqual(settings.hud.bindings["key.t"], .increaseTransparency)
            XCTAssertNil(settings.hud.bindings["padX"])
            XCTAssertEqual(settings.hud.topLeft, HUDPanel.topLeft.preset)
            XCTAssertEqual(editor.hud.bindings["padX"], .camera)
            XCTAssertEqual(editor.hud.topLeft.fields, [.averagePower])
        }
    }

    @MainActor
    func testHUDToolsShareRevisionAndSaveOnlyRequestedPanelsAndInputs() async throws {
        let suite = "HUDTools-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = RideHUDSettings(defaults: defaults)
        let editor = ComputerSession(settings: settings, bridge: bridge)
        defer { editor.stop() }
        try await call("hud_read", error: true)
        editor.start()
        let initial = try await call("hud_read")
        let pageSnapshot = try await call("bike_computer_read")
        XCTAssertEqual((initial["inputs"] as? [String: String])?["padA"], RideButton.padA.label)
        XCTAssertEqual((initial["actions"] as? [String: String])?["nextPage"], "Next page")
        XCTAssertEqual((initial["panels"] as? Object)?.count, 3)
        XCTAssertNil(initial["watts"])
        var patch: Object = [
            "session_id": try XCTUnwrap(initial["session_id"]), "revision": 0,
            "panels": ["topLeft": ["layout": "focus", "fields": ["averagePower", "heart", "cadence"]] as Object,
                       "topCenter": ["layout": "split", "fields": ["speed", "heartChange"]] as Object],
            "bindings": ["clickPlus": "nextPage", "key.1": "page1", "padY": "expandGraph"]
        ]
        editor.hud.stats = HUDFields(layout: .single, fields: [.distance])
        editor.hud.bindings["padX"] = .camera
        try await call("hud_save", patch, error: true)
        let fresh = try await call("hud_read")
        patch["revision"] = try XCTUnwrap(fresh["revision"])
        for bad in [["padY": "unrecognized"], ["key.escape": "camera"], ["notAButton": "pause"]] {
            var broken = patch
            broken["bindings"] = bad
            try await call("hud_save", broken, error: true)
        }
        for bad: Object in [["layout": "classic", "fields": ["speed", "grade", "cadence", "elapsed", "work"]],
                            ["layout": "single", "fields": ["bogus"]], ["layout": "focus", "fields": ["heart"]]] {
            var broken = patch
            broken["panels"] = ["topCenter": bad]
            try await call("hud_save", broken, error: true)
        }
        XCTAssertEqual(settings.hud, HUDConfiguration())
        let result = try await call("hud_save", patch)
        let stored = RideHUDSettings(defaults: defaults)
        XCTAssertEqual(stored.hud.topLeft.fields, [.averagePower, .heart, .cadence])
        XCTAssertEqual(stored.hud.topCenter.layout, .split)
        XCTAssertEqual(stored.hud.stats, HUDPanel.stats.preset)
        XCTAssertEqual(stored.mappedButtons, [.padY, .clickPlus])
        XCTAssertEqual(stored.hud.bindings["key.1"], .page1)
        XCTAssertEqual(editor.hud.stats.fields, [.distance])
        XCTAssertEqual(editor.hud.bindings["padX"], .camera)
        XCTAssertEqual(settings.page, .rider)
        try await call("hud_save", patch, error: true)
        try await call("bike_computer_save", edit(pageSnapshot, [["page": 1, "layout": "single", "fields": ["speed"]]]), error: true)
        patch["revision"] = try XCTUnwrap(result["revision"])
        patch.removeValue(forKey: "panels")
        patch["bindings"] = ["clickPlus": "default"]
        try await call("hud_save", patch)
        XCTAssertNil(settings.hud.bindings["clickPlus"])
        XCTAssertEqual(settings.mappedButtons, [.padY])
        XCTAssertNil(editor.hud.bindings["clickPlus"])
    }

    @MainActor
    func testReadAndAtomicSaveAcrossLocalPortWithoutCoaching() async throws {
        let suite = "ComputerBridge-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = RideHUDSettings(defaults: defaults)
        let editor = ComputerSession(settings: settings, bridge: bridge)
        defer { editor.stop() }
        try await call("bike_computer_read", error: true)
        editor.start()
        XCTAssertTrue(editor.available)
        let initial = try await call("bike_computer_read")
        XCTAssertEqual((initial["pages"] as? [Object])?.count, 4)
        XCTAssertEqual((initial["metrics"] as? [String: String])?.count, ComputerMetric.allCases.count)
        XCTAssertEqual((initial["layouts"] as? [String: [String]])?["focus"], ["Left", "Top right", "Bottom right"])
        XCTAssertEqual(Set(initial.keys), ["pages", "saved_pages", "metrics", "layouts", "session_id", "revision"])
        let items: [Object] = [
            ["page": 2, "layout": "focus", "fields": ["power5min", "cadence5min", "heartChange"], "name": "Intervals"],
            ["page": 4, "layout": "split", "fields": ["averagePower", "averageHeart"]]
        ]
        let stale = try edit(initial, items)
        editor.current.name = "My draft"
        try await call("bike_computer_save", stale, error: true)
        let fresh = try await call("bike_computer_read")
        let patch = try edit(fresh, items)
        let result = try await call("bike_computer_save", patch)
        XCTAssertEqual((result["revision"] as? Int), 2)
        XCTAssertEqual(settings.pages[1], ComputerPage(name: "Intervals", layout: .focus,
                                                       fields: [.power5min, .cadence5min, .heartChange]))
        XCTAssertEqual(settings.pages[3].layout, .split)
        XCTAssertEqual(settings.pages[3].name, "Power")
        XCTAssertEqual(settings.pages[0], ComputerPage.presets[0])
        XCTAssertEqual(editor.pages[0].name, "My draft")
        XCTAssertEqual(editor.pages[1], settings.pages[1])
        XCTAssertEqual(RideHUDSettings(defaults: defaults).pages, settings.pages)
        try await call("bike_computer_save", patch, error: true)
        let drafts = try XCTUnwrap(result["pages"] as? [Object])
        let applyDraft = try edit(result, [drafts[0]])
        let applied = try await call("bike_computer_save", applyDraft)
        XCTAssertEqual(applied["revision"] as? Int, 3)
        XCTAssertEqual(settings.pages[0].name, "My draft")
        try await call("bike_computer_save", applyDraft, error: true)
        let beforeClose = try edit(applied, items)
        editor.stop()
        try await call("bike_computer_read", error: true)
        editor.start()
        try await call("bike_computer_save", beforeClose, error: true)
        let reopened = try await call("bike_computer_read")
        XCTAssertNotEqual(reopened["session_id"] as? String, result["session_id"] as? String)
    }

    @MainActor
    func testRejectsInvalidOrDuplicatePagesWithoutPartialWrites() async throws {
        let settings = RideHUDSettings(defaults: nil)
        let editor = ComputerSession(settings: settings, bridge: bridge)
        editor.start()
        defer { editor.stop() }
        try await call("bike_computer_read", ["unexpected": "field"], error: true)
        try await call("bike_computer_read", [1], error: true)
        let initial = try await call("bike_computer_read")
        let first: Object = ["page": 4, "layout": "single", "fields": ["work"]]
        let invalid: [Object] = [
            first, ["page": true, "layout": "single", "fields": ["power"]],
            ["page": 0, "layout": "single", "fields": ["power"]],
            ["page": 5, "layout": "single", "fields": ["power"]],
            ["page": 2, "layout": "unknown", "fields": ["power"]],
            ["page": 2, "layout": "single", "fields": ["unknown"]],
            ["page": 2, "layout": "grid", "fields": ["power"]],
            ["page": 2, "layout": "single", "fields": ["power"], "extra": 1],
            ["page": 2, "layout": "single", "fields": ["power"], "name": "  "],
            ["page": 2, "layout": "single", "fields": ["power"], "name": "Page\nTwo"]
        ]
        for item in invalid {
            try await call("bike_computer_save", edit(initial, [first, item]), error: true)
        }
        try await call("bike_computer_save", edit(initial, []), error: true)
        var args = try edit(initial, [first])
        args["revision"] = false
        try await call("bike_computer_save", args, error: true)
        XCTAssertEqual(settings.pages, ComputerPage.presets)
        XCTAssertEqual(editor.pages, ComputerPage.presets)
        let current = try await call("bike_computer_read")
        XCTAssertEqual(current["revision"] as? Int, 0)
    }
}
