import SwiftUI

struct GraphicsPicker: View {
    let mode: GraphicsMode
    let select: (GraphicsMode) -> Void

    var body: some View {
        HStack(spacing: 5) {
            Text("GRAPHICS").captionStyle().padding(.trailing, 3)
            ForEach(GraphicsMode.allCases, id: \.self) { choice in
                Button { select(choice) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: choice == .real ? "globe.europe.africa.fill" : "cube.fill")
                            .foregroundStyle(choice == mode ? Paint.orange : Paint.dim)
                        Text(choice.rawValue)
                    }
                    .font(.system(size: 13, weight: .bold)).frame(width: 74, height: 30)
                    .tile(choice == mode)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(choice == mode ? .isSelected : [])
                .help(choice == .real
                      ? "Stream this virtual area from Apple Maps. 3D terrain and buildings depend on coverage."
                      : "Ride in the game’s 3D scene with your bike and rider.")
            }
        }.fixedSize()
    }
}

struct EarthHUD: View {
    @ObservedObject var game: Game
    @ObservedObject var scenery: RealScenery
    @ObservedObject var conditions: LocalWeather
    @ObservedObject var online: Multiplayer
    let track: RealTrack
    @State private var credits = false
    private var ride: Ride { game.ride }

    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            Button { game.expandedMap.toggle() } label: {
                VStack(spacing:7) {
                    HStack {
                        Image(systemName:"map.fill").foregroundStyle(Paint.mint)
                        Text(scenery.snapshot?.areaLabel ?? ride.roam?.start.name ?? "Real Life")
                            .font(.system(size:14,weight:.bold)).lineLimit(1)
                        Spacer()
                        if online.shareLocation { Label("\(online.locations.count+1)",systemImage:"person.2.fill").foregroundStyle(Paint.mint) }
                        Image(systemName:"arrow.up.left.and.arrow.down.right").font(.system(size:12))
                    }
                    TrackMapView(track:track,distance:ride.routeDistance,streets:scenery.snapshot?.mapRoads ?? [],
                                 others:online.locations,roam:ride.roam)
                        .frame(height:105)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(track.isRoaming ? "Nearby roads, recent trail and friends  ·  V" : "Nearby roads, route and friends  ·  V")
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
                    Text(weather.time,style:.time).foregroundStyle(Paint.dim)
                }.font(.system(size:12,weight:.semibold))
            } else if game.liveEarth {
                Text(conditions.status).foregroundStyle(Paint.dim).font(.system(size:12))
            }
            HStack(spacing:5) {
                if game.graphicsMode == .real {
                    Image(systemName: "camera.fill").foregroundStyle(Paint.mint)
                    Text("Apple Maps · Chase")
                } else {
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
                }
                Spacer()
                if ride.roam?.ready != false {
                    Text(String(format:"%.0f m",ride.roam?.pose.elevation ?? track.elevation(at:ride.routeDistance)))
                }
            }.font(.system(size:11,weight:.medium)).foregroundStyle(Paint.dim)
            if game.graphicsMode == .game,
               scenery.snapshot?.mapCredits.contains(where: { $0.contains(MapLibrary.satelliteCredit) }) == true {
                Text(MapLibrary.satelliteCredit).font(.system(size: 10)).foregroundStyle(Paint.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            GraphicsPicker(mode: game.graphicsMode, select: game.setGraphics)
        }.padding(13).frame(width:262).glass(15)
    }
}

/// A small screen-space layer over the road. It is below all HUD hit targets.
struct WeatherParticles: View {
    let weather: RideWeather
    let heading: Double
    let time: Double
    var body: some View {
        Canvas { context,size in
            let count = Int(min(225,40+weather.precipitation*100))
            let snow = weather.snow
            let lateral = -weather.components(heading:heading).cross
            let w = size.width+48, h = size.height+48
            var lines = Path()
            for i in 0..<count {
                let depth = Double(i%13)/13
                let speed = (0.45+depth)*(snow ? 68 : 540)
                let dx = lateral*(4+depth*6)
                let x = (Double(i*167)+dx*time).truncatingRemainder(dividingBy:w)
                let y = (Double(i*347)+speed*time).truncatingRemainder(dividingBy:h)
                let p = CGPoint(x:(x < 0 ? x+w : x)-24,y:y-24)
                lines.move(to:p)
                lines.addLine(to:CGPoint(x:p.x+dx*0.02,y:p.y+speed*0.02))
            }
            context.stroke(lines,with:.color(.white.opacity(snow ? 0.70 : 0.32)),style:StrokeStyle(lineWidth:snow ? 2 : 1,lineCap:.round))
        }.allowsHitTesting(false)
    }
}
