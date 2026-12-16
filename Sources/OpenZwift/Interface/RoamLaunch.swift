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

    init(route: RealTrack) {
        let p = route.coordinate(at: 0)
        let f = route.sample(0).forward
        let heading = atan2(Double(f.x), -Double(f.z)) * 180 / .pi
        // The name and the rest of the track are not needed for roaming.
        self.init(RoamStart(name: "GPX start", latitude: p.latitude, longitude: p.longitude,
                            bearing: heading < 0 ? heading + 360 : heading))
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
    let route: RealTrack?
    @State private var draft = RoamDraft()
    @State private var consent = false
    @State private var weather = RideWeatherSettings()
    @State private var fromRoute = false

    private var places: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("STARTING POINT").captionStyle()
            HStack(spacing: 5) {
                ForEach(RoamDraft.presets, id: \.name) { preset in
                    Button {
                        draft = RoamDraft(preset)
                        fromRoute = false
                    } label: {
                        Text(preset.name).font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity).frame(height: 32).tile(draft.name == preset.name)
                    }.buttonStyle(.plain)
                }
            }
            if let route {
                Button {
                    draft = RoamDraft(route: route)
                    fromRoute = true
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "mappin")
                        Text("Use GPX start").fontWeight(.semibold)
                        Text(route.name).foregroundStyle(Paint.dim).lineLimit(1)
                        Spacer(minLength: 0)
                    }.font(.system(size: 13)).padding(.horizontal, 12).frame(height: 32).tile(fromRoute)
                }.buttonStyle(.plain).help("Use only the first point and heading. You steer from there.")
            } else {
                Text("Choose a city or enter a point on a street.").foregroundStyle(Paint.dim).frame(height: 32)
            }
            HStack(spacing: 9) {
                field("LATITUDE", $draft.latitude)
                field("LONGITUDE", $draft.longitude)
            }
            if draft.start == nil {
                Text("Latitude ±85°  ·  Longitude ±180°").foregroundStyle(Paint.gold)
            } else {
                Text(fromRoute ? "Start here and steer freely. No route to follow." :
                        "Edit both coordinates for a custom start.")
                    .foregroundStyle(Paint.dim)
            }
            Divider()
            HStack(spacing: 14) {
                RoamCompass(degrees: draft.bearing, size: 52)
                VStack(spacing: 5) {
                    HStack {
                        Text("HEADING").captionStyle()
                        Spacer()
                        Text(RoamCompass.label(draft.bearing)).digits(15).foregroundStyle(Paint.mint)
                    }
                    Slider(value: $draft.bearing, in: 0...360)
                        .accessibilityLabel("Preferred starting heading")
                        .accessibilityValue(RoamCompass.label(draft.bearing))
                }
            }
            Text("Starts on a nearby street in the closest direction.")
                .font(.system(size: 12)).foregroundStyle(Paint.dim)
        }
    }

    private func field(_ label: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).captionStyle()
            TextField("Decimal degrees", text: Binding(get: { value.wrappedValue }, set: {
                value.wrappedValue = $0
                draft.name = "Custom start"
                fromRoute = false
            })).fieldStyle().monospacedDigit().accessibilityLabel(label)
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            places.padding(16).frame(width: 364).frame(maxHeight: .infinity, alignment: .center).tile()
            VStack(alignment: .leading, spacing: 10) {
                Label("Steer your ride", systemImage: "steeringwheel")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                RoamControlsGuide(controls: game.roamControls)
                Divider()
                Toggle("Allow online maps", isOn: $consent)
                    .toggleStyle(.switch).font(.system(size: 14, weight: .semibold)).help(MapHelp.roam)
                Text(MapHelp.roam).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
                WeatherPicker(settings: $weather)
                HStack {
                    #if os(macOS)
                    Text("Finish anytime with F").foregroundStyle(Paint.dim)
                    #else
                    Text("Finish anytime").foregroundStyle(Paint.dim)
                    #endif
                    Spacer()
                    Button("Use free roam") {
                        guard consent, let start = draft.start else { return }
                        game.chooseRoam(start)
                        if game.ride.roam != nil { game.weatherSettings = weather }
                    }.buttonStyle(Press(accent: true, small: true))
                        .disabled(!consent || draft.start == nil || !game.preview)
                }
            }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center).tile()
        }
        .font(.system(size: 13))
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
