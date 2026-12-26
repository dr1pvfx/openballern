import Combine
import CoreBluetooth
import Foundation
import OSLog

enum DeviceRole: String, CaseIterable {
    case trainer, heart, click
}

struct BikeDevice: Identifiable {
    let id: UUID
    let name: String
    let role: DeviceRole
    let rssi: Int
}

private enum BLE {
    static let deviceInfo = CBUUID(string: "180A")
    static let modelNumber = CBUUID(string: "2A24")
    static let fitness = CBUUID(string: "1826")
    static let power = CBUUID(string: "1818")
    static let cadence = CBUUID(string: "1816")
    static let heart = CBUUID(string: "180D")
    static let bikeData = CBUUID(string: "2AD2")
    static let control = CBUUID(string: "2AD9")
    static let machineStatus = CBUUID(string: "2ADA")
    static let powerData = CBUUID(string: "2A63")
    static let cadenceData = CBUUID(string: "2A5B")
    static let heartData = CBUUID(string: "2A37")
    static let trainerServices = [fitness, power, cadence, heart, deviceInfo]
}

/// Owns the app's BLE connections on the main queue. Startup scans only
/// for remembered pairings. Connecting a trainer remains read-only until
/// requestControl() is explicitly invoked.
@MainActor
final class BikeDevices: NSObject, ObservableObject {
    @Published private(set) var status = "Scan to find nearby Bluetooth devices."
    @Published private(set) var scanning = false
    @Published private(set) var found: [BikeDevice] = []
    @Published private(set) var remembered: RememberedDevices
    var rows: [BikeDevice] { remembered.rows(found: found) }
    @Published private(set) var connecting: Set<UUID> = []
    @Published private(set) var trainerName: String?
    @Published private(set) var trainerModel: String?
    var trainerID: UUID? { trainerName == nil ? nil : selected[.trainer]?.id }
    private var shiftingPreset: ShiftingTuning?
    private weak var shiftingTest: ShiftingCalibration?
    @Published private(set) var heartName: String?
    @Published private(set) var clickName: String?
    @Published private(set) var watts: Int?
    @Published private(set) var cadence: Int?
    @Published private(set) var heartRate: Int?
    @Published private(set) var speedKPH: Double?
    @Published private(set) var canControl = false
    @Published private(set) var controlling = false
    @Published private(set) var requestingControl = false
    @Published private(set) var controlStatus = "Read only"
    var resetAcknowledged: Bool { controller.resetAcknowledged }
    var releasing: Bool { controller.state == .releasing }
    var ergStatus: TrainerControl.ERGStatus { controller.ergStatus }
    var rideSample: TrainerControl.RideSample {
        .init(watts: watts, rpm: cadence, powerAt: powerAt, cadenceAt: cadenceAt)
    }
    var shiftStrength = 1.0
    var onGearResponse: ((Int) -> Void)?
    private static let shiftLog = Logger(subsystem: "local.openzwift.ride", category: "Shifting")
    var onRideButton: ((RideButton) -> Bool)?
    var onShift: ((Int) -> Void)?
    var onSteer: ((Int) -> Void)?
    var talkEnabled: (() -> Bool)?
    var onTalk: ((Bool) -> Void)?

    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var selected: [DeviceRole: BikeDevice] = [:]
    private var connectionDeadlines: [DeviceRole: TimeInterval] = [:]
    private var models: [UUID: ClickModel] = [:]
    private var click: ClickSession?
    private var timer: Timer?
    private var stopScanningAt = 0.0
    private var controlPoint: CBCharacteristic?
    private var bikeDataReady = false
    private var controller = TrainerControl()
    private var disconnectAfterRelease = false
    private var nextTrainer: BikeDevice?
    private var powerCrank = CrankCounter()
    private var cscCrank = CrankCounter()
    private(set) var powerAt = -Double.infinity
    private(set) var cadenceAt: TimeInterval = -.infinity
    private(set) var animationRPM: Double?
    private var bikePowerAt = -Double.infinity
    private var bikeCadenceAt = -Double.infinity
    private var speedAt = -Double.infinity
    private var heartAt = -Double.infinity
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private let makeCentral: (CBCentralManagerDelegate) -> CBCentralManager?

