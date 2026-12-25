import CoreBluetooth
import Foundation

// Independent implementation of the public interop notes and packet formats at
// github.com/jat255/zwift_click_handling and github.com/thomaschampagne/zwiftboard.
// See also github.com/benoitzelsmann/swift-click for the single right pod setup.
enum ClickModel: String, Codable {
    case unknown, v1, left, right

    var label: String {
        switch self {
        case .unknown: return "Click"
        case .v1: return "Click v1"
        case .left: return "Click v2 L"
        case .right: return "Click v2 R"
        }
    }

    static func detect(name: String, advertisement: [String: Any]) -> Self {
        if let data = advertisement[CBAdvertisementDataManufacturerDataKey] as? Data,
           data.starts(with: [0x4a, 0x09]) {
            switch data.dropFirst(2).first {
            case 0x09: return .v1
            case 0x0a: return .right
            case 0x0b: return .left
            default: break
            }
        }
        let name = name.lowercased()
        if name.contains("zwift") && name.contains("click") {
            if name.contains("left") { return .left }
            if name.contains("right") { return .right }
        }
        return .unknown
    }

    var handshake: Data {
        // V1 and single right pod sessions use the original unencrypted greeting.
        // On the left anchor request the Click v2 transport explicitly.
        Data("RideOn".utf8) + (self == .left ? Data([0x02, 0x03]) : Data())
    }
}

/// A valid keypad notification supplies a complete snapshot. Only fresh presses
/// become shifts. Unknown traffic (including battery updates) cannot release keys.
struct ClickButtons {
    let model: ClickModel
    private var held = (plus: false, minus: false)
    var shifterHeld: Bool { held.plus || held.minus }
    private(set) var talk = false
    fileprivate(set) var steering = 0

    init(model: ClickModel = .unknown) {
        self.model = model
    }

    /// nil for unrelated or invalid packets, 0 for a valid packet without a shift.
    mutating func receive(_ data: Data) -> Int? {
        guard let kind = data.first, kind == 0x37 || kind == 0x23,
              let fields = Self.fields(in: data.dropFirst(), lastKey: kind == 0x37 ? 2 : 1)
        else { return nil }

        let plus: Bool, minus: Bool
        if kind == 0x37 {
            // ClickKeyPadStatus uses ON = 0, OFF = 1. Protobuf can omit a
            // zero-valued field, leaving only the released button on the wire.
            guard model == .v1 || model == .unknown, fields[1] != nil || fields[2] != nil,
                  (fields[1] ?? 0) <= 1, (fields[2] ?? 0) <= 1 else { return nil }
            plus = (fields[1] ?? 0) == 0
            minus = (fields[2] ?? 0) == 0
            // Never infer microphone consent from a missing button field.
            talk = fields[1] == 0 && fields[2] == 0
            steering = 0
        } else {
            guard model != .v1, let mask = fields[1] else { return nil }
            // Active-low digital bitmap. The paired left anchor reports both
            // shifters. "B" lets a lone right pod shift down as well.
            plus = mask & 0x1000 == 0
            // A peripheral already connected to macOS may lack advertisement
            // data, so its side can remain unknown even after a valid frame.
            minus = mask & 0x0100 == 0 || (model != .left && mask & 0x0020 == 0)
            // Right pod A, including its mirror on the paired left pod.
            // Reject short/all-zero bitmaps that imply every key is down.
            talk = mask & 0x0010 == 0 && mask & 0xf000 != 0
            // The v2 left pod's arrows are separate from both shifters.
            let left = mask & 0x01 == 0, right = mask & 0x04 == 0
            steering = left == right ? 0 : (left ? -1 : 1)
        }

        defer { held = (plus, minus) }
        guard plus != minus else { return 0 }
        if plus && !held.plus { return 1 }
        if minus && !held.minus { return -1 }
        return 0
    }

