import Combine
import CoreBluetooth
import Foundation

/// A temporary connection for a device the rider selects in Hardware Support.
/// The ride's device connections and trainer controller use a separate central.
@MainActor
final class HardwareProbe: NSObject, ObservableObject {
    struct Candidate: Identifiable {
        let id: UUID
        let name: String
        let rssi: Int
        fileprivate let peripheral: CBPeripheral
        fileprivate let connectable: Bool
        fileprivate let advertisedServices: [String]
        fileprivate let companyID: UInt16?
    }

    enum Phase: String {
        case ready, scanning, connecting, discovering, sampling, finished
    }

    @Published private(set) var phase: Phase = .ready
    @Published private(set) var message = "Wake your device, then scan for it."
    @Published private(set) var candidates: [Candidate] = []
    @Published private(set) var capture: HardwareCapture?

    var busy: Bool { [.scanning, .connecting, .discovering, .sampling].contains(phase) }
    private var central: CBCentralManager?
    private var active: CBPeripheral?
    private var discovered: [CBService] = []
    private var pending: Set<ObjectIdentifier> = []
    private var subscriptions: [ObjectIdentifier: (service: Int, characteristic: Int)] = [:]
    private var timer: Task<Void, Never>?
    private var includeSamples = false
    private var incomplete = false
    private let canProbe: (UUID) -> Bool

    init(canProbe: @escaping (UUID) -> Bool) {
        self.canProbe = canProbe
    }

    func scan() {
        guard !busy else { return }
        capture = nil
        candidates = []
        phase = .scanning
        message = "Waiting for Bluetooth…"
        after(18) { probe in
            probe.stopScan()
        }
        if let central { centralManagerDidUpdateState(central) }
        else { central = CBCentralManager(delegate: self, queue: .main) }
    }

    func stopScan() {
        guard phase == .scanning else { return }
        timer?.cancel()
        if central?.state == .poweredOn { central?.stopScan() }
        phase = .ready
        message = candidates.isEmpty ? "No devices found. Wake yours, close other cycling apps and scan again." :
            "Choose your device for diagnostics."
    }

    func inspect(_ candidate: Candidate, includeSamples: Bool) {
        if phase == .scanning { stopScan() }
        guard phase == .ready, candidates.contains(where: { $0.id == candidate.id }) else { return }
        capture = HardwareCapture(advertisedServices: candidate.advertisedServices, companyID: candidate.companyID)
        candidates = []
        guard candidate.connectable, let central, central.state == .poweredOn else {
            finish(.advertisementOnly, "Collected advertisement data. This device did not offer a connection.")
            return
        }
        guard canProbe(candidate.id) else {
            finish(.advertisementOnly, "Disconnect this device in Devices before running a diagnostic connection.")
            return
        }
        self.includeSamples = includeSamples
        incomplete = false
        active = candidate.peripheral
        active?.delegate = self
        phase = .connecting
        message = "Connecting for diagnostics…"
        central.connect(candidate.peripheral)
        after(20) { probe in
            probe.finish(.timedOut, "Diagnostics timed out. Report the result or wake the device and retry.")
        }
    }

    func close() {
        timer?.cancel()
        if central?.state == .poweredOn { central?.stopScan() }
        disconnect()
        central?.delegate = nil
        central = nil
        candidates = []
        capture = nil
        phase = .ready
        message = "Wake your device, then scan for it."
    }

    private func disconnect() {
        if let active {
            active.delegate = nil
            if central?.state == .poweredOn { central?.cancelPeripheralConnection(active) }
        }
        active = nil
        discovered = []
        pending = []
        subscriptions = [:]
    }

    private func finish(_ outcome: HardwareCapture.Outcome, _ text: String) {
        timer?.cancel()
        disconnect()
        capture?.outcome = outcome
        phase = .finished
        message = text
    }

    private func after(_ seconds: Int, action: @escaping @MainActor (HardwareProbe) -> Void) {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            action(self)
        }
    }

    nonisolated static func canSample(uuid: String, properties: CBCharacteristicProperties) -> Bool {
        guard !properties.intersection([.notify, .indicate]).isEmpty,
              properties.intersection([.write, .writeWithoutResponse, .authenticatedSignedWrites]).isEmpty
        else { return false }
        let measurements = ["2AD2", "2A63", "2A5B", "2A37"]
        if measurements.contains(uuid) || uuid.count == 36 || uuid.count == 8 { return true }
        return UInt16(uuid, radix: 16).map { $0 >= 0xFE00 } == true
    }

    private func startSampling(_ peripheral: CBPeripheral) {
        // Samples are opt-in. Exclude every writable characteristic and
        // standard data outside the cycling/heart-rate measurement services.
        if includeSamples, let capture {
            for (serviceIndex, service) in discovered.enumerated() {
                let characteristics = (service.characteristics ?? []).prefix(16)
                for (index, char) in characteristics.enumerated() {
                    guard subscriptions.count < 8,
                          capture.services[serviceIndex].characteristics.indices.contains(index),
                          Self.canSample(uuid: char.uuid.uuidString, properties: char.properties) else { continue }
                    subscriptions[ObjectIdentifier(char)] = (serviceIndex, index)
                    peripheral.setNotifyValue(true, for: char)
                }
            }
        }
        if subscriptions.isEmpty {
            complete()
        } else {
            phase = .sampling
            message = "Collecting samples for 10 seconds. Pedal or press your device controls."
            after(10) { $0.complete() }
        }
    }

    private func complete() {
        finish(incomplete ? .partial : .complete,
               incomplete ? "Collected partial Bluetooth diagnostics." : "Bluetooth diagnostics ready.")
    }
}