    init(defaults: UserDefaults? = .standard,
         makeCentral: @escaping (CBCentralManagerDelegate) -> CBCentralManager? = {
             CBCentralManager(delegate: $0, queue: .main)
         }) {
        self.makeCentral = makeCentral
        remembered = RememberedDevices(defaults: defaults)
        super.init()
    }

    func reconnectSaved() {
        guard !scanning else { return }
        remembered.beginReconnect(excluding: Set(selected.keys))
        if !remembered.pending.isEmpty { scan() }
    }

    func cancelReconnect(_ device: BikeDevice) {
        guard remembered.shouldReconnect(device) else { return }
        remembered.cancel(device.role)
        if remembered.pending.isEmpty { stopScan() }
    }

    func forget(_ device: BikeDevice) {
        guard remembered.contains(device), !isSelected(device) else { return }
        cancelReconnect(device)
        remembered.forget(device.role)
    }

    func scan() {
        guard !scanning else { return }
        scanning = true
        stopScanningAt = now + 30
        startTimer()
        if let central {
            centralManagerDidUpdateState(central)
        } else {
            status = "Waiting for Bluetooth permission…"
            central = makeCentral(self)
        }
    }

    private func startScan(_ central: CBCentralManager) {
        let retained = Set(selected.values.map(\.id))
        found.removeAll { !retained.contains($0.id) }
        peripherals = peripherals.filter { retained.contains($0.key) }
        models = models.filter { retained.contains($0.key) }
        status = remembered.pending.isEmpty ? "Searching… Pedal or wake your Click."
            : "Searching for saved devices… Wake your equipment."

        // A sensor connected to another Mac app may have stopped advertising.
        // Querying these handles does not subscribe, connect or take control.
        for service in [BLE.fitness, BLE.power, BLE.heart] + ClickSession.serviceUUIDs {
            for p in central.retrieveConnectedPeripherals(withServices: [service])
            where peripherals[p.identifier] == nil {
                offer(p, advertisement: [:], services: [service], rssi: 0)
            }
        }
        if scanning { central.scanForPeripherals(withServices: nil) }
    }

    func stopScan() {
        guard scanning else { return }
        if central?.state == .poweredOn { central?.stopScan() }
        scanning = false
        remembered.stop()
        if status.hasPrefix("Searching") || status.hasPrefix("Waiting") {
            status = found.isEmpty ? "No devices found. Wake them and scan again." : "Scan complete."
        }
    }

