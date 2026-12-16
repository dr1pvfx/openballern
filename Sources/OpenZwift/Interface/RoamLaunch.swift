import SwiftUI

struct RoamDraft {
    // Public street locations via FOSSGIS OSRM bicycle routing, © OpenStreetMap
    // contributors (ODbL). Displaying these presets makes no network requests.
    static let presets = [
        RoamStart(name: "Hamburg", latitude: 53.557960, longitude: 9.997469, bearing: 111),
        RoamStart(name: "Berlin", latitude: 52.516999, longitude: 13.386507, bearing: 84),
        RoamStart(name: "Amsterdam", latitude: 52.375174, longitude: 4.895565, bearing: 38)
    ]

    var name: String
    var latitude, longitude: String
    var bearing: Double

    init(_ start: RoamStart = Self.presets[0]) {
        name = start.name
        latitude = String(format: "%.7f", start.latitude)
        longitude = String(format: "%.7f", start.longitude)
        bearing = start.bearing
    }

    /// Both fields accept a pasted latitude, longitude pair. A bare decimal
    /// comma still belongs to a single value. Use ";" between localized values.
    mutating func edit(_ text: String, in field: WritableKeyPath<RoamDraft, String>) {
        name = "Custom start"
        if text.utf8.count <= 64, coordinate(text) == nil {
            let pair = text.components(separatedBy: text.contains(";") ? ";" : ",")
            if pair.count == 2, coordinate(pair[0]) != nil, coordinate(pair[1]) != nil {
                latitude = pair[0].trimmingCharacters(in: .whitespacesAndNewlines)
                longitude = pair[1].trimmingCharacters(in: .whitespacesAndNewlines)
                return
            }
        }
        self[keyPath: field] = text
    }

    private func coordinate(_ text: String) -> Double? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-")
        guard value.utf8.count <= 24, value.allSatisfy({ "0123456789.+-".contains($0) }),
              let number = Double(value), number.isFinite else { return nil }
        return number
    }

    var start: RoamStart? {
        guard let lat = coordinate(latitude), let lon = coordinate(longitude) else { return nil }
        let start = RoamStart(name: name, latitude: lat, longitude: lon, bearing: bearing)
        return start.valid ? start : nil
    }
}

struct RoamLaunch: View {
    @ObservedObject var game: Game
    var route: RealTrack?
    @State private var draft = RoamDraft()
    @State private var consent = false
    @State private var weather = RideWeatherSettings()
    @State private var advanced = false

    private var places: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("GPS starting point", systemImage: "mappin.and.ellipse")
                .font(.system(size: 20, weight: .heavy, design: .rounded))
            Text("Pick a city or enter coordinates. You’ll start on a nearby street and steer from there.")
                .foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                ForEach(RoamDraft.presets, id: \.name) { preset in
                    let selected = draft.name == preset.name
                    Button { draft = RoamDraft(preset) } label: {
                        Text(preset.name).fontWeight(.semibold)
                            .frame(maxWidth: .infinity).frame(height: 40).tile(selected)
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            HStack(spacing: 10) {
                field("LATITUDE", \.latitude)
                field("LONGITUDE", \.longitude)
            }
            if draft.start == nil {
                Text("Use decimal degrees within ±85° latitude and ±180° longitude.").foregroundStyle(Paint.gold)
            } else {
                Text("Paste both into either field, like 53.558, 9.997.").foregroundStyle(Paint.dim)
            }
            Spacer(minLength: 0)
            Button { advanced = true } label: {
                Label("Advanced options", systemImage: "slider.horizontal.3")
            }.buttonStyle(Press(small: true))
                .help("Adjust heading, steering and weather.")
                .popover(isPresented: $advanced) { options }
        }
    }

    private func field(_ label: String, _ key: WritableKeyPath<RoamDraft, String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).captionStyle()
            TextField("Decimal degrees", text: Binding(
                get: { draft[keyPath: key] },
                set: { draft.edit($0, in: key) }
            )).fieldStyle().monospacedDigit().accessibilityLabel(label)
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Advanced options").font(.headline)
                Spacer()
                Button("Done") { advanced = false }.buttonStyle(Press(small: true))
            }
            HStack(spacing: 14) {
                RoamCompass(degrees: draft.bearing, size: 52)
                VStack(spacing: 5) {
                    HStack {
                        Text("STARTING HEADING").captionStyle()
                        Spacer()
                        Text(RoamCompass.label(draft.bearing)).digits(15).foregroundStyle(Paint.mint)
                    }
                    Slider(value: $draft.bearing, in: 0...360)
                        .accessibilityLabel("Preferred starting heading")
                        .accessibilityValue(RoamCompass.label(draft.bearing))
                }
            }
            Divider()
            RoamControlsGuide(controls: game.roamControls)
            Divider()
            WeatherPicker(settings: $weather)
        }.padding(18).frame(width: 396).preferredColorScheme(.dark)
    }

    private var markers: [RealLocation] {
        guard let start = draft.start else { return [] }
        return [RealLocation(id: "me", name: start.name, latitude: start.latitude,
                             longitude: start.longitude, trackID: "")]
    }

    var body: some View {
        HStack(spacing: 22) {
            places.frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 10) {
                // Coastlines ship with the app. No map request until the rider opts in.
                EarthMap(markers: markers, selected: "me").accessibilityHidden(true)
                Toggle("Allow online maps", isOn: $consent)
                    .toggleStyle(.switch).font(.system(size: 14, weight: .semibold)).help(MapHelp.roam)
                Text(MapHelp.roam).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                Button {
                    guard consent, let start = draft.start else { return }
                    game.chooseRoam(start)
                    if game.ride.roam != nil { game.weatherSettings = weather }
                } label: {
                    Label("Use free roam", systemImage: "location.fill").frame(maxWidth: .infinity)
                }.buttonStyle(Press(accent: true))
                    .disabled(!consent || draft.start == nil || !game.preview)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(16).tile().font(.system(size: 14))
        .onAppear {
            if let start = game.world.track?.roamStart { draft = RoamDraft(start) }
            consent = false
            weather = game.weatherSettings
        }
    }
}

struct RoamControlsGuide: View {
    @ObservedObject var controls: RoamControls

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            #if os(macOS)
            Label("← → or A / D steer    ·    X brakes    ·    ↑ ↓ shift", systemImage: "keyboard")
            #else
            Label("Hold the arrows to steer and the hand to brake.", systemImage: "hand.tap")
            #endif
            Label {
                Text(controls.controllerName.map { $0 + "  ·  Stick / D-pad  ·  Trigger brakes" }
                     ?? "Gamepad  ·  Left stick or D-pad  ·  Trigger brakes")
                    .foregroundStyle(Paint.dim).lineLimit(1).minimumScaleFactor(0.82)
            } icon: { Image(systemName: "gamecontroller") }
            Toggle("Zwift Click steering   − left   + right", isOn: $controls.clickSteering)
                .toggleStyle(.switch)
                .help("Turn Click presses into short steering pulses. Use ↑ and ↓ for gears or ERG target power. Click v2 arrows steer separately.")
        }.font(.system(size: 13, weight: .medium))
    }
}
