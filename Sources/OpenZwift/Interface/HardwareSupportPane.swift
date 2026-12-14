import SwiftUI

struct HardwareSupportPane: View {
    @ObservedObject var online: Multiplayer
    @StateObject private var support: HardwareSupportSession
    @Environment(\.dismiss) private var dismiss

    init(online: Multiplayer, devices: BikeDevices) {
        self.online = online
        _support = StateObject(wrappedValue: HardwareSupportSession { id in
            !devices.found.contains { $0.id == id && devices.isSelected($0) }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Hardware Support", systemImage: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 21, weight: .heavy, design: .rounded))
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(Press(small: true))
                    .disabled(support.stage == .uploading)
            }

            if let package = support.package {
                ticket(package)
            } else {
                #if os(macOS)
                Text(support.available
                     ? "Ask your connected assistant to help with your device or prepare a support ticket."
                     : "The assistant connection is unavailable. Reopen this panel to try again.")
                    .foregroundStyle(Paint.dim)
                #else
                TicketDraft(session: support, probe: support.probe)
                #endif
                HardwareDiagnostics(probe: support.probe)
            }
        }
        .font(.system(size: 13))
        .padding(22)
        .frame(width: 615, height: 525)
        .background(Paint.ink)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(support.stage == .uploading)
        #if os(macOS)
        .onAppear { support.start() }
        #endif
        .onDisappear { support.stop() }
    }

    private func ticket(_ package: HardwareSupportPackage) -> some View {
        let upload = online.hardwareSupportUpload
        return VStack(alignment: .leading, spacing: 12) {
            Text(package.model).font(.system(size: 17, weight: .bold))
            switch support.stage {
            case .prepared:
                Text("Review the package below. Ask your assistant to submit it when you’re ready.").foregroundStyle(Paint.dim)
            case .awaitingConfirmation, .uploading:
                if let upload {
                    Text("This package will be sent to \(upload.server.url.absoluteString) for hardware support.")
                        .foregroundStyle(Paint.dim)
                } else {
                    Text("Set a valid server address in Online before sending a ticket.").foregroundStyle(Paint.gold)
                }
            case .submitted:
                if let receipt = support.receipt {
                    Label("Ticket received", systemImage: "checkmark.circle.fill").foregroundStyle(Paint.mint)
                    Text(receipt.ticketID.uuidString).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                }
            case .noDraft:
                EmptyView()
            }

            ScrollView {
                Text(verbatim: preview(package))
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .tile()
            .accessibilityLabel("Support ticket package")

            if let error = support.uploadError { Text(error).foregroundStyle(Paint.gold) }
            HStack {
                Button(support.stage == .submitted ? "Start another ticket" : "Discard draft") { support.discard() }
                    .buttonStyle(Press(small: true))
                    .disabled(support.stage == .uploading)
                Spacer()
                if support.stage == .uploading {
                    ProgressView("Uploading ticket…").controlSize(.small)
                } else if support.stage == .awaitingConfirmation, let upload {
                    Button("Upload ticket") { Task { await support.approve(upload.send) } }
                        .buttonStyle(Press(accent: true, small: true))
                }
            }
        }
    }

    private func preview(_ package: HardwareSupportPackage) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(package) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

private struct HardwareDiagnostics: View {
    @ObservedObject var probe: HardwareProbe
    @State private var includeSamples = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(probe.message).frame(maxWidth: .infinity, alignment: .leading)
                if probe.phase == .scanning {
                    Button("Stop scan") { probe.stopScan() }.buttonStyle(Press(small: true))
                } else {
                    Button(probe.capture == nil ? "Scan Bluetooth" : "Scan again") { probe.scan() }
                        .buttonStyle(Press(accent: true, small: true))
                        .disabled(probe.busy)
                }
            }
            Toggle("Include short Bluetooth notification samples", isOn: $includeSamples)
                .disabled(probe.busy && probe.phase != .scanning)
                .help("Samples may contain device data, including heart-rate values for a heart-rate sensor.")
            if probe.candidates.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    if probe.busy { ProgressView().controlSize(.small) }
                    #if os(macOS)
                    Text("Your assistant can read diagnostics from the device you select. Nearby device names stay in this panel.")
                    Text("For USB or ANT+ hardware, tell your assistant the model, firmware if known, and what happens when you try to connect.")
                    #else
                    Text("Select your own Bluetooth device to inspect it. Nearby names stay on this iPad. Optional notification samples may include heart rate.")
                    Text("You can also prepare a ticket without scanning. You’ll see the entire report before you decide whether to upload it.")
                    #endif
                }
                .foregroundStyle(Paint.dim)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .tile()
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(probe.candidates) { device in
                            HStack {
                                Text(verbatim: device.name).fontWeight(.semibold).lineLimit(1)
                                Spacer()
                                if device.rssi != -127 { Text("\(device.rssi) dBm").foregroundStyle(Paint.dim) }
                                Button("Inspect") { probe.inspect(device, includeSamples: includeSamples) }
                                    .buttonStyle(Press(small: true))
                                    .accessibilityLabel("Inspect \(device.name)")
                            }.padding(9).tile()
                        }
                    }
                }
            }
        }
    }
}
