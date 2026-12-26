import Combine
import CoreFoundation
import Foundation

/// A separate local endpoint for page, HUD and control configuration. No ride or sensor data
/// is passed to the stdio process.
struct RideComputerBridge {
    typealias Object = [String: Any]
    let port: LocalToolPort

    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("OpenZwift/Computer")) {
        port = LocalToolPort(directory: directory, channelPrefix: "org.openzwift.computer",
                             inactive: "Open Settings → Bike computer in openballern first.",
                             timeout: "Bike computer did not answer. Read the current settings before retrying.")
    }

    static var tools: [Object] {
        let properties: Object = [
            "page": ["type": "integer", "minimum": 1, "maximum": 4] as Object,
            "name": ["type": "string", "minLength": 1, "maxLength": ComputerPage.nameLimit] as Object,
            "layout": ["type": "string", "enum": ComputerLayout.allCases.map(\.rawValue)] as Object,
            "fields": ["type": "array", "minItems": 1, "maxItems": 4, "items": [
                "type": "string", "enum": ComputerMetric.allCases.map(\.rawValue)
            ] as Object] as Object
        ]
        let page: Object = ["type": "object", "properties": properties, "required": ["page", "layout", "fields"],
                            "additionalProperties": false]
        let changes: Object = [
            "session_id": ["type": "string"], "revision": ["type": "integer", "minimum": 0] as Object,
            "pages": ["type": "array", "minItems": 1, "maxItems": 4, "items": page] as Object
        ]
        let panels = Dictionary(uniqueKeysWithValues: HUDPanel.allCases.map { panel in
            let layouts = panel.layouts.map(\.rawValue)
            let fields: Object = ["type": "array", "minItems": 1, "maxItems": 5,
                                  "items": ["type": "string", "enum": ComputerMetric.allCases.map(\.rawValue)] as Object]
            let schema: Object = ["layout": ["type": "string", "enum": layouts] as Object, "fields": fields]
            return (panel.rawValue, ["type": "object", "properties": schema, "required": ["layout", "fields"],
                                     "additionalProperties": false] as Object)
        })
        let bindings: Object = [
            "type": "object", "minProperties": 1,
            "propertyNames": ["enum": RideControl.inputs.keys.sorted()],
            "additionalProperties": ["type": "string", "enum": RideAction.allCases.filter(\.supported).map(\.rawValue) + ["default"]] as Object
        ]
        let hud: Object = [
            "session_id": ["type": "string"], "revision": ["type": "integer", "minimum": 0] as Object,
            "panels": ["type": "object", "minProperties": 1, "properties": panels, "additionalProperties": false] as Object,
            "transparency": ["type": "integer", "minimum": 0, "maximum": 100,
                             "description": "HUD background transparency in percent. 0 is opaque and 100 is clear."] as Object,
            "bindings": bindings
        ]
        func tool(_ name: String, _ detail: String, _ args: Object = [:], required: [String]? = nil) -> Object {
            ["name": name, "description": detail + " Requires the open Bike computer editor on Mac.",
             "inputSchema": ["type": "object", "properties": args, "required": required ?? args.keys.sorted(),
                             "additionalProperties": false] as Object,
             "annotations": ["readOnlyHint": args.isEmpty, "destructiveHint": !args.isEmpty, "openWorldHint": false]]
        }
        return [
            tool("bike_computer_read", "Read the four draft and saved pages, layout positions, metric IDs, session_id and revision. No live values."),
            tool("bike_computer_save", "Save one or more complete pages together, only when requested. Use the latest bike_computer_read guards. Supply one metric per position in layout order. Omit name to keep the draft name.", changes),
            tool("hud_read", "Read the top left, top center and Stats layouts, background transparency, metric catalog, controller and keyboard inputs, supported actions, saved values and current draft. No live ride data."),
            tool("hud_save", "Save HUD panels, transparency (0–100 percent) or ride control bindings. Use latest hud_read guards. Each supplied panel needs a layout and one field per position. Map input IDs to action IDs or default to restore. Changes apply together and do not execute actions.", hud, required: ["session_id", "revision"])
        ]
    }
}

