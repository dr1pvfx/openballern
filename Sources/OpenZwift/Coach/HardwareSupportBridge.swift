import Combine
import CoreFoundation
import Foundation

struct HardwareSupportBridge {
    typealias Object = [String: Any]
    static let openPanel = "Open Devices → Hardware Support in openballern."

    static var tools: [Object] {
        let ticketID: Object = ["type": "string", "format": "uuid",
                                "description": "The current ticket_id from hardware_prepare."]
        func tool(_ name: String, _ detail: String, properties: Object = [:], required: [String] = [],
                  writes: Bool = false, openWorld: Bool = false) -> Object {
            ["name": name, "description": detail,
             "inputSchema": ["type": "object", "properties": properties, "required": required,
                             "additionalProperties": false] as Object,
             "annotations": ["readOnlyHint": !writes, "destructiveHint": false, "openWorldHint": openWorld]]
        }
        return [
            tool("hardware_guide", "Read openballern's supported device protocols and pairing and support instructions. Start here for hardware help."),
            tool("hardware_status", "Read the open Hardware Support panel's scan progress, selected device diagnostics, current package, or ticket receipt."),
            tool("hardware_scan", "Start a Bluetooth scan in the open Hardware Support panel. Ask the user to select their own device in the app.",
                 writes: true),
            tool("hardware_prepare", "Prepare a local hardware ticket with the user's model, symptoms, and steps tried. Includes the selected Bluetooth diagnostics when available.",
                 properties: [
                    "transport": ["type": "string", "enum": HardwareTransport.allCases.map(\.rawValue)],
                    "model": ["type": "string", "maxLength": HardwareSupportPackage.modelLimit,
                              "description": "Manufacturer and model supplied by the user. Omit serial numbers."],
                    "firmware": ["type": "string", "maxLength": HardwareSupportPackage.firmwareLimit,
                                 "description": "Firmware version if known."],
                    "notes": ["type": "string", "maxLength": HardwareSupportPackage.notesLimit,
                              "description": "Expected behavior, symptoms, relevant vendor documentation and steps tried. Omit personal information and credentials."]
                 ], required: ["transport", "model", "notes"], writes: true),
            tool("hardware_submit", "Use only after the user asks to upload this ticket. Opens review in the app. The user clicks Upload ticket there, then hardware_status returns the receipt.",
                 properties: ["ticket_id": ticketID], required: ["ticket_id"], writes: true, openWorld: true)
        ]
    }

    fileprivate let port: LocalToolPort
    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("OpenZwift/HardwareSupport")) {
        port = LocalToolPort(directory: directory, channelPrefix: "org.openzwift.hardware-support",
                             inactive: Self.openPanel,
                             timeout: "Hardware Support did not answer. Check hardware_status before retrying.")
    }

    func call(_ name: String, arguments: Object) -> Object {
        guard Self.valid(name, arguments) else { return LocalToolPort.failure("Unknown hardware support tool or argument.") }
        if name == "hardware_guide" { return LocalToolPort.success(Self.guide) }
        return port.call(name, arguments: arguments)
    }

    private static let guide: Object = [
        "supported_bluetooth": [
            ["device": "FTMS indoor bike or smart trainer", "service": "1826",
             "measurement": "2AD2", "use": "Ride data. Supported FTMS trainers can also provide resistance control."],
            ["device": "Cycling Power sensor or trainer", "service": "1818",
             "measurement": "2A63", "use": "Power and cadence when supplied by the sensor. Power alone does not provide resistance control."],
            ["device": "Heart Rate sensor", "service": "180D", "measurement": "2A37", "use": "Heart rate."],
            ["device": "Supported Zwift Click controllers", "service": "FC82 or 00000001-19CA-4651-86E5-FA29DCDD09D1",
             "use": "Shifting. A matching UUID alone does not identify a compatible controller."]
        ],
        "characteristic_property_flags": [
            "broadcast": 1, "read": 2, "write_without_response": 4, "write": 8, "notify": 16,
            "indicate": 32, "authenticated_signed_writes": 64, "extended_properties": 128,
            "notify_encryption_required": 256, "indicate_encryption_required": 512
        ],
        "pairing": [
            "Turn on Bluetooth and allow openballern in macOS Bluetooth privacy settings.",
            "Wake the device. Pedal a trainer, wear a heart-rate strap, or press a controller button.",
            "Close other cycling apps that may hold the connection. In Devices, choose Scan Bluetooth.",
            "Connect through the normal Devices list if the device appears. Verify the readings before starting a ride."
        ],
        "diagnostics": [
            "Ask for the manufacturer, exact model, firmware if known, expected behavior, and steps already tried.",
            "For Bluetooth, open Devices → Hardware Support before starting a ride, then use hardware_scan.",
            "Ask the user to select only their own device in the app. They can opt in to capture short measurement or vendor notification samples.",
            "Use hardware_status to read the selected device data. Compare service and characteristic UUIDs and the connection outcome to the pairing guidance. Record which action the user performed during sampling.",
            "For USB, ANT+, or other hardware, prepare a manual report. Include USB vendor and product IDs, or the ANT+ sensor profile and dongle model, when known.",
            "Use hardware_prepare for a draft. Use hardware_submit only on the user's request to upload, and direct them to review the package and click Upload ticket in the app."
        ]
    ]

    fileprivate static func valid(_ name: String, _ arguments: Object) -> Bool {
        guard let tool = tools.first(where: { $0["name"] as? String == name }),
              let schema = tool["inputSchema"] as? Object,
              let properties = schema["properties"] as? Object,
              let required = schema["required"] as? [String] else { return false }
        let keys = Set(arguments.keys)
        return keys.isSubset(of: properties.keys) && keys.isSuperset(of: required) &&
            arguments.values.allSatisfy { $0 is String }
    }

    fileprivate static func object<T: Encodable>(_ value: T) -> Object? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? Object
    }
}