    /// Parse only the two protobuf uint32 fields we need and skip extensions.
    /// A truncated or overflowing field invalidates the entire notification.
    private static func fields(in payload: Data, lastKey: UInt32) -> [UInt32: UInt32]? {
        var bytes = payload
        func varint() -> UInt32? {
            var result: UInt32 = 0
            for shift in stride(from: 0, through: 28, by: 7) {
                guard let byte = bytes.popFirst(), shift != 28 || byte < 16 else { return nil }
                result |= UInt32(byte & 0x7f) << shift
                if byte < 0x80 { return result }
            }
            return nil
        }

        var values = [UInt32: UInt32]()
        while !bytes.isEmpty {
            guard let tag = varint(), tag >= 8 else { return nil }
            let number = tag >> 3
            if number <= lastKey && tag & 7 != 0 { return nil }
            let length: Int
            switch tag & 7 {
            case 0:
                guard let value = varint() else { return nil }
                if number <= lastKey {
                    guard values[number] == nil else { return nil }
                    values[number] = value
                }
                continue
            case 1: length = 8
            case 2:
                guard let count = varint() else { return nil }
                length = Int(count)
            case 5: length = 4
            default: return nil
            }
            guard length <= bytes.count else { return nil }
            bytes = bytes.dropFirst(length)
        }
        return values
    }
}

/// Resolves held keys and the two-button v1 chord independently of BLE.
@MainActor
final class ClickInput {
    var model: ClickModel { buttons.model }
    private var buttons: ClickButtons
    private let onShift: (Int) -> Void
    private let onSteer: (Int) -> Void
    private let talkEnabled: () -> Bool
    private let onTalk: (Bool) -> Void
    private var talking = false
    private var pending: (delta: Int, task: Task<Void, Never>)?

    init(model: ClickModel, onShift: @escaping (Int) -> Void, onSteer: @escaping (Int) -> Void,
         talkEnabled: @escaping () -> Bool, onTalk: @escaping (Bool) -> Void) {
        buttons = ClickButtons(model: model)
        self.onShift = onShift
        self.onSteer = onSteer
        self.talkEnabled = talkEnabled
        self.onTalk = onTalk
    }

    func receive(_ data: Data) -> Bool {
        let previous = buttons
        guard let delta = buttons.receive(data) else {
            // A malformed keypad frame could be a lost release. Battery
            // notifications and other unrelated traffic are harmless.
            if data.first == 0x37 || data.first == 0x23 { release() }
            return false
        }
        if buttons.steering != previous.steering { onSteer(buttons.steering) }
        let v1 = data.first == 0x37
        if previous.talk != buttons.talk {
            // A second v1 press long after the first shift could simply
            // mean a lost release. Require a fresh, simultaneous chord.
            let chord = !previous.shifterHeld || pending != nil
            if buttons.talk && (!v1 || chord) && talkEnabled() {
                talking = true
                onTalk(true)
            } else if talking {
                talking = false
                onTalk(false)
            }
        }

        if v1 && buttons.talk { finishShift(cancel: true) }
        if delta != 0 || !buttons.shifterHeld { finishShift() }
        guard delta != 0 else { return true }
        if v1 && talkEnabled() {
            // Allow either key to land first. A quick tap shifts immediately
            // on release and the v2 and chat-off paths have no added delay.
            pending = (delta, Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
                self?.finishShift()
            })
        } else {
            onShift(delta)
        }
        return true
    }

    private func finishShift(cancel: Bool = false) {
        guard let pending else { return }
        self.pending = nil
        pending.task.cancel()
        if !cancel { onShift(pending.delta) }
    }

    func release() {
        finishShift(cancel: true)
        if buttons.steering != 0 { onSteer(0) }
        buttons.steering = 0
        // Keep the raw held state so repeating a stale packet cannot re-arm.
        if talking { onTalk(false) }
        talking = false
    }
}

/// One controller connection, owned by the CoreBluetooth delegate. This never
/// uses the trainer's relay, performs a device reset or sends cloud credentials.
@MainActor
final class ClickSession {
    private static func uuid(_ index: Int) -> CBUUID {
        CBUUID(string: "0000000\(index)-19CA-4651-86E5-FA29DCDD09D1")
    }