/// A single draft is shared between the sheet and the local MCP listener.
/// Only explicit saves reach the HUD. A remote save preserves unrelated drafts.
@MainActor
final class ComputerSession: ObservableObject, Identifiable {
    @Published private(set) var pages: [ComputerPage] {
        didSet { if oldValue != pages { revision += 1 } }
    }
    @Published var section: EditorSection
    @Published var hud: HUDConfiguration {
        didSet { if oldValue != hud { revision += 1 } }
    }
    let startSlot: Int?
    @Published var index: Int
    @Published private(set) var available = false
    private let settings: RideHUDSettings
    private let bridge: RideComputerBridge
    private var port: CFMessagePort?
    private var nonce = UUID()
    private var revision = 0

    init(settings: RideHUDSettings, bridge: RideComputerBridge = .init(),
         section: EditorSection = .pages, slot: Int? = nil) {
        self.settings = settings
        self.section = section
        startSlot = slot
        hud = settings.hud
        self.bridge = bridge
        pages = settings.pages
        index = settings.page.index ?? 0
    }

    var current: ComputerPage {
        get { pages[index] }
        set { pages[index] = newValue }
    }

    func resetPage() { current = ComputerPage.presets[index] }

    @discardableResult
    func save() -> Bool {
        guard hud.valid, settings.save(pages), settings.saveHUD(hud) else { return false }
        if section == .pages { settings.page = RideComputerPage.editable[index] }
        revision += 1
        return true
    }

    func start() {
        #if os(macOS)
        stop()
        nonce = UUID()
        let id = nonce
        guard let listener = bridge.port.listen(nonce: id, handle: { [weak self] name, args in
            guard let self, self.available, self.nonce == id, self.bridge.port.current == id else {
                return LocalToolPort.failure("Bike computer editor closed.")
            }
            return self.run(name, args)
        }) else { return }
        do {
            try bridge.port.publish(id)
            port = listener
            available = true
        } catch { CFMessagePortInvalidate(listener) }
        #endif
    }

    func stop() {
        if let port {
            CFMessagePortInvalidate(port)
            bridge.port.withdraw(nonce)
            self.port = nil
        }
        available = false
    }

    deinit {
        if let port {
            CFMessagePortInvalidate(port)
            bridge.port.withdraw(nonce)
        }
    }

    private typealias Object = RideComputerBridge.Object

    private func snapshot() -> Object {
        func describe(_ pages: [ComputerPage]) -> [Object] {
            pages.enumerated().map { index, page in
                ["page": index + 1, "name": page.name, "layout": page.layout.rawValue,
                 "fields": page.fields.map(\.rawValue)]
            }
        }
        let layouts = Dictionary(uniqueKeysWithValues: ComputerLayout.allCases.map { ($0.rawValue, $0.positions) })
        let metrics = Dictionary(uniqueKeysWithValues: ComputerMetric.allCases.map { ($0.rawValue, $0.info.title) })
        return LocalToolPort.success(["session_id": nonce.uuidString, "revision": revision, "layouts": layouts,
                                      "metrics": metrics, "pages": describe(pages), "saved_pages": describe(settings.pages)])
    }