@MainActor
final class HardwareSupportSession: ObservableObject {
    enum Stage: String {
        case noDraft, prepared, awaitingConfirmation, uploading, submitted
    }

    @Published private(set) var stage: Stage = .noDraft
    @Published private(set) var package: HardwareSupportPackage?
    @Published private(set) var receipt: HardwareSupportReceipt?
    @Published private(set) var uploadError: String?
    @Published private(set) var available = false
    let probe: HardwareProbe
    private let bridge: HardwareSupportBridge
    private var endpoint: CFMessagePort?
    private var nonce = UUID()

    init(bridge: HardwareSupportBridge = .init(), canProbe: @escaping (UUID) -> Bool) {
        self.bridge = bridge
        probe = HardwareProbe(canProbe: canProbe)
    }

    func start() {
        guard endpoint == nil else { return }
        let currentNonce = UUID()
        guard let endpoint = bridge.port.listen(nonce: currentNonce, handle: { [weak self] name, args in
            guard let self, self.nonce == currentNonce else { return LocalToolPort.failure(HardwareSupportBridge.openPanel) }
            return self.run(name, args)
        }) else { return }
        do {
            try bridge.port.publish(currentNonce)
            nonce = currentNonce
            self.endpoint = endpoint
            available = true
        } catch {
            CFMessagePortInvalidate(endpoint)
        }
    }

    func stop() {
        if let endpoint {
            CFMessagePortInvalidate(endpoint)
            bridge.port.withdraw(nonce)
        }
        endpoint = nil
        available = false
        if stage == .uploading { probe.close() }
        else { discard() }
    }

    deinit {
        if let endpoint {
            CFMessagePortInvalidate(endpoint)
            bridge.port.withdraw(nonce)
        }
    }

    #if os(iOS)
    func review(_ draft: HardwareSupportPackage) {
        guard stage == .noDraft, !probe.busy, draft.bluetooth == probe.capture else { return }
        package = draft
        stage = .awaitingConfirmation
    }
    #endif

    func discard() {
        guard stage != .uploading else { return }
        probe.close()
        stage = .noDraft
        package = nil
        receipt = nil
        uploadError = nil
    }

    // Only the in-app button calls this method. Its package is frozen when
    // requested for review and retries reuse the same server ticket ID.
    func approve(_ send: (HardwareSupportPackage) async throws -> HardwareSupportReceipt) async {
        guard stage == .awaitingConfirmation, let package else { return }
        stage = .uploading
        uploadError = nil
        do {
            receipt = try await send(package)
            stage = .submitted
        } catch {
            uploadError = error.localizedDescription
            stage = .awaitingConfirmation
        }
    }

    private typealias Object = HardwareSupportBridge.Object

    private var snapshot: Object {
        var result: Object = [
            "stage": stage.rawValue, "diagnostics_phase": probe.phase.rawValue, "diagnostics_message": probe.message,
            "nearby_count": probe.candidates.count
        ]
        if package == nil, let capture = probe.capture, !probe.busy {
            result["bluetooth"] = HardwareSupportBridge.object(capture)
        }
        if let package {
            result["ticket_id"] = package.id.uuidString
            result["package"] = HardwareSupportBridge.object(package)
        }
        if let receipt { result["submitted_ticket_id"] = receipt.ticketID.uuidString }
        if let uploadError { result["upload_error"] = uploadError }
        return result
    }

    private func run(_ name: String, _ args: Object) -> Object {
        let fail = LocalToolPort.failure
        guard available, bridge.port.current == nonce else { return fail(HardwareSupportBridge.openPanel) }
        guard HardwareSupportBridge.valid(name, args) else { return fail("Unknown hardware support tool or argument.") }
        switch name {
        case "hardware_status":
            return LocalToolPort.success(snapshot)
        case "hardware_scan":
            guard stage == .noDraft, !probe.busy else {
                return fail("Finish the current diagnostics or discard the current ticket in the app before scanning.")
            }
            probe.scan()
            return LocalToolPort.success(snapshot)
        case "hardware_prepare":
            guard [.noDraft, .prepared].contains(stage), !probe.busy else {
                return fail("Finish diagnostics and resolve the current ticket in the app before preparing another.")
            }
            guard let raw = args["transport"] as? String, let transport = HardwareTransport(rawValue: raw),
                  let model = args["model"] as? String, let notes = args["notes"] as? String,
                  let draft = HardwareSupportPackage(transport: transport, model: model,
                      firmware: args["firmware"] as? String, notes: notes, bluetooth: probe.capture) else {
                return fail("Supply a supported transport, a model up to 120 UTF-8 bytes, notes up to 2400 bytes and optional firmware up to 80 bytes.")
            }
            package = draft
            stage = .prepared
            return LocalToolPort.success(snapshot)
        case "hardware_submit":
            guard let raw = args["ticket_id"] as? String, let id = UUID(uuidString: raw), id == package?.id else {
                return fail("The draft changed. Read hardware_status for its current ticket ID.")
            }
            if stage == .prepared { stage = .awaitingConfirmation }
            return LocalToolPort.success(snapshot)
        default:
            return fail("Unknown hardware support tool.")
        }
    }
}
