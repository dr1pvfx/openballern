import SwiftUI

struct EarthHUD: View {
    @ObservedObject var game: Game
    @ObservedObject var scenery: RealScenery
    @ObservedObject var conditions: LocalWeather
    @ObservedObject var online: Multiplayer
    let track: RealTrack
    @State private var credits = false
    @State private var aerial = false
    private var ride: Ride { game.ride }

    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            Button { game.expandedMap.toggle() } label: {
                VStack(spacing:7) {
                    HStack {
                        Image(systemName:"map.fill").foregroundStyle(Paint.mint)
                        if let gate = track.outbound?.length {
                            let remaining = gate - ride.routeDistance
                            let meters = remaining > 0 ? remaining : track.length - ride.routeDistance
                            let label = remaining > 0 ? "Turn" : "Finish"
                            Text(meters < 1000 ? "\(label) in \(Int(ceil(meters))) m" :
                                String(format: "%@ in %.1f km", label, meters / 1000))
                                .font(.system(size: 14, weight: .bold)).lineLimit(1)
                        } else {
                            Text(scenery.snapshot?.areaLabel ?? ride.roam?.start.name ?? "Real Life")
                                .font(.system(size:14,weight:.bold)).lineLimit(1)
                        }
                        Spacer()
                        if online.state?.hasMap == true { Label("\(online.locations.count+1)",systemImage:"person.2.fill").foregroundStyle(Paint.mint) }
                        Image(systemName:"arrow.up.left.and.arrow.down.right").font(.system(size:12))
                    }
                    TrackMapView(track:track,distance:ride.routeDistance,streets:scenery.snapshot?.mapRoads ?? [],
                                 others:online.locations,roam:ride.roam)
                        .frame(height:105)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(track.isRoaming ? "Nearby roads, recent trail and live riders  ·  V" : "Nearby roads, route and live riders  ·  V")
            if let weather = ride.weather {
                let wind = weather.components(heading:ride.heading)
                HStack(spacing:6) {
                    Image(systemName:weather.symbol).foregroundStyle(Paint.gold)
                    Text(String(format:"%.0f°",weather.temperature)).digits(15)
                    Spacer()
                    Image(systemName:"arrow.up").rotationEffect(.degrees(weather.from+180)).foregroundStyle(Paint.mint)
                    Text(String(format:"%.0f km/h",weather.wind*3.6)+" "+weather.compass).digits(14)
                }
                HStack {
                    Text(abs(wind.head) < 0.6 ? (weather.wind < 0.6 ? "Calm" : "Crosswind") : String(format:"%.0f km/h ",abs(wind.head)*3.6)+(wind.head > 0 ? "headwind" : "tailwind"))
                        .foregroundStyle(Paint.mint)
                    Spacer()
                    if let hour = weather.manualHour {
                        Text(String(format: "Manual · %02d:00", hour)).foregroundStyle(Paint.dim)
                    } else {
                        Text(weather.time,style:.time).foregroundStyle(Paint.dim)
                    }
                }.font(.system(size:12,weight:.semibold))
                if weather.precipitationIntensity > 0 {
                    let loss = ride.roadLoad(at:ride.routeDistance).wetRolling * ride.speed
                    HStack(spacing:5) {
                        Image(systemName:weather.snow ? "snowflake" : "drop.fill")
                        Text(weather.snow ? "Snow" : "Wet road")
                        if !weather.snow && weather.millimetersPerHour >= 0.1 {
                            Text(String(format:"· %.1f mm/h",weather.millimetersPerHour))
                        }
                        Spacer()
                        if loss >= 0.5 { Text(String(format:"−%.0f W",loss)).monospacedDigit() }
                    }
                    .font(.system(size:12,weight:.semibold)).foregroundStyle(.cyan)
                    .help("Extra rolling resistance at your current speed.")
                }
            } else if game.weatherSettings.mode == .live {
                Text(conditions.status).foregroundStyle(Paint.dim).font(.system(size:12))
            }
            HStack(spacing:5) {
                Circle().fill(scenery.snapshot == nil ? Paint.gold : Paint.mint).frame(width:6,height:6)
                Text(scenery.status).lineLimit(1).minimumScaleFactor(0.75)
                if let sources = scenery.snapshot?.mapCredits, !sources.isEmpty {
                    Button { credits.toggle() } label: {
                        Image(systemName: "info.circle").foregroundStyle(Paint.mint)
                    }.buttonStyle(.plain).accessibilityLabel("Map credits").help(sources.joined(separator: "\n"))
                    .popover(isPresented: $credits) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Map credits").font(.headline)
                            ForEach(sources, id: \.self) { Text($0).textSelection(.enabled) }
                            if sources.contains(where: { $0.contains("EU-DEM") }) {
                                Text(MapLibrary.elevationCredit)
                            }
                        }.fixedSize(horizontal: false, vertical: true).frame(width: 320).padding()
                    }
                }
                Spacer()
                if ride.roam?.ready != false {
                    Text(String(format:"%.0f m",ride.roam?.pose.elevation ?? track.elevation(at:ride.routeDistance)))
                }
            }.font(.system(size:11,weight:.medium)).foregroundStyle(Paint.dim)
            if scenery.snapshot?.context.photogrammetry.isEmpty == false {
                Button {
                    aerial.toggle()
                    game.scene?.aerialPreview = aerial
                } label: {
                    Label(aerial ? "Back to road" : "Aerial view",
                          systemImage: aerial ? "bicycle" : "airplane")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 5)
                        .background(Paint.mint.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain).foregroundStyle(Paint.mint)
                .onChange(of: game.camera) { _, _ in endAerial() }
                .onDisappear { endAerial() }
            }
            if scenery.snapshot?.mapCredits.contains(where: { $0.contains(MapLibrary.satelliteCredit) }) == true {
                Text(MapLibrary.satelliteCredit).font(.system(size: 10)).foregroundStyle(Paint.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.padding(13).frame(width:262).glass(15)
    }

    private func endAerial() {
        guard aerial else { return }
        aerial = false
        game.scene?.aerialPreview = false
    }
}
