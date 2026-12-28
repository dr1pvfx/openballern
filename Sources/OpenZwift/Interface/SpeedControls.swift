import SwiftUI

struct SpeedControls: View {
    @Binding var draft: SpeedDraft
    let preview: RideSetupPreview?
    let automatic: SpeedModel
    @State private var calibrating = false

    var body: some View {
        VStack(spacing: 10) {
            if let preview {
                RideSetupSummary(preview: preview)
            } else {
                Label(draft.message ?? "Check your measurements.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Paint.gold).padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, alignment: .leading).frame(height: RideSetupSummary.height).tile()
            }
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Picker("Speed settings", selection: $calibrating) {
                        Text("Position & road").tag(false)
                        Text("Calibration").tag(true)
                    }.labelsHidden().pickerStyle(.segmented)
                        .help("Choose ride conditions or enter measurements to replace the automatic estimates.")
                    Spacer(minLength: 4)
                    Text("NEXT RIDE").captionStyle(Paint.mint)
                }
                if calibrating {
                    calibration
                } else {
                    conditions
                }
            }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).tile()
        }.frame(width: 460)
    }

    @ViewBuilder private var conditions: some View {
        choices("RIDING POSITION", selection: $draft.position, values: SpeedSettings.Position.allCases)
            .help("Auto follows your handlebars. Upright exposes more of your body to the wind. Hoods, Drops and Aero progressively lower your torso.")
        HStack(spacing: 14) {
            choices("ROAD SURFACE", selection: $draft.surface, values: RoadSurface.allCases)
                .help("Choose paved roads, compacted tracks or loose ground. Tyres roll differently on each surface.")
            choices("BLUETOOTH POWER", selection: $draft.meter, values: SpeedSettings.PowerMeter.allCases)
                .help("Choose where your sensor measures power. Pedal and crank readings include power lost in the chain. Demo always simulates pedal power.")
        }
        Text(conditionNote).font(.system(size: 12)).foregroundStyle(Paint.dim)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var conditionNote: String {
        if let message = draft.message { return "Open Calibration. " + message }
        if preview?.dragSource == .minimum || preview?.rollingSource == .minimum ||
            (draft.preset == .virtualRacing && draft.surface == .paved && !automatic.usesRacingTyres) {
            return "This bike sets a minimum for drag or rolling resistance. Lower calibration values have no effect."
        }
        if draft.settings.cda != nil {
            return "Manual CdA overrides your position. Clear the drag field in Calibration to see how posture affects speed."
        }
        if draft.settings.crr != nil {
            return "Manual Crr overrides the tyres and surface. Clear the rolling field in Calibration to use their estimate."
        }
        if draft.preset == .virtualRacing {
            return draft.surface == .paved
                ? "Virtual Racing uses road tyres on pavement and reduces the effect of rider size on air drag."
                : "Virtual Racing reduces the effect of rider size on air drag. Off pavement, your fitted tyres set rolling resistance."
        }
        return "Realistic uses your fitted tyres and estimates drag from your size, position and equipment."
    }

    @ViewBuilder private var calibration: some View {
        HStack(spacing: 10) {
            entry("Loaded bike · kg", String(format: "%.2f", automatic.bikeKg), $draft.bike,
                  "Enter the bike with wheels, bottles and luggage, excluding the rider. This replaces the estimated bike weight.")
            entry("Drag · CdA m²", String(format: "%.4f", automatic.cda), $draft.area,
                  "Enter measured rider and bike drag area for your position. The windbreak adds drag separately.")
            entry("Rolling · Crr", String(format: "%.4f", automatic.crr), $draft.rolling,
                  "Enter a dry rolling coefficient to replace the tyre and road estimate. Rain and snow still add resistance.")
        }
        Text("Blank fields follow your preset. Measurements apply to both presets and every bike on this profile.")
            .font(.system(size: 12)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
        Button("Clear measurements") {
            draft.bike = ""
            draft.area = ""
            draft.rolling = ""
        }.buttonStyle(Press(small: true))
            .disabled(draft.bike.isEmpty && draft.area.isEmpty && draft.rolling.isEmpty)
            .help("Return to automatic estimates while keeping your position, surface and power meter.")
    }

    private func choices<T>(_ title: String, selection: Binding<T>, values: [T]) -> some View
    where T: RawRepresentable & Hashable, T.RawValue == String {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).captionStyle()
            Picker(title, selection: selection) {
                ForEach(values, id: \.self) { item in
                    Text(item.rawValue.prefix(1).uppercased() + item.rawValue.dropFirst()).tag(item)
                }
            }.labelsHidden().pickerStyle(.segmented)
        }
    }

    private func entry(_ title: String, _ estimate: String, _ value: Binding<String>, _ help: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Paint.dim)
            TextField(estimate, text: value).fieldStyle().accessibilityLabel(title).accessibilityHint(help)
        }.help(help)
    }
}
