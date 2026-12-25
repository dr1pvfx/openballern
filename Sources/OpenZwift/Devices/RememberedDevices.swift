import Foundation

/// Local pairing preferences only. Live readings, signal strength, and trainer
/// control always start from scratch.
struct RememberedDevices {
    private struct Entry: Codable {
        let id: UUID
        let name: String
        let clickModel: ClickModel?
    }

    private let defaults: UserDefaults?
    private var entries: [DeviceRole: Entry] = [:]
    private(set) var pending: Set<DeviceRole> = []

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        for role in DeviceRole.allCases {
            guard let data = defaults?.data(forKey: Self.key(role)),
                  let entry = try? JSONDecoder().decode(Entry.self, from: data),
                  !entry.name.isEmpty, !entries.values.contains(where: { $0.id == entry.id }) else { continue }
            entries[role] = entry
        }
    }

    private static func key(_ role: DeviceRole) -> String { "RememberedDevice.v1.\(role.rawValue)" }

    func contains(_ device: BikeDevice) -> Bool { entries[device.role]?.id == device.id }

    func clickModel(for id: UUID) -> ClickModel? {
        guard let click = entries[.click], click.id == id else { return nil }
        return click.clickModel
    }

    mutating func remember(_ device: BikeDevice, model: ClickModel? = nil) {
        for (role, entry) in entries where role != device.role && entry.id == device.id {
            forget(role)
        }
        let entry = Entry(id: device.id, name: device.name, clickModel: device.role == .click ? model : nil)
        entries[device.role] = entry
        defaults?.set(try? JSONEncoder().encode(entry), forKey: Self.key(device.role))
    }

    mutating func forget(_ role: DeviceRole) {
        pending.remove(role)
        entries.removeValue(forKey: role)
        defaults?.removeObject(forKey: Self.key(role))
    }

    /// Keep saved rows visible while a sensor is asleep. Prefer fresh scan
    /// details and never display the same peripheral under two roles.
    func rows(found: [BikeDevice]) -> [BikeDevice] {
        let saved = DeviceRole.allCases.compactMap { role -> BikeDevice? in
            guard let entry = entries[role] else { return nil }
            return found.first { $0.id == entry.id }
                ?? BikeDevice(id: entry.id, name: entry.name, role: role, rssi: 0)
        }
        return saved + found.filter { device in !saved.contains { $0.id == device.id } }
    }

    mutating func beginReconnect(excluding busy: Set<DeviceRole>) {
        pending = Set(entries.keys).subtracting(busy)
    }

    mutating func request(_ device: BikeDevice) {
        if contains(device) { pending.insert(device.role) }
    }

    func shouldReconnect(_ device: BikeDevice) -> Bool {
        pending.contains(device.role) && contains(device)
    }

    /// A manual choice, cancellation or failed connection must never be
    /// overridden by a later advertisement in the same scan.
    mutating func cancel(_ role: DeviceRole) { pending.remove(role) }
    mutating func stop() { pending.removeAll() }
}
