import Foundation
import Combine
import CoreFoundation

/// The stdio process passes design calls to the current Garage over a local
/// Mach message port. Only its random endpoint name goes in a private cache.
/// Drafts, PNGs and replies remain in memory. There is no polling timer.
struct DesignerBridge {
    typealias Object = [String: Any]
    fileprivate let port: LocalToolPort
    fileprivate static let sections = ["jersey", "rider", "bike"]

    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("OpenZwift/Designer")) {
        port = LocalToolPort(directory: directory, channelPrefix: "org.openzwift.garage",
                             inactive: "Open the Garage in openballern and try again.",
                             timeout: "Garage did not answer. Check designer_read before retrying.")
    }

    static var tools: [Object] {
        let session: Object = ["type": "string", "description": "session_id returned by designer_read"]
        let revision: Object = ["type": "integer", "minimum": 0, "description": "Latest revision of this draft"]
        let section: Object = ["type": "string", "enum": sections]
        let changes: Object = [
            "type": "object", "minProperties": 1, "maxProperties": DesignCatalog.fields.count,
            "additionalProperties": ["type": "string", "maxLength": 512] as Object,
            "description": "Field keys and strings from designer_catalog, across any sections. Empty strings reset individual fields."
        ]
        let preset: Object = ["type": "string", "enum": DesignCatalog.presets.keys.sorted()]
        func tool(_ name: String, _ detail: String, guarded: Bool = false,
                  properties: Object = [:], required: [String] = [], writes: Bool = false) -> Object {
            var fields = properties
            if guarded { fields["session_id"] = session; fields["revision"] = revision }
            let schema: Object = ["type": "object", "properties": fields, "additionalProperties": false,
                                  "required": required + (guarded ? ["session_id", "revision"] : [])]
            return ["name": name, "description": detail + " Requires an open Garage.",
                    "inputSchema": schema, "annotations": [
                        "readOnlyHint": !writes, "destructiveHint": writes, "openWorldHint": false
                    ]]
        }
        return [
            tool("designer_catalog", "List editable fields and choices, optionally filtered by section.",
                 properties: ["section": section]),
            tool("designer_read", "Read the live draft, session_id, revision, level and equip eligibility."),
            tool("designer_patch", "Preview a preset, changes, or both. Changes override the preset. The edit is atomic and does not equip.",
                 guarded: true, properties: ["preset": preset, "changes": changes], writes: true),
            tool("designer_preview", "Render the current draft as a PNG in the requested view.",
                 guarded: true, properties: ["view": section], required: ["view"]),
            tool("designer_reset", "Discard draft edits and restore the last equipped kit.",
                 guarded: true, writes: true),
            tool("designer_equip", "Save and equip the current unlocked draft on this rider. Use only when the user requests saving.",
                 guarded: true, writes: true)
        ]
    }

    func call(_ name: String, arguments: Object) -> Object { port.call(name, arguments: arguments) }
}

@MainActor
final class DesignerSession: ObservableObject {
    @Published var draft: RiderKit {
        didSet { if draft != oldValue { revision += 1 } }
    }
    @Published private(set) var available = false
    private var equipped: RiderKit
    private let level: Int
    private let bridge: DesignerBridge
    private var port: CFMessagePort?
    private var nonce = UUID()
    private var sessionID = UUID()
    private var revision = 0
    private var save: ((RiderKit) -> Bool)?
    private var preview: ((RiderKit, String) -> Data?)?

    init(kit: RiderKit, level: Int, bridge: DesignerBridge = .init()) {
        self.draft = kit
        self.equipped = kit
        self.level = level
        self.bridge = bridge
    }

    func start(save: @escaping (RiderKit) -> Bool, preview: @escaping (RiderKit, String) -> Data?) {
        stop()
        self.save = save
        self.preview = preview
        sessionID = UUID()
        revision = 0
        nonce = UUID()
        #if os(macOS)
        let currentNonce = nonce
        guard let port = bridge.port.listen(nonce: currentNonce, handle: { [weak self] name, args in
            guard let self, self.nonce == currentNonce else { return LocalToolPort.failure("Garage closed.") }
            return self.run(name, args)
        }) else { return }
        do {
            try bridge.port.publish(nonce)
            self.port = port
            available = true
        } catch {
            CFMessagePortInvalidate(port)
        }
        #endif
    }

