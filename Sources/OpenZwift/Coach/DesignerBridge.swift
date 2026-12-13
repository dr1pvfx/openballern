import Foundation
import Combine
import CoreFoundation

/// The stdio process passes design calls to the current Garage over a local
/// Mach message port. Only its random endpoint name goes in a private cache.
/// Drafts, PNGs and replies remain in memory. There is no polling timer.
struct DesignerBridge {
    typealias Object = [String: Any]
    private let directory: URL
    private var endpoint: URL { directory.appendingPathComponent("active") }
    private static let maxRequest = 32 * 1024
    fileprivate static let sections = ["jersey", "rider", "bike"]

    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("OpenZwift/Designer")) {
        self.directory = directory
    }

    static var tools: [Object] {
        let session: Object = ["type": "string", "description": "session_id returned by designer_read"]
        let revision: Object = ["type": "integer", "minimum": 0, "description": "Latest revision of this draft"]
        let section: Object = ["type": "string", "enum": sections]
        let changes: Object = [
            "type": "object", "minProperties": 1, "maxProperties": 128,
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

    fileprivate static func failure(_ text: String) -> Object {
        ["isError": true, "content": [["type": "text", "text": text]]]
    }

    fileprivate static func success(_ value: Object, image: Data? = nil) -> Object {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else {
            return failure("Unable to describe this design.")
        }
        var content = [["type": "text", "text": String(decoding: data, as: UTF8.self)]]
        if let image {
            content.append(["type": "image", "mimeType": "image/png", "data": image.base64EncodedString()])
        }
        return ["isError": false, "content": content, "structuredContent": value]
    }

    private func channel(_ nonce: UUID) -> CFString {
        "org.openzwift.garage.\(nonce.uuidString)" as CFString
    }

    fileprivate var current: UUID? {
        guard let bytes = try? Data(contentsOf: endpoint), bytes.count == 36 else { return nil }
        return UUID(uuidString: String(decoding: bytes, as: UTF8.self))
    }

    fileprivate func publish(_ nonce: UUID) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let attrs = try fm.attributesOfItem(atPath: directory.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory,
              attrs[.ownerAccountID] as? UInt32 == getuid(), attrs[.posixPermissions] as? Int == 0o700
        else { throw CocoaError(.fileWriteNoPermission) }
        try Data(nonce.uuidString.utf8).write(to: endpoint, options: .atomic)
    }

    fileprivate func withdraw(_ nonce: UUID) {
        if current == nonce { try? FileManager.default.removeItem(at: endpoint) }
    }

    func call(_ name: String, arguments: Object) -> Object {
        guard let nonce = current, let remote = CFMessagePortCreateRemote(nil, channel(nonce)) else {
            return Self.failure("Open the Garage in openballern and try again.")
        }
        let request: Object = ["name": name, "arguments": arguments, "deadline": ProcessInfo.processInfo.systemUptime + 4]
        guard let raw = try? JSONSerialization.data(withJSONObject: request), raw.count <= Self.maxRequest else {
            return Self.failure("Use a smaller design patch.")
        }
        var response: Unmanaged<CFData>?
        let status = CFMessagePortSendRequest(remote, 1, raw as CFData, 1, 8, CFRunLoopMode.defaultMode.rawValue, &response)
        let bytes = response?.takeRetainedValue() as Data?
        guard status == kCFMessagePortSuccess, let bytes,
              let value = try? JSONSerialization.jsonObject(with: bytes) as? Object else {
            return Self.failure("Garage did not answer. Check designer_read before retrying.")
        }
        return value
    }

    /// The port retains the listener context, never the SwiftUI session or
    /// its save closure. A callback queued before teardown cannot edit a new draft.
    private final class Relay {
        weak var owner: DesignerSession?
        let nonce: UUID
        init(_ owner: DesignerSession, _ nonce: UUID) {
            self.owner = owner
            self.nonce = nonce
        }
    }

    @MainActor fileprivate func listen(_ owner: DesignerSession, nonce: UUID) -> CFMessagePort? {
        let relay = Relay(owner, nonce)
        var context = CFMessagePortContext(version: 0, info: Unmanaged.passUnretained(relay).toOpaque(),
            retain: { pointer in
                guard let pointer else { return nil }
                _ = Unmanaged<Relay>.fromOpaque(pointer).retain()
                return pointer
            }, release: { pointer in
                if let pointer { Unmanaged<Relay>.fromOpaque(pointer).release() }
            }, copyDescription: nil)
        let port = withExtendedLifetime(relay) {
            CFMessagePortCreateLocal(nil, channel(nonce), { _, command, data, pointer in
                guard command == 1, let data, CFDataGetLength(data) <= DesignerBridge.maxRequest, let pointer
                else { return nil }
                let relay = Unmanaged<Relay>.fromOpaque(pointer).takeUnretainedValue()
                return MainActor.assumeIsolated {
                    guard let owner = relay.owner, owner.nonce == relay.nonce,
                          let request = try? JSONSerialization.jsonObject(with: data as Data) as? Object,
                          let name = request["name"] as? String, let args = request["arguments"] as? Object,
                          let deadline = request["deadline"] as? Double, deadline >= ProcessInfo.processInfo.systemUptime,
                          let reply = try? JSONSerialization.data(withJSONObject: owner.run(name, args))
                    else { return nil }
                    return Unmanaged.passRetained(reply as CFData)
                }
            }, &context, nil)
        }
        if let port { CFMessagePortSetDispatchQueue(port, .main) }
        return port
    }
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
    fileprivate private(set) var nonce = UUID()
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
        guard let port = bridge.listen(self, nonce: nonce) else { return }
        do {
            try bridge.publish(nonce)
            self.port = port
            available = true
        } catch {
            CFMessagePortInvalidate(port)
        }
    }

    func stop() {
        if let port {
            CFMessagePortInvalidate(port)
            bridge.withdraw(nonce)
            self.port = nil
        }
        available = false
        save = nil
        preview = nil
    }

    deinit {
        if let port {
            CFMessagePortInvalidate(port)
            bridge.withdraw(nonce)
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

    fileprivate func run(_ name: String, _ args: DesignerBridge.Object) -> DesignerBridge.Object {
        let fail = DesignerBridge.failure
        guard available, bridge.current == nonce else { return fail("Open the Garage in openballern and try again.") }
        guard let tool = DesignerBridge.tools.first(where: { $0["name"] as? String == name }),
              let schema = tool["inputSchema"] as? Object,
              let properties = schema["properties"] as? Object,
              Set(args.keys).isSubset(of: properties.keys) else { return fail("Unknown design tool or argument.") }
        if name == "designer_catalog" {
            let section = args["section"] as? String
            guard args["section"] == nil || DesignerBridge.sections.contains(section ?? "") else {
                return fail("Choose jersey, rider or bike.")
            }
            return DesignerBridge.success(["fields": DesignCatalog.describe(section: section, level: level),
                                           "presets": DesignCatalog.presets.keys.sorted(), "level": level])
        }
        if name == "designer_read" { return DesignerBridge.success(snapshot) }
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
                guard let edits = raw as? [String: String], (1...128).contains(edits.count),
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
            return DesignerBridge.success(state, image: image)
        case "designer_reset":
            draft = equipped
        case "designer_equip":
            guard draft.isUnlocked(at: level) else { return fail("This draft requires level \(draft.requiredLevel).") }
            guard equip() else { return fail("Unable to equip this draft. Check the current rider and Garage.") }
        default:
            return fail("Unknown design tool.")
        }
        return DesignerBridge.success(snapshot)
    }
}
