import SwiftUI

struct WeatherPicker: View {
    @Binding var settings: RideWeatherSettings
    var onEditingChanged: ((Bool) -> Void)?
    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Weather").font(.system(size: 13, weight: .semibold)).fixedSize()
                Picker("Weather", selection: Binding(get: { settings.mode }, set: { mode in
                    settings.mode = mode
                    editing = mode == .manual
                })) {
                    ForEach(RideWeatherSettings.Mode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }.labelsHidden().pickerStyle(.segmented)
                    .help("Off gives calm, dry roads. Live checks the route’s weather. Manual lets you set the conditions.")
            }
            if let sample = settings.manual {
                Button { editing = true } label: {
                    HStack {
                        Image(systemName: sample.symbol)
                        Text(String(format: "%.0f km/h %@ · %.1f mm/h · %02d:00", settings.windKPH,
                                    sample.compass, settings.rainMM, sample.manualHour ?? 12))
                        Spacer(minLength: 0)
                        Image(systemName: "slider.horizontal.3")
                    }.font(.system(size: 12, weight: .bold)).foregroundStyle(Paint.mint)
                        .padding(.horizontal, 10).frame(height: 32).tile()
                }.buttonStyle(.plain)
                    .accessibilityLabel("Edit manual weather")
                    .help("Set wind direction, wind speed, rain and time of day.")
                    .popover(isPresented: $editing) { ManualWeatherEditor(settings: $settings) }
            } else if settings.mode == .live {
                Text("Open-Meteo gets your approximate position on the route.")
                    .font(.system(size: 12)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                    .help(MapHelp.weather)
            }
        }
        .onChange(of: editing) { _, value in onEditingChanged?(value) }
    }
}

struct ManualWeatherEditor: View {
    @Binding var settings: RideWeatherSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Manual weather").font(.system(size: 20, weight: .bold, design: .rounded))
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(Press(accent: true, small: true))
            }
            slider("Wind from", $settings.fromDegrees, 0...355, 5,
                   "\(settings.manual?.compass ?? "")  ·  \(Int(settings.fromDegrees))°")
            slider("Wind speed", $settings.windKPH, 0...60, 1, "\(Int(settings.windKPH)) km/h")
            slider("Rain", $settings.rainMM, 0...12, 0.5,
                   settings.rainMM == 0 ? "Dry" : String(format: "%.1f mm/h", settings.rainMM))
            slider("Time of day", $settings.hour, 0...23, 1, String(format: "%02d:00", Int(settings.hour)))
            Text("Wind and rain affect speed and trainer resistance. The sky stays at your chosen hour.")
                .font(.system(size: 13)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
        }.padding(20).frame(width: 350).preferredColorScheme(.dark)
    }

    private func slider(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                        _ step: Double, _ detail: String) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(label).font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(detail).digits(14).foregroundStyle(Paint.mint)
            }
            Slider(value: value, in: range, step: step).accessibilityLabel(label).accessibilityValue(detail)
        }
    }
}