    private func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return Int(exactly: number.doubleValue)
    }

    private func run(_ name: String, _ args: Object) -> Object {
        let fail = LocalToolPort.failure
        if name == "bike_computer_read", args.isEmpty { return snapshot() }
        if name == "hud_read", args.isEmpty { return hudSnapshot() }
        guard name == "hud_save" || (name == "bike_computer_save" && Set(args.keys) == ["session_id", "revision", "pages"]) else {
            return fail("Unknown bike computer tool or arguments.")
        }
        guard args["session_id"] as? String == nonce.uuidString, integer(args["revision"]) == revision else {
            return fail("The editor changed. Read the current settings again before saving.")
        }
        if name == "hud_save" { return saveHUD(args) }
        guard let changes = args["pages"] as? [Object], (1...pages.count).contains(changes.count) else {
            return fail("Supply one to four pages.")
        }
        var saved = settings.pages
        var edited = pages
        var seen = Set<Int>()
        for change in changes {
            guard Set(change.keys).isSubset(of: ["page", "name", "layout", "fields"]),
                  let number = integer(change["page"]), (1...pages.count).contains(number), seen.insert(number).inserted,
                  let format = change["layout"] as? String, let layout = ComputerLayout(rawValue: format),
                  let ids = change["fields"] as? [String], ids.count == layout.count,
                  let title = (change["name"] ?? pages[number - 1].name) as? String else {
                return fail("Check page numbers, name, layout and field count. Use each page only once.")
            }
            let page = ComputerPage(name: title, layout: layout, fields: ids.compactMap(ComputerMetric.init(rawValue:)))
            guard page.valid else { return fail("Check page names and metric IDs against bike_computer_read.") }
            saved[number - 1] = page
            edited[number - 1] = page
        }
        guard settings.save(saved) else { return fail("Could not save bike computer pages.") }
        if edited == pages { revision += 1 }
        pages = edited
        return snapshot()
    }

    private func hudSnapshot() -> Object {
        func describe(_ config: HUDConfiguration) -> Object {
            var result: Object = [:]
            for panel in HUDPanel.allCases {
                result[panel.rawValue] = ["layout": config[panel].layout.rawValue,
                                          "fields": config[panel].fields.map(\.rawValue)] as Object
            }
            return result
        }
        let layouts = Dictionary(uniqueKeysWithValues: HUDLayout.allCases.map { ($0.rawValue, $0.positions) })
        let options = Dictionary(uniqueKeysWithValues: HUDPanel.allCases.map { ($0.rawValue, $0.layouts.map(\.rawValue)) })
        let metrics = Dictionary(uniqueKeysWithValues: ComputerMetric.allCases.map { ($0.rawValue, $0.info.title) })
        let actions = Dictionary(uniqueKeysWithValues: RideAction.allCases.filter(\.supported).map { ($0.rawValue, $0.title) })
        let standard = Dictionary(uniqueKeysWithValues: RideControl.inputs.keys.map { ($0, RideControl.standard($0)) })
        return LocalToolPort.success([
            "session_id": nonce.uuidString, "revision": revision, "layout_positions": layouts,
            "panel_layouts": options, "metrics": metrics, "panels": describe(hud), "saved_panels": describe(settings.hud),
            "transparency": hud.transparency, "saved_transparency": settings.hud.transparency,
            "default_transparency": HUDConfiguration.defaultTransparency,
            "inputs": RideControl.inputs, "defaults": standard, "actions": actions,
            "bindings": hud.bindings.mapValues(\.rawValue), "saved_bindings": settings.hud.bindings.mapValues(\.rawValue)
        ])
    }

    private func saveHUD(_ args: Object) -> Object {
        let fail = LocalToolPort.failure
        guard Set(args.keys).isSubset(of: ["session_id", "revision", "panels", "bindings", "transparency"]),
              args.count > 2 else { return fail("Supply panels, bindings or transparency.") }
        var saved = settings.hud
        var edited = hud
        if let raw = args["transparency"] {
            guard let value = integer(raw), (0...100).contains(value) else {
                return fail("Transparency must be a whole percentage from 0 to 100.")
            }
            saved.transparency = value
            edited.transparency = value
        }
        if let raw = args["panels"] {
            guard let panels = raw as? [String: Object], !panels.isEmpty else { return fail("Supply one or more HUD panels.") }
            for (key, value) in panels {
                guard let panel = HUDPanel(rawValue: key), Set(value.keys) == ["layout", "fields"],
                      let layout = (value["layout"] as? String).flatMap(HUDLayout.init(rawValue:)),
                      let ids = value["fields"] as? [String], ids.count == layout.positions.count else {
                    return fail("Check the panel, layout and number of fields in hud_read.")
                }
                let config = HUDFields(layout: layout, fields: ids.compactMap(ComputerMetric.init(rawValue:)))
                guard config.valid(for: panel) else { return fail("Invalid metric ID or unsupported layout for \(key).") }
                saved[panel] = config
                edited[panel] = config
            }
        }
        if let raw = args["bindings"] {
            guard let bindings = raw as? [String: String], !bindings.isEmpty else { return fail("Supply input and action IDs.") }
            for (key, value) in bindings {
                let action = RideAction(rawValue: value)
                guard RideControl.inputs[key] != nil, value == "default" || action?.supported == true else {
                    return fail("Unknown input or action. Check hud_read.")
                }
                saved.bindings[key] = action
                edited.bindings[key] = action
            }
        }
        guard settings.saveHUD(saved) else { return fail("Could not save HUD settings.") }
        if edited == hud { revision += 1 }
        hud = edited
        return hudSnapshot()
    }
}