    private func offer(_ peripheral: CBPeripheral, advertisement: [String: Any],
                       services: [CBUUID], rssi: Int) {
        let id = peripheral.identifier
        let name = (advertisement[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        let role: DeviceRole
        let lower = name.lowercased()
        if services.contains(BLE.fitness) || services.contains(BLE.power) || lower.contains("kickr") {
            role = .trainer
        } else if ClickSession.isClick(name: name, advertisement: advertisement, services: services) {
            role = .click
            let model = ClickModel.detect(name: name, advertisement: advertisement)
            if model != .unknown { models[id] = model }
            else if models[id] == nil { models[id] = remembered.clickModel(for: id) }
        } else if services.contains(BLE.heart) || lower.hasPrefix("h613") || lower.contains("tickr") {
            role = .heart
        } else { return }

        guard !selected.values.contains(where: { $0.id == id }) else { return }
        let fallback = role == .click ? models[id]?.label ?? "Click" : role.rawValue.capitalized
        var label = name.isEmpty ? "\(fallback) \(id.uuidString.prefix(4))" : name
        if role == .click, let model = models[id], model == .left || model == .right {
            label = "\(label) · \(model.label)"
        }
        let item = BikeDevice(id: id, name: label, role: role, rssi: rssi == 127 ? 0 : rssi)
        peripherals[id] = peripheral
        if let index = found.firstIndex(where: { $0.id == id }) {
            guard found[index].role != .trainer || role == .trainer else { return }
            found[index] = item
        } else { found.append(item) }

        if selected[role] == nil, remembered.shouldReconnect(item) {
            connect(item)
            if remembered.pending.isEmpty { stopScan() }
        }
    }

    func isSelected(_ device: BikeDevice) -> Bool { selected[device.role]?.id == device.id }

    func connect(_ device: BikeDevice) {
        if peripherals[device.id] == nil, remembered.contains(device), selected[device.role] == nil {
            remembered.request(device)
            scan()
            return
        }
        guard let central, central.state == .poweredOn, let p = peripherals[device.id],
              !selected.values.contains(where: { $0.id == device.id }) else { return }
        remembered.cancel(device.role)
        if selected[device.role] != nil {
            if device.role == .trainer && controller.state != .idle {
                nextTrainer = device
                disconnect(.trainer)
                return
            }
            disconnect(device.role)
        }
        selected[device.role] = device
        connecting.insert(device.id)
        connectionDeadlines[device.role] = now + 15
        startTimer()
        status = "Connecting to \(device.name)…"
        p.delegate = self
        central.connect(p)
    }

    func disconnect(_ role: DeviceRole) {
        if role == .trainer && controller.state != .idle {
            // Keep the delegate and timer alive through unload, Stop and
            // Reset. TrainerControl bounds this wait even if replies stop.
            disconnectAfterRelease = true
            releaseControl()
            return
        }
        detach(role)
    }

    private func detach(_ role: DeviceRole) {
        guard let device = selected[role] else { return }
        let peripheral = peripherals[device.id]
        clear(role)
        if let peripheral, central?.state == .poweredOn {
            peripheral.delegate = nil
            central?.cancelPeripheralConnection(peripheral)
        }
        status = "\(device.name) disconnected."
    }

    func disconnectAll() {
        stopScan()
        nextTrainer = nil
        for role in DeviceRole.allCases { disconnect(role) }
    }

    private func role(of peripheral: CBPeripheral) -> DeviceRole? {
        selected.first(where: { $0.value.id == peripheral.identifier })?.key
    }

    private func clear(_ role: DeviceRole) {
        guard let device = selected.removeValue(forKey: role) else { return }
        connectionDeadlines.removeValue(forKey: role)
        connecting.remove(device.id)
        switch role {
        case .trainer:
            disconnectAfterRelease = false
            nextTrainer = nil
            let test = shiftingTest
            shiftingTest = nil
            trainerName = nil
            trainerModel = nil
            shiftingPreset = nil
            controlPoint = nil
            bikeDataReady = false
            controller = TrainerControl()
            test?.stop("Trainer disconnected.")
            updateControl()
            watts = nil
            cadence = nil
            animationRPM = nil
            speedKPH = nil
            powerAt = -.infinity
            cadenceAt = -.infinity
            bikePowerAt = -.infinity
            bikeCadenceAt = -.infinity
            powerCrank = CrankCounter()
            cscCrank = CrankCounter()
            if heartName == nil { heartRate = nil }
        case .heart: heartName = nil; heartRate = nil
        case .click: click?.stop(); click = nil; clickName = nil
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        let time = now
        if scanning && time >= stopScanningAt { stopScan() }
        for (role, deadline) in connectionDeadlines where time >= deadline {
            disconnect(role)
            status = "Connection timed out. Wake the device or disconnect it from other apps."
        }
        if watts != nil && time - powerAt > 4 { watts = nil }
        if cadence != nil && time - cadenceAt > 4 {
            cadence = nil
            animationRPM = nil
        }
        if speedKPH != nil && time - speedAt > 4 { speedKPH = nil }
        if heartRate != nil && time - heartAt > 6 { heartRate = nil }
        updateControl()
        shiftingTest?.tick(now: time, applied: controller.applied, easy: controller.easyAcknowledged)
        if !scanning && selected.isEmpty {
            timer?.invalidate()
            timer = nil
        }
    }

    func saveShifting(_ profile: ShiftingProfile, for device: UUID) {
        guard trainerID == device, shiftingTest == nil else { return }
        profile.save(for: device)
        shiftingPreset = profile.enabled ? profile.tuning : nil
    }

    func beginShiftingTest(_ test: ShiftingCalibration) -> Bool {
        guard trainerID == test.device, controller.state == .idle, shiftingTest == nil, canControl,
              (cadence ?? 0) >= 45, now - powerAt <= 2.2, now - cadenceAt <= 2.2 else { return false }
        shiftingTest = test
        requestControl()
        return true
    }

    func endShiftingTest(_ test: ShiftingCalibration) {
        guard shiftingTest === test else { return }
        shiftingTest = nil
        releaseControl()
    }

    func setShiftingTestTarget(_ target: TrainerControl.Target, tuning: ShiftingTuning, shift: Bool = false) {
        guard shiftingTest != nil else { return }
        controller.set(target, now: now, shift: shift, tuning: tuning)
        updateControl()
    }

    private func handleShift(_ direction: Int) {
        if let shiftingTest { shiftingTest.shift(direction) }
        else { onShift?(direction) }
    }

    func requestControl() {
        guard canControl, now - powerAt <= 4 else { return }
        controller.request()
        updateControl()
    }

    func ease() {
        controller.set(.easy, now: now)
        updateControl()
    }

    func setERG(watts: Int) {
        controller.set(.power(watts: watts), now: now)
        updateControl(ergSample: rideSample)
    }

    func setSimulation(gradePercent: Double, gear: Int, shift: Bool = false) {
        let target = TrainerControl.Target.road(gradePercent: gradePercent, gear: gear, strength: shiftStrength,
                                                tuning: shiftingPreset)
        controller.set(target, now: now, shift: shift, tuning: shiftingPreset ?? .standard)
        updateControl()
    }

    func pause() {
        controller.pause()
        updateControl()
    }

    #if os(iOS)
    func interruptControl() {
        stopScan()
        shiftingTest?.stop("Test stopped while the app was inactive.")
        if controlling || requestingControl { releaseControl() }
    }
    #endif

    func stop() { releaseControl() }

    func releaseControl() {
        controller.release()
        updateControl()
    }

    private func updateControl(ergSample: TrainerControl.RideSample? = nil) {
        let time = now
        let powerFresh = time - powerAt <= 4
        if let command = controller.next(now: time, powerFresh: powerFresh, ergSample: ergSample) {
            if let point = controlPoint, let p = point.service?.peripheral, p.state == .connected {
                p.writeValue(command.packet, for: point, type: .withResponse)
            } else {
                controller.transportFailed("Trainer connection unavailable.")
            }
        }
        if controller.state == .disconnect {
            let message = controller.message
            // Permission also expires when the BLE connection terminates.
            detach(.trainer)
            status = message
            controlStatus = message
            return
        }
        if controller.state == .idle && disconnectAfterRelease {
            let replacement = nextTrainer
            detach(.trainer)
            if let replacement { connect(replacement) }
            return
        }
        let ready = bikeDataReady && controlPoint?.isNotifying == true && powerFresh &&
            controller.state != .releasing
        if ready != canControl { canControl = ready }
        if controlling != (controller.state == .ready) { controlling = controller.state == .ready }
        if requestingControl != (controller.state == .requesting) {
            requestingControl = controller.state == .requesting
        }
        if controlStatus != controller.message { controlStatus = controller.message }
    }

    private func accept(_ reading: BikeSample.Reading, indoor: Bool) {
        let sample = reading.sample
        let time = now
        if let power = sample.watts, indoor || time - bikePowerAt > 2 {
            if indoor { bikePowerAt = time }
            powerAt = time
            if watts != power { watts = power }
        }
        if let rpm = sample.cadence, indoor || time - bikeCadenceAt > 2 {
            if indoor { bikeCadenceAt = time }
            cadenceAt = time
            animationRPM = reading.animationRPM
            if cadence != rpm { cadence = rpm }
        }
        if let kph = sample.speedKPH {
            speedAt = time
            if speedKPH != kph { speedKPH = kph }
        }
        if heartName == nil, let bpm = sample.heartRate { acceptHeart(bpm) }
    }

    private func acceptHeart(_ bpm: Int?) {
        guard let bpm, (1...254).contains(bpm) else { heartRate = nil; return }
        heartAt = now
        if heartRate != bpm { heartRate = bpm }
    }
}

extension BikeDevices: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if scanning { startScan(central) }
            return
        case .unknown: return
        case .unauthorized: status = "Allow Bluetooth in System Settings › Privacy & Security."
        case .poweredOff: status = "Turn on Bluetooth, then scan again."
        case .resetting: status = "Bluetooth restarting. Scan again shortly."
        default: status = "Bluetooth is unavailable."
        }
        scanning = false
        remembered.stop()
        for role in DeviceRole.allCases { clear(role) }
        found.removeAll()
        peripherals.removeAll()
        models.removeAll()
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard scanning else { return }
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        offer(peripheral, advertisement: advertisementData, services: services, rssi: RSSI.intValue)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard let role = role(of: peripheral), let device = selected[role] else {
            central.cancelPeripheralConnection(peripheral)
            return
        }
        connecting.remove(device.id)
        connectionDeadlines.removeValue(forKey: role)
        status = "Connected to \(device.name)."
        switch role {
        case .trainer:
            let profile = ShiftingProfile.load(for: device.id)
            shiftingPreset = profile.enabled ? profile.tuning : nil
            trainerName = device.name
            peripheral.discoverServices(BLE.trainerServices)
        case .heart:
            heartRate = nil
            heartName = device.name
            peripheral.discoverServices([BLE.heart])
        case .click:
            clickName = device.name
            // Some trainers share the controller's service. Check the full
            // service list before we send any controller greeting.
            peripheral.discoverServices(nil)
        }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        guard let role = role(of: peripheral) else { return }
        clear(role)
        status = error?.localizedDescription ?? "Connection failed. Scan and try again."
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        guard let role = role(of: peripheral), let device = selected[role] else { return }
        clear(role)
        status = "Lost \(device.name). Wake it, then reconnect."
    }
}

