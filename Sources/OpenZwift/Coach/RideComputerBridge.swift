import Combine
import CoreFoundation
import Foundation

/// A separate local endpoint for page configuration. No ride or sensor data
/// is passed to the stdio process.
struct RideComputerBridge {
    typealias Object = [String: Any]
    let port: LocalToolPort

    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("OpenZwift/Computer")) {
        port = LocalToolPort(directory: directory, channelPrefix: "org.openzwift.computer",
                             inactive: "Open Settings → Bike computer in openballern first.",
                             timeout: "Bike computer did not answer. Check bike_computer_read before retrying.")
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
        func tool(_ name: String, _ detail: String, _ args: Object = [:]) -> Object {
            ["name": name, "description": detail + " Requires the open Bike computer editor on Mac.",
             "inputSchema": ["type": "object", "properties": args, "required": args.keys.sorted(),
                             "additionalProperties": false] as Object,
             "annotations": ["readOnlyHint": args.isEmpty, "destructiveHint": !args.isEmpty, "openWorldHint": false]]
        }
        return [
            tool("bike_computer_read", "Read the four draft and saved pages, layout positions, metric IDs, session_id and revision. No live values."),
            tool("bike_computer_save", "Save one or more complete pages together, only when requested. Use the latest bike_computer_read guards. Supply one metric per position in layout order. Omit name to keep the draft name.", changes)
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
    @Published var index: Int
    @Published private(set) var available = false
    private let settings: RideHUDSettings
    private let bridge: RideComputerBridge
    private var port: CFMessagePort?
    private var nonce = UUID()
    private var revision = 0

    init(settings: RideHUDSettings, bridge: RideComputerBridge = .init()) {
        self.settings = settings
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
        guard settings.save(pages) else { return false }
        settings.page = RideComputerPage.editable[index]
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

    private func run(_ name: String, _ args: Object) -> Object {
        let fail = LocalToolPort.failure
        if name == "bike_computer_read", args.isEmpty { return snapshot() }
        guard name == "bike_computer_save", Set(args.keys) == ["session_id", "revision", "pages"] else {
            return fail("Unknown bike computer tool or arguments.")
        }
        func integer(_ value: Any?) -> Int? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            return Int(exactly: number.doubleValue)
        }
        guard args["session_id"] as? String == nonce.uuidString, integer(args["revision"]) == revision else {
            return fail("The editor changed. Read bike_computer_read again before saving.")
        }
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
}