extension HardwareProbe: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard self.central === central else { return }
        if central.state == .poweredOn {
            if phase == .scanning {
                message = "Scanning nearby Bluetooth devices…"
                central.scanForPeripherals(withServices: nil)
            }
            return
        }
        guard central.state != .unknown, busy else { return }
        let text: String
        switch central.state {
        case .unauthorized: text = "Allow Bluetooth for openballern in System Settings › Privacy & Security."
        case .poweredOff: text = "Turn on Bluetooth, then scan again."
        default: text = "Bluetooth is unavailable. Try again shortly."
        }
        if phase == .scanning {
            stopScan()
            message = text
        } else {
            finish(.disconnected, text)
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard self.central === central, phase == .scanning else { return }
        let id = peripheral.identifier
        let advertised = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let overflow = advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID] ?? []
        let manufacturer = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        let companyID = manufacturer.flatMap { bytes -> UInt16? in
            guard bytes.count >= 2 else { return nil }
            return UInt16(bytes[bytes.startIndex]) | UInt16(bytes[bytes.startIndex + 1]) << 8
        }
        let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        let name = String(localName.prefix(80))
        let candidate = Candidate(id: id, name: name.isEmpty ? "Unnamed device" : name,
            rssi: RSSI.intValue == 127 ? -127 : RSSI.intValue, peripheral: peripheral,
            connectable: (advertisementData[CBAdvertisementDataIsConnectable] as? Bool) != false,
            advertisedServices: Array(Set((advertised + overflow).map(\.uuidString)).sorted().prefix(24)),
            companyID: companyID)
        var devices = candidates.filter { $0.id != id }
        devices.append(candidate)
        candidates = Array(devices.sorted { $0.rssi > $1.rssi }.prefix(48))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard self.central === central, active === peripheral, phase == .connecting else { return }
        phase = .discovering
        message = "Discovering Bluetooth services and characteristics…"
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard self.central === central, active === peripheral else { return }
        finish(.connectionFailed, "Could not connect. Close other cycling apps, wake the device and retry.")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard self.central === central, active === peripheral else { return }
        finish(.disconnected, "The device disconnected. Any data collected is available for the report.")
    }
}

extension HardwareProbe: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard active === peripheral, phase == .discovering, pending.isEmpty else { return }
        let services = peripheral.services ?? []
        incomplete = error != nil || services.isEmpty || services.count > 12
        discovered = Array(services.prefix(12))
        capture?.services = discovered.map { .init(uuid: $0.uuid.uuidString) }
        pending = Set(discovered.map(ObjectIdentifier.init))
        if pending.isEmpty { complete() }
        for service in discovered { peripheral.discoverCharacteristics(nil, for: service) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard active === peripheral, phase == .discovering,
              let index = discovered.firstIndex(where: { $0 === service }),
              pending.remove(ObjectIdentifier(service)) != nil else { return }
        let characteristics = service.characteristics ?? []
        incomplete = incomplete || error != nil || characteristics.count > 16
        capture?.services[index].characteristics = characteristics.prefix(16).map {
            .init(uuid: $0.uuid.uuidString, properties: $0.properties.rawValue)
        }
        if pending.isEmpty { startSampling(peripheral) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard active === peripheral, phase == .sampling, error != nil else { return }
        incomplete = true
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor char: CBCharacteristic, error: Error?) {
        guard active === peripheral, phase == .sampling, error == nil,
              let index = subscriptions[ObjectIdentifier(char)], let value = char.value, !value.isEmpty,
              var item = capture?.services[index.service].characteristics[index.characteristic] else { return }
        let sample = value.prefix(64).map { String(format: "%02x", $0) }.joined()
        var samples = item.samples ?? []
        guard samples.count < 3, samples.last != sample else { return }
        samples.append(sample)
        item.samples = samples
        capture?.services[index.service].characteristics[index.characteristic] = item
    }
}
