import SwiftUI

struct DevicesPane: View {
    @ObservedObject var game: Game
    @ObservedObject var devices: BikeDevices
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
        VStack(spacing: 12) {
            HStack {
                Text("Bluetooth devices").font(.system(size: 20, weight: .bold))
                Spacer()
                if devices.scanning { ProgressView().controlSize(.small) }
                Button(devices.scanning ? "Stop scan" : "Scan Bluetooth") {
                    devices.scanning ? devices.stopScan() : devices.scan()
                }.buttonStyle(Press(accent: true, small: true))
            }
            HStack(spacing: 9) {
                card("Trainer", devices.trainerName, "bicycle", metric(devices.watts, " W") + "   " + metric(devices.cadence, " rpm"))
                card("Heart rate", devices.heartName, "heart.fill", metric(devices.heartRate, " bpm"))
                card("Shifter", devices.clickName, "plus.forwardslash.minus", game.clickStatus)
            }
            HStack {
                Text(devices.status).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer()
                Text(devices.canControl && !devices.controlling ? "FTMS ready" : devices.controlStatus)
                    .foregroundStyle(Paint.mint).lineLimit(1)
            }
            if devices.found.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 32, weight: .semibold)).foregroundStyle(Paint.mint)
                    Text("Pedal to wake the trainer and press a Click button.").fontWeight(.semibold)
                    Text("The Cog is mechanical. Pair the trainer and Click separately.").foregroundStyle(Paint.dim)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).tile()
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(devices.found) { device in
                            let paired = devices.isSelected(device)
                            HStack {
                                Text(device.role.rawValue.uppercased()).captionStyle().frame(width: 92, alignment: .leading)
                                Text(device.name).fontWeight(.bold).lineLimit(1)
                                Spacer()
                                if device.rssi != 0 { Text("\(device.rssi) dBm").foregroundStyle(Paint.dim) }
                                Button(devices.connecting.contains(device.id) ? "Cancel" : paired ? "Disconnect" : "Connect") {
                                    if paired { devices.disconnect(device.role) }
                                    else {
                                        if device.role == .trainer {
                                            game.source = .bluetooth
                                        }
                                        devices.connect(device)
                                    }
                                }.buttonStyle(Press(accent: !paired, small: true))
                            }.padding(.horizontal, 12).frame(height: 46).tile()
                        }
                    }
                }
            }
            HStack(spacing: 12) {
                Text("Pairing reads sensors only. Close other trainer apps before riding or testing.")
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

    private func metric(_ value: Int?, _ unit: String) -> String { value.map { String($0) + unit } ?? "–" }
    private func card(_ label: String, _ name: String?, _ icon: String, _ data: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(label.uppercased(), systemImage: icon).captionStyle(name == nil ? Paint.dim : Paint.mint)
            Text(name ?? "Not connected").lineLimit(1).font(.system(size: 16, weight: .bold))
            Text(name == nil ? "–" : data).lineLimit(1).foregroundStyle(Paint.dim)
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).tile()
    }
}