    static let serviceUUIDs = [uuid(1), CBUUID(string: "FC82")]
    private static let events = uuid(2)
    private static let command = uuid(3)
    private static let reply = uuid(4)

    private static func hasTrainerService(_ services: [CBUUID]) -> Bool {
        services.contains { ["1826", "1818"].contains($0.uuidString) }
    }

    static func isClick(name: String, advertisement: [String: Any], services: [CBUUID]) -> Bool {
        // Trainers can expose the very same service and characteristics.
        let name = name.lowercased()
        guard !hasTrainerService(services), !name.contains("kickr"), !name.contains("wahoo"),
              !name.contains("zwift hub") else { return false }
        if ClickModel.detect(name: name, advertisement: advertisement) != .unknown { return true }
        return name.contains("click") && (name.contains("zwift") || services.contains(where: serviceUUIDs.contains))
    }

    private let peripheral: CBPeripheral
    private let input: ClickInput
    private let onStatus: (String) -> Void
    private var writer: CBCharacteristic?
    private var subscriptions = [CBCharacteristic]()
    private var started = false
    private var receiving = false
    private var stopped = false

    init(peripheral: CBPeripheral, input: ClickInput, onStatus: @escaping (String) -> Void) {
        self.peripheral = peripheral
        self.input = input
        self.onStatus = onStatus
    }

    func discover(_ characteristics: [CBCharacteristic]) {
        guard !stopped, writer == nil, let service = characteristics.first?.service,
              Self.serviceUUIDs.contains(service.uuid) else { return }
        guard !Self.hasTrainerService(peripheral.services?.map(\.uuid) ?? []) else {
            onStatus("Select the Click controller directly")
            return
        }
        guard let tx = characteristics.first(where: { $0.uuid == Self.command }),
              !tx.properties.intersection([.write, .writeWithoutResponse]).isEmpty,
              let events = characteristics.first(where: { $0.uuid == Self.events }),
              let reply = characteristics.first(where: { $0.uuid == Self.reply }),
              [events, reply].allSatisfy({ !$0.properties.intersection([.notify, .indicate]).isEmpty })
        else {
            onStatus("Click channels unavailable")
            return
        }
        writer = tx
        subscriptions = [events, reply]
        for channel in subscriptions where !channel.isNotifying {
            peripheral.setNotifyValue(true, for: channel)
        }
        beginIfReady()
    }

    func didUpdateNotificationState(_ characteristic: CBCharacteristic) {
        guard subscriptions.contains(characteristic) else { return }
        if !characteristic.isNotifying { input.release() }
        beginIfReady()
    }

    private func beginIfReady() {
        guard !stopped, !started, let writer, peripheral.state == .connected,
              subscriptions.allSatisfy(\.isNotifying) else { return }
        let type: CBCharacteristicWriteType = writer.properties.contains(.writeWithoutResponse)
            ? .withoutResponse : .withResponse
        if type == .withoutResponse && !peripheral.canSendWriteWithoutResponse { return }
        started = true
        peripheral.writeValue(input.model.handshake, for: writer, type: type)
        onStatus("Press a Click button to test")
    }

    func readyToWrite() { beginIfReady() }

    func interrupted() { input.release() }

    func didUpdateValue(_ characteristic: CBCharacteristic) {
        guard !stopped, started, subscriptions.contains(characteristic),
              let data = characteristic.value else { return }
        if data.starts(with: [0xff, 0x05]) {
            input.release()
            receiving = false
            onStatus("Click paused. Wake it or use the right pod.")
            return
        }
        if data.starts(with: [0xff, 0x03]), !receiving {
            onStatus("If silent, activate in Zwift or use the right pod")
            return
        }
        guard input.receive(data) else { return }
        if !receiving {
            receiving = true
            let model = input.model
            let singlePod = model == .right || (model == .unknown && data.first == 0x23)
            onStatus(singlePod ? "Click ready · + / B" : "Click ready · + / −")
        }
    }

    func stop() {
        stopped = true
        input.release()
        writer = nil
        subscriptions.removeAll()
    }
}