    func stop() {
        if let port {
            CFMessagePortInvalidate(port)
            bridge.port.withdraw(nonce)
            self.port = nil
        }
        available = false
        save = nil
        preview = nil
    }

    deinit {
        if let port {
            CFMessagePortInvalidate(port)
            bridge.port.withdraw(nonce)
        }
    }

    @discardableResult
    func equip(using saveOverride: ((RiderKit) -> Bool)? = nil) -> Bool {
        let kit = draft
        guard kit.isUnlocked(at: level),
              (try? DesignCatalog.applying(DesignCatalog.values(kit), to: .standard)) != nil,
              (saveOverride ?? save)?(kit) == true else { return false }
        equipped = kit
        revision += 1
        return true
    }

    private typealias Object = DesignerBridge.Object

    private var snapshot: Object {
        let keys = Set(DesignCatalog.fields.map(\.key))
        let values = DesignCatalog.values(draft).filter { keys.contains($0.key) }
        return ["session_id": sessionID.uuidString, "revision": revision, "level": level,
                "requiredLevel": draft.requiredLevel, "unlocked": draft.isUnlocked(at: level),
                "equipped": draft == equipped, "values": values]
    }

    func run(_ name: String, _ args: DesignerBridge.Object) -> DesignerBridge.Object {
        let fail = LocalToolPort.failure
        guard available, bridge.port.current == nonce else { return fail("Open the Garage in openballern and try again.") }
        guard let tool = DesignerBridge.tools.first(where: { $0["name"] as? String == name }),
              let schema = tool["inputSchema"] as? Object,
              let properties = schema["properties"] as? Object,
              Set(args.keys).isSubset(of: properties.keys) else { return fail("Unknown design tool or argument.") }
        if name == "designer_catalog" {
            let section = args["section"] as? String
            guard args["section"] == nil || DesignerBridge.sections.contains(section ?? "") else {
                return fail("Choose jersey, rider or bike.")
            }
            return LocalToolPort.success(["fields": DesignCatalog.describe(section: section, level: level, kit: draft),
                                           "presets": DesignCatalog.presets.keys.sorted(), "level": level])
        }
        if name == "designer_read" { return LocalToolPort.success(snapshot) }
        guard args["session_id"] as? String == sessionID.uuidString,
              let version = args["revision"] as? NSNumber, CFGetTypeID(version) != CFBooleanGetTypeID(),
              version.compare(NSNumber(value: revision)) == .orderedSame else {
            return fail("The Garage or draft changed. Read designer_read again before editing.")
        }
        switch name {
        case "designer_patch":
            var changes: [String: String] = [:]
            if let preset = args["preset"] {
                guard let key = preset as? String, let presetValues = DesignCatalog.presets[key] else {
                    return fail("Choose a preset from designer_catalog.")
                }
                changes = presetValues
            }
            if let raw = args["changes"] {
                guard let edits = raw as? [String: String], (1...DesignCatalog.fields.count).contains(edits.count),
                      edits.allSatisfy({ $0.key.utf8.count <= 64 && $0.value.utf8.count <= 512 }) else {
                    return fail("Supply a nonempty object mapping field keys to string values.")
                }
                changes.merge(edits) { _, override in override }
            }
            guard !changes.isEmpty else { return fail("Provide a preset or changes.") }
            let keys = Set(DesignCatalog.fields.map(\.key))
            guard Set(changes.keys).isSubset(of: keys) else { return fail("Unknown field. Check designer_catalog.") }
            do {
                draft = try DesignCatalog.applying(changes, to: draft)
            } catch {
                return fail(error.localizedDescription)
            }
        case "designer_preview":
            guard let view = args["view"] as? String, DesignerBridge.sections.contains(view) else {
                return fail("Choose jersey, rider or bike.")
            }
            let state = snapshot
            guard let image = preview?(draft, view), image.count <= 6 * 1024 * 1024,
                  image.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else {
                return fail("PNG preview unavailable. Check the Garage and try again.")
            }
            return LocalToolPort.success(state, image: image)
        case "designer_reset":
            draft = equipped
        case "designer_equip":
            guard draft.isUnlocked(at: level) else { return fail("This draft requires level \(draft.requiredLevel).") }
            guard equip() else { return fail("Unable to equip this draft. Check the current rider and Garage.") }
        default:
            return fail("Unknown design tool.")
        }
        return LocalToolPort.success(snapshot)
    }
}
