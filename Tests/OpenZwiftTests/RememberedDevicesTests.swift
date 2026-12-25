import XCTest
@testable import OpenZwift

final class RememberedDevicesTests: XCTestCase {
    private let trainer = BikeDevice(id: UUID(), name: "Bike", role: .trainer, rssi: -53)
    private let heart = BikeDevice(id: UUID(), name: "Chest strap", role: .heart, rssi: -42)
    private let click = BikeDevice(id: UUID(), name: "Click", role: .click, rssi: -76)

    private func isolatedDefaults() throws -> UserDefaults {
        let suite = "RememberedDevicesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    @MainActor
    func testStartupSearchNeedsNoViewAndNeverRequestsControl() throws {
        let defaults = try isolatedDefaults()
        var starts = 0
        let first = BikeDevices(defaults: defaults) { _ in starts += 1; return nil }
        first.reconnectSaved()
        XCTAssertFalse(first.scanning)
        XCTAssertEqual(starts, 0)

        var saved = RememberedDevices(defaults: defaults)
        saved.remember(trainer)
        saved.remember(heart)
        let restarted = BikeDevices(defaults: defaults) { _ in starts += 1; return nil }
        restarted.reconnectSaved()
        XCTAssertEqual(starts, 1)
        XCTAssertTrue(restarted.scanning)
        XCTAssertEqual(restarted.remembered.pending, [.trainer, .heart])
        XCTAssertNil(restarted.trainerName)
        XCTAssertFalse(restarted.canControl)
        XCTAssertFalse(restarted.requestingControl)
        XCTAssertFalse(restarted.controlling)
        restarted.cancelReconnect(trainer)
        XCTAssertTrue(restarted.scanning)
        restarted.forget(heart)
        XCTAssertFalse(restarted.scanning)
        XCTAssertTrue(restarted.remembered.pending.isEmpty)
        restarted.disconnectAll()
        XCTAssertEqual(RememberedDevices(defaults: defaults).rows(found: []).map(\.id), [trainer.id])
    }

    func testFirstLaunchAndForgottenDevicesNeedNoBluetooth() throws {
        let defaults = try isolatedDefaults()
        var devices = RememberedDevices(defaults: defaults)
        devices.beginReconnect(excluding: [])
        XCTAssertTrue(devices.pending.isEmpty)
        devices.remember(trainer)
        devices.forget(.trainer)
        var restored = RememberedDevices(defaults: defaults)
        restored.beginReconnect(excluding: [])
        XCTAssertTrue(restored.pending.isEmpty)
        restored.request(trainer)
        XCTAssertTrue(restored.pending.isEmpty)
    }

    func testRestartRestoresLabelsAndClickSideWithoutSignalOrActiveSearch() throws {
        let defaults = try isolatedDefaults()
        var devices = RememberedDevices(defaults: defaults)
        devices.remember(click, model: .left)
        devices.remember(heart)
        devices.remember(trainer)
        devices.beginReconnect(excluding: [])
        let restored = RememberedDevices(defaults: defaults)
        let rows = restored.rows(found: [])
        XCTAssertEqual(rows.map(\.id), [trainer.id, heart.id, click.id])
        XCTAssertEqual(rows.map(\.name), [trainer.name, heart.name, click.name])
        XCTAssertTrue(rows.allSatisfy { $0.rssi == 0 })
        XCTAssertEqual(restored.clickModel(for: click.id), .left)
        XCTAssertNil(restored.clickModel(for: UUID()))
        XCTAssertTrue(restored.pending.isEmpty)
    }

    func testReconnectRequiresExactIdentityAndRoleAndYieldsToManualChoices() throws {
        var devices = RememberedDevices(defaults: try isolatedDefaults())
        devices.remember(trainer)
        devices.remember(heart)
        devices.remember(click)
        devices.beginReconnect(excluding: [.heart])
        XCTAssertFalse(devices.shouldReconnect(heart))
        XCTAssertFalse(devices.shouldReconnect(BikeDevice(id: UUID(), name: trainer.name, role: .trainer, rssi: -30)))
        XCTAssertFalse(devices.shouldReconnect(BikeDevice(id: trainer.id, name: trainer.name, role: .click, rssi: -30)))
        XCTAssertTrue(devices.shouldReconnect(trainer))
        devices.cancel(.trainer)
        XCTAssertFalse(devices.shouldReconnect(trainer))
        XCTAssertTrue(devices.shouldReconnect(click))
        devices.stop()
        XCTAssertFalse(devices.shouldReconnect(click))
        XCTAssertTrue(devices.contains(click))
        devices.request(click)
        XCTAssertEqual(devices.pending, [.click])
    }

    func testFreshDiscoveryReplacesPlaceholderAndOnlyRememberingChangesPreference() throws {
        let defaults = try isolatedDefaults()
        var devices = RememberedDevices(defaults: defaults)
        devices.remember(trainer)
        devices.remember(heart)
        let nearby = BikeDevice(id: UUID(), name: trainer.name, role: .trainer, rssi: -65)
        let updated = BikeDevice(id: trainer.id, name: "New name", role: .trainer, rssi: -40)
        let rows = devices.rows(found: [nearby, updated])
        XCTAssertEqual(rows.map(\.id), [trainer.id, heart.id, nearby.id])
        XCTAssertEqual(rows.first?.name, updated.name)
        XCTAssertEqual(rows.first?.rssi, updated.rssi)
        XCTAssertTrue(RememberedDevices(defaults: defaults).contains(trainer))
        devices.remember(nearby)
        let restored = RememberedDevices(defaults: defaults)
        XCTAssertTrue(restored.contains(nearby))
        XCTAssertFalse(restored.contains(trainer))
        XCTAssertTrue(restored.contains(heart))
    }

    func testForgetCancelsPendingReconnectAndSurvivesRestart() throws {
        let defaults = try isolatedDefaults()
        var devices = RememberedDevices(defaults: defaults)
        devices.remember(trainer)
        devices.remember(click, model: .right)
        devices.beginReconnect(excluding: [])
        devices.forget(.click)
        XCTAssertEqual(devices.pending, [.trainer])
        let restored = RememberedDevices(defaults: defaults)
        XCTAssertNil(restored.clickModel(for: click.id))
        XCTAssertEqual(restored.rows(found: []).map(\.id), [trainer.id])
        XCTAssertEqual(restored.rows(found: [click]).map(\.id), [trainer.id, click.id])
    }
}