extension BikeDevices: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let role = role(of: peripheral) else { return }
        let services = peripheral.services ?? []
        guard error == nil, !services.isEmpty else {
            disconnect(role)
            status = error?.localizedDescription ?? "No compatible services."
            return
        }
        if role == .trainer, !services.contains(where: { $0.uuid == BLE.power || $0.uuid == BLE.fitness }) {
            disconnect(role)
            status = "This device has no training or power service."
            return
        }
        if role == .heart, !services.contains(where: { $0.uuid == BLE.heart }) {
            disconnect(role)
            status = "This device has no heart rate service."
            return
        }
        if role == .click {
            guard !services.contains(where: { $0.uuid == BLE.power || $0.uuid == BLE.fitness }),
                  services.contains(where: { ClickSession.serviceUUIDs.contains($0.uuid) }) else {
                disconnect(role)
                status = "No dedicated Click service found."
                return
            }
            click?.stop()
            let input = ClickInput(model: models[peripheral.identifier] ?? .unknown,
                onShift: { [weak self] in self?.handleShift($0) },
                onSteer: { [weak self] in self?.onSteer?($0) },
                talkEnabled: { [weak self] in self?.talkEnabled?() == true },
                onTalk: { [weak self] in self?.onTalk?($0) },
                onRideButton: { [weak self] button in
                    guard let self, self.shiftingTest == nil else { return false }
                    return self.onRideButton?(button) == true
                })
            click = ClickSession(peripheral: peripheral, input: input,
                onStatus: { [weak self] in self?.status = $0 })
        }
        // Save only after this role's services pass validation. A failed
        // replacement must leave the last working preference intact.
        if let device = selected[role] {
            remembered.remember(device, model: models[device.id])
        }
        for service in services {
            if role == .click {
                if ClickSession.serviceUUIDs.contains(service.uuid) {
                    peripheral.discoverCharacteristics(nil, for: service)
                }
                continue
            }
            let ids: [CBUUID]
            switch service.uuid {
            case BLE.deviceInfo where role == .trainer: ids = [BLE.modelNumber]
            case BLE.fitness: ids = [BLE.bikeData, BLE.control, BLE.machineStatus]
            case BLE.cadence: ids = [BLE.cadenceData]
            case BLE.power: ids = [BLE.powerData]
            case BLE.heart: ids = [BLE.heartData]
            default: continue
            }
            peripheral.discoverCharacteristics(ids, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        guard let role = role(of: peripheral) else { return }
        if let error { status = error.localizedDescription; return }
        let chars = service.characteristics ?? []
        if role == .click {
            click?.discover(chars)
            return
        }
        if service.uuid == BLE.deviceInfo, role == .trainer {
            if let model = chars.first(where: { $0.uuid == BLE.modelNumber && $0.properties.contains(.read) }) {
                peripheral.readValue(for: model)
            }
            return
        }
        for char in chars where !char.properties.intersection([.notify, .indicate]).isEmpty {
            if char.uuid == BLE.control {
                guard char.properties.contains(.write) else { continue }
                controlPoint = char
            }
            peripheral.setNotifyValue(true, for: char)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor char: CBCharacteristic,
                    error: Error?) {
        guard let role = role(of: peripheral) else { return }
        if let error { status = error.localizedDescription }
        if role == .click {
            if error == nil { click?.didUpdateNotificationState(char) }
            else { click?.interrupted() }
        } else if role == .trainer {
            if char.uuid == BLE.bikeData { bikeDataReady = char.isNotifying }
            if char.uuid == BLE.control && (error != nil || !char.isNotifying) {
                if controller.state != .idle { controller.transportFailed("Trainer control interrupted.") }
                controlPoint = nil
            }
            updateControl()
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        if role(of: peripheral) == .click { click?.readyToWrite() }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor char: CBCharacteristic, error: Error?) {
        guard let error, let role = role(of: peripheral) else { return }
        status = error.localizedDescription
        if role == .trainer && char.uuid == BLE.control {
            controller.transportFailed("Trainer write failed. Reconnect to retry.")
            updateControl()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor char: CBCharacteristic, error: Error?) {
        guard let role = role(of: peripheral) else { return }
        if role == .click && (error != nil || char.value == nil) { click?.interrupted() }
        if let error { status = error.localizedDescription; return }
        guard let data = char.value else { return }
        switch role {
        case .click: click?.didUpdateValue(char)
        case .heart:
            if char.uuid == BLE.heartData { acceptHeart(BikeSample.heart(data)) }
        case .trainer:
            switch char.uuid {
            case BLE.modelNumber:
                if data.count <= 80, let text = String(data: data, encoding: .utf8) {
                    trainerModel = ShiftingDrivetrain.model(text)
                }
            case BLE.bikeData:
                if let reading = BikeSample.indoorReading(data) { accept(reading, indoor: true) }
            case BLE.powerData:
                let reading = BikeSample.cyclingReading(data, isPower: true, crank: &powerCrank)
                if let reading { accept(reading, indoor: false) }
            case BLE.cadenceData:
                let reading = BikeSample.cyclingReading(data, isPower: false, crank: &cscCrank)
                if let reading { accept(reading, indoor: false) }
            case BLE.heartData:
                if heartName == nil { acceptHeart(BikeSample.heart(data)) }
            case BLE.control:
                let received = now
                if let timing = controller.indication(data) {
                    let queued = Int((timing.sentAt - timing.shiftAt) * 1000)
                    let response = Int((received - timing.sentAt) * 1000)
                    Self.shiftLog.info("Shift queued \(queued, privacy: .public) ms, FTMS reply \(response, privacy: .public) ms")
                    onGearResponse?(Int((received - timing.shiftAt) * 1000))
                }
                shiftingTest?.acknowledge(target: controller.applied, now: received)
                updateControl()
            case BLE.machineStatus:
                if let code = data.first {
                    controller.machineStatus(code)
                    updateControl()
                }
            default: break
            }
        }
    }
}
