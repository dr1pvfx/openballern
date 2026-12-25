import SwiftUI

struct DevicesPane: View {
    @ObservedObject var game: Game
    @ObservedObject var devices: BikeDevices
    var guided = false
    private enum DeviceSheet: Identifiable {
        case hardwareSupport
        case calibration(ShiftingCalibration)

        var id: String {
            switch self {
            case .hardwareSupport: "hardwareSupport"
            case .calibration: "calibration"
            }
        }
    }

    @State private var sheet: DeviceSheet?
    var body: some View {
        let rows = devices.rows
        VStack(spacing: 12) {
            HStack {
                Text(guided ? "Pair your trainer" : "Bluetooth devices").font(.system(size: 20, weight: .bold))
                Spacer()
                if devices.scanning { ProgressView().controlSize(.small) }
                Button(devices.scanning ? "Stop scan" : "Scan Bluetooth") {
                    devices.scanning ? devices.stopScan() : devices.scan()
                }.buttonStyle(Press(accent: !guided || !devices.canControl, small: true))
                    .help("Look for nearby trainers, heart rate monitors and shifters.")
            }
            HStack(spacing: 9) {
                card("Trainer", devices.trainerName, "bicycle", metric(devices.watts, " W") + "   " + metric(devices.cadence, " rpm"))
                card(guided ? "Heart rate · optional" : "Heart rate", devices.heartName, "heart.fill", metric(devices.heartRate, " bpm"))
                card(guided ? "Shifter · optional" : "Shifter", devices.clickName, "plus.forwardslash.minus", game.clickStatus)
            }
            HStack {
                Text(devices.status).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer()
                if devices.trainerName != nil {
                    Text(devices.canControl && !devices.controlling ? "Trainer ready" : devices.controlStatus)
                        .foregroundStyle(Paint.mint).lineLimit(1)
                        .help("The trainer must support Bluetooth FTMS control to start a ride.")
                }
            }
            if guided && rows.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 30, weight: .semibold)).foregroundStyle(Paint.mint)
                    Text("Pedal to wake your trainer.").font(.headline)
                    Text("Close other trainer apps, then choose Scan Bluetooth and connect your trainer.")
                        .foregroundStyle(Paint.dim)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).tile()
            } else if rows.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 32, weight: .semibold)).foregroundStyle(Paint.mint)
                    Text("Pedal to wake the trainer and press a Click button.").fontWeight(.semibold)
                    Text("The Cog is mechanical. Pair the trainer and Click separately.").foregroundStyle(Paint.dim)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).tile()
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(rows) { device in
                            deviceRow(device)
                        }
                    }
                }
            }
            if !guided {
                HStack(spacing: 12) {
                    Text(game.usesControl && !game.paused
                         ? "Pair sensors as you ride. Disconnecting the trainer pauses the ride."
                         : "Pairing reads sensors only. Close other trainer apps before riding or testing.")
                        .foregroundStyle(Paint.dim).font(.system(size: 13))
                    Spacer()
                    Button("Hardware Support") {
                        devices.stopScan()
                        sheet = .hardwareSupport
                    }.buttonStyle(Press(small: true))
                        .disabled(!game.preview)
                        .help("Finish your ride before running hardware diagnostics.")
                    Button("Fine-tune shifting") {
                        if let id = devices.trainerID {
                            sheet = .calibration(ShiftingCalibration(devices: devices, device: id, ftp: game.library.rider.ftp))
                        }
                    }.buttonStyle(Press(small: true))
                        .disabled(devices.trainerID == nil || !game.preview)
                        .help("Pair a trainer and finish any active ride to calibrate virtual shifting.")
                }
            }
        }.font(.system(size: 14))
            .rideSheet(item: $sheet) { sheet in
                switch sheet {
                case .hardwareSupport:
                    HardwareSupportPane(online: game.online, devices: devices)
                case .calibration(let session):
                    ShiftingCalibrationPane(session: session, devices: devices).preferredColorScheme(.dark)
                }
            }
    }

    private func deviceRow(_ device: BikeDevice) -> some View {
        let paired = devices.isSelected(device)
        let saved = devices.remembered.contains(device)
        let searching = devices.remembered.shouldReconnect(device)
        let busy = searching || devices.connecting.contains(device.id)
        let action = busy ? "Cancel" : paired ? "Disconnect" : saved ? "Reconnect" : "Connect"
        return HStack {
            Text(device.role.rawValue.uppercased()).captionStyle().frame(width: 92, alignment: .leading)
            Text(device.name).fontWeight(.bold).lineLimit(1)
            if saved {
                Text(searching ? "Searching…" : "Saved").foregroundStyle(Paint.mint)
            }
            Spacer()
            if device.rssi != 0 { Text("\(device.rssi) dBm").foregroundStyle(Paint.dim) }
            if saved && !paired {
                Button("Forget") { devices.forget(device) }
                    .buttonStyle(Press(small: true))
                    .help("Remove this device from automatic startup connections.")
            }
            Button(action) {
                if searching { devices.cancelReconnect(device) }
                else if paired { devices.disconnect(device.role) }
                else {
                    if device.role == .trainer { game.source = .bluetooth }
                    devices.connect(device)
                }
            }.buttonStyle(Press(accent: !paired && !searching, small: true))
        }.padding(.horizontal, 12).frame(height: 46).tile()
    }

    private func metric(_ value: Int?, _ unit: String) -> String { value.map { String($0) + unit } ?? "–" }
    private func card(_ label: String, _ name: String?, _ icon: String, _ data: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(label.uppercased(), systemImage: icon).captionStyle(name == nil ? Paint.dim : Paint.mint)
            Text(name ?? "Not connected").lineLimit(1).font(.system(size: 16, weight: .bold))
            Text(name == nil ? "–" : data).lineLimit(1).foregroundStyle(Paint.dim)
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).tile()
    }
}
