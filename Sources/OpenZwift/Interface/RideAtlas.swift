import SwiftUI
import simd

private let sea = Color(red:0.035,green:0.094,blue:0.16)

/// The start and finish share the same gate on loops and return trips.
enum RouteMarker: String {
    case start = "Start", finish = "Finish", shared = "Start / Finish", turn = "Turn around"

    static func stops(for track: RealTrack) -> [(marker: Self, distance: Double)] {
        if track.isRoaming { return [] }
        if let leg = track.outbound { return [(.shared, 0), (.turn, leg.length)] }
        if track.isLoop { return [(.shared, 0)] }
        return [(.start, 0), (.finish, track.length)]
    }

    private var symbol: String {
        switch self {
        case .start: "play.fill"
        case .finish, .shared: "flag.checkered"
        case .turn: "arrow.uturn.backward"
        }
    }

    private var color: Color {
        switch self {
        case .start, .shared: Paint.mint
        case .finish: .white
        case .turn: Paint.gold
        }
    }

    func draw(at point: CGPoint, in context: inout GraphicsContext, size: CGSize,
              labels: Bool, neighbor: CGPoint? = nil, avoiding occupied: inout [CGRect]) {
        let radius: CGFloat = labels ? 11 : 8
        let circle = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        // Extend the label toward empty space, keeping the icon on the exact
        // route coordinate. Small map thumbnails only need the icons.
        if labels {
            let text = context.resolve(Text(rawValue).font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundColor(.white))
            let width = ceil(text.measure(in: size).width) + 18
            // Spread nearby captions in opposite directions before trying
            // the other side, so neither covers the other endpoint.
            let reference = neighbor.flatMap { abs($0.y - point.y) < 32 ? $0.x : nil } ?? size.width / 2
            let side: CGFloat = point.x > reference ? 1 : -1
            for sign in [side, -side] {
                let center = CGPoint(x: point.x + sign * (radius + width / 2), y: point.y)
                let label = CGRect(x: center.x - width / 2, y: center.y - 12, width: width, height: 24)
                guard label.minX >= 3, label.maxX <= size.width - 3,
                      !occupied.contains(where: { $0.intersects(label) }) else { continue }
                let pill = Path(roundedRect: label.union(circle), cornerRadius: 12)
                context.fill(pill, with: .color(Paint.ink))
                context.stroke(pill, with: .color(color.opacity(0.75)), lineWidth: 1)
                context.draw(text, at: center)
                occupied.append(label)
                break
            }
        }
        let pin = Path(ellipseIn: circle)
        context.fill(pin, with: .color(color))
        context.stroke(pin, with: .color(Paint.ink), lineWidth: 1.5)
        context.draw(Text(Image(systemName: symbol)).font(.system(size: labels ? 11 : 9, weight: .heavy))
            .foregroundColor(Paint.ink), at: point)
    }
}

struct TrackMapView: View {
    let track: RealTrack
    let distance: Double
    var overview = false
    var streets = [[SIMD2<Double>]]()
    var others = [RealLocation]()
    var roam: RoamState?

    private var preview: Bool { overview && distance == 0 && !track.isRoaming }

    var body: some View {
        Canvas { context,size in
            draw(&context, size: size)
        }.background(sea).clipShape(RoundedRectangle(cornerRadius:10))
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        let here: SIMD2<Double>, forward: SIMD2<Double>
        var points = [SIMD2<Double>]()
        var showFinish = false
        if track.isRoaming {
            guard let roam else { return }
            here = roam.pose.xy
            forward = roam.pose.forward
            // Free roam has no route polyline. Draw only the ridden trail,
            // including the latest portion since its last recorded point.
            points = roam.trail
        } else {
            let pos = track.sample(Float(distance))
            here = .init(Double(pos.p.x), -Double(pos.p.z))
            forward = .init(Double(pos.forward.x), -Double(pos.forward.z))
            let from = overview ? 0 : max(0,distance-850)
            let to = preview ? track.sourceRoute.length : overview ? track.length : min(track.length, distance + 850)
            let steps = min(1800,max(8,Int((to-from)/4)))
            for i in 0...steps {
                points.append(track.roadXY(at: from+(to-from)*Double(i)/Double(steps)))
            }
            showFinish = to == track.length
        }
        var center = here
        var scale = min(size.width/460,size.height/255)
        if overview {
            var low = here, high = here
            for p in points { low = simd_min(low,p); high = simd_max(high,p) }
            center = (low+high)*0.5
            scale = min((size.width-35)/max(10,high.x-low.x),(size.height-29)/max(10,high.y-low.y))
            if track.isRoaming { scale = min(scale, size.height / 120) }
        }
        func project(_ p: SIMD2<Double>) -> CGPoint {
            CGPoint(x:size.width*0.5+(p.x-center.x)*scale,y:size.height*0.5-(p.y-center.y)*scale)
        }
        var grid = Path()
        let step = max(25,pow(10,ceil(log10(26/max(0.001,scale))))*scale*0.5)
        let origin = project(.zero)
        for x in stride(from:origin.x.truncatingRemainder(dividingBy:step),through:size.width,by:step) {
            grid.move(to:CGPoint(x:x,y:0)); grid.addLine(to:CGPoint(x:x,y:size.height))
        }
        for y in stride(from:origin.y.truncatingRemainder(dividingBy:step),through:size.height,by:step) {
            grid.move(to:CGPoint(x:0,y:y)); grid.addLine(to:CGPoint(x:size.width,y:y))
        }
        context.stroke(grid,with:.color(.white.opacity(0.06)),lineWidth:1)
        var roads = Path()
        for road in streets {
            guard let p = road.first else { continue }
            roads.move(to:project(p))
            for q in road.dropFirst() { roads.addLine(to:project(q)) }
        }
        context.stroke(roads,with:.color(Color(red:0.26,green:0.38,blue:0.47)),lineWidth:1.75)
        var path = Path()
        path.addLines(points.map(project))
        if track.isRoaming && !points.isEmpty { path.addLine(to: project(here)) }
        for (color,width) in [(Paint.ink,6.0),(Paint.mint,3.0)] {
            context.stroke(path,with:.color(color),style:StrokeStyle(lineWidth:width,lineCap:.round,lineJoin:.round))
        }
        func dot(_ p: CGPoint,_ color: Color,_ r: Double) {
            let pin = Path(ellipseIn:CGRect(x:p.x-r,y:p.y-r,width:r*2,height:r*2))
            context.fill(pin,with:.color(color))
            context.stroke(pin,with:.color(.white),lineWidth:1.5)
        }
        var occupied = [CGRect(x: size.width - 22, y: 0, width: 22, height: 22)]
        if preview {
            let stops = RouteMarker.stops(for: track)
            var pins = stops.map { project(track.roadXY(at: $0.distance)) }
            let labels = size.width >= 270 && size.height >= 76
            if pins.count == 2, hypot(pins[0].x - pins[1].x, pins[0].y - pins[1].y) < (labels ? 26 : 18) {
                // Very close endpoints can overlap at overview scale. Keep
                // the start fixed and connect the other badge to its gate.
                let at = pins[1]
                let offset: CGFloat = labels ? 30 : 18
                pins[1].y = pins[0].y + (pins[0].y < size.height / 2 ? offset : -offset)
                var leader = Path()
                leader.move(to: at)
                leader.addLine(to: pins[1])
                context.stroke(leader, with: .color(.white), lineWidth: 1)
            }
            occupied += pins.map { CGRect(x: $0.x - 10, y: $0.y - 10, width: 20, height: 20) }
            if labels && track.outbound == nil {
                // A reversed loop has the same outline. Arrows show which
                // way to ride even when both gates are in the same place.
                for fraction in [0.25, 0.75] {
                    let i = Int(Double(points.count - 1) * fraction)
                    let p = project(points[i])
                    let next = project(points[i + 1])
                    var arrow = Path()
                    arrow.addLines([CGPoint(x: -3, y: -4), CGPoint(x: 2, y: 0), CGPoint(x: -3, y: 4)])
                    let pose = CGAffineTransform(translationX: p.x, y: p.y).rotated(by: atan2(next.y - p.y, next.x - p.x))
                    context.stroke(arrow.applying(pose), with: .color(.white),
                                   style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }
            }
            for (index, stop) in stops.enumerated() {
                let neighbor = pins.count == 2 ? pins[1 - index] : nil
                stop.marker.draw(at: pins[index], in: &context, size: size, labels: labels,
                                 neighbor: neighbor, avoiding: &occupied)
            }
        } else {
            if showFinish, let last = points.last {
                RouteMarker.finish.draw(at: project(last), in: &context, size: size, labels: false, avoiding: &occupied)
            }
            if let gate = track.outbound?.length, overview || abs(distance - gate) <= 850 {
                RouteMarker.turn.draw(at: project(track.roadXY(at: gate)), in: &context, size: size,
                                      labels: false, avoiding: &occupied)
            }
        }
        let visible = CGRect(origin: .zero, size: size).insetBy(dx: -8, dy: -8)
        for rider in others {
            let point = project(track.project(latitude:rider.latitude,longitude:rider.longitude))
            guard visible.contains(point) else { continue }
            dot(point,Color.purple,5)
            if size.width > 330 {
                context.draw(Text(String(rider.name.prefix(15))).font(.system(size:12,weight:.bold)).foregroundColor(.white),at:CGPoint(x:point.x,y:point.y-14))
            }
        }
        let current = project(here)
        if track.isRoaming {
            var arrow = Path()
            arrow.addLines([CGPoint(x:0,y:-13), CGPoint(x:8,y:9), CGPoint(x:0,y:5), CGPoint(x:-8,y:9)])
            arrow.closeSubpath()
            let transform = CGAffineTransform(translationX: current.x, y: current.y)
                .rotated(by: atan2(forward.x, forward.y))
            arrow = arrow.applying(transform)
            context.fill(arrow, with: .color(Paint.orange))
            context.stroke(arrow, with: .color(.white), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
        } else if !preview {
            dot(current,Paint.orange,6)
            let arrow = CGPoint(x:current.x+forward.x*12,y:current.y-forward.y*12)
            var line = Path()
            line.move(to:current); line.addLine(to:arrow)
            context.stroke(line,with:.color(.white),style:StrokeStyle(lineWidth:2,lineCap:.round))
        }
        context.draw(Text("N").font(.system(size:10,weight:.bold)).foregroundColor(Paint.dim),at:CGPoint(x:size.width-12,y:12))
    }
}

struct EarthMap: View {
    let markers: [RealLocation]
    var selected: String?
    private static let coastlines: [[[Double]]] = {
        guard let data = try? Data(contentsOf:RealResources.url("Land.json")) else { return [] }
        return (try? JSONDecoder().decode([[[Double]]].self,from:data)) ?? []
    }()

    var body: some View {
        Canvas { context,size in
            let w = max(1, min(size.width-24,(size.height-24)*2))
            func point(_ lon:Double, _ lat:Double) -> CGPoint {
                CGPoint(x:size.width*0.5+w*lon/360,y:size.height*0.5-w*lat/360)
            }
            var grid = Path()
            for lon in stride(from:-180.0,through:180,by:30.0) {
                grid.move(to:point(lon,-66)); grid.addLine(to:point(lon,86))
            }
            for lat in stride(from:-60.0,through:90,by:30.0) {
                grid.move(to:point(-180,lat)); grid.addLine(to:point(180,lat))
            }
            context.stroke(grid,with:.color(Paint.dim.opacity(0.10)),lineWidth:0.7)
            for ring in Self.coastlines {
                var land = Path()
                land.addLines(ring.compactMap { $0.count == 2 ? point($0[0],$0[1]) : nil })
                land.closeSubpath()
                context.fill(land,with:.color(Color(red:0.13,green:0.32,blue:0.39)))
                context.stroke(land,with:.color(Paint.mint.opacity(0.4)),lineWidth:0.7)
            }
            for marker in markers.sorted(by: { $0.id != selected && $1.id == selected }) {
                let p = point(marker.longitude,marker.latitude)
                let chosen = marker.id == selected
                let color = marker.id == "me" ? Paint.orange : Paint.mint
                let circle = Path(ellipseIn:CGRect(x:p.x-5,y:p.y-5,width:10,height:10))
                context.stroke(circle,with:.color(color.opacity(0.25)),lineWidth:10)
                context.fill(circle,with:.color(color))
                context.stroke(circle,with:.color(.white),lineWidth:1.4)
                if chosen {
                    context.draw(Text(String(marker.name.prefix(22))).font(.system(size:13,weight:.bold)).foregroundColor(.white),
                                 at:CGPoint(x:min(size.width-57,max(57,p.x)),y:p.y < 24 ? p.y+18 : p.y-18))
                }
            }
        }.background(sea).clipShape(RoundedRectangle(cornerRadius:12))
    }
}

struct RideAtlas: View {
    @ObservedObject var game: Game
    @ObservedObject var online: Multiplayer
    @ObservedObject var scenery: RealScenery
    let track: RealTrack
    @State private var selected = "me"
    @State private var tab: Int

    @MainActor init(game: Game, online: Multiplayer, scenery: RealScenery, track: RealTrack) {
        self.game = game
        self.online = online
        self.scenery = scenery
        self.track = track
        _tab = State(initialValue: online.riding ? 2 : 0)
    }

    var body: some View {
        let p = game.ride.location ?? track.coordinate(at:game.ride.routeDistance)
        let me = RealLocation(id:"me",name:"You",latitude:p.latitude,longitude:p.longitude,trackID:track.id)
        let rows = [me]+online.locations
        let highlighted = rows.contains { $0.id == selected } ? selected : me.id
        VStack(spacing:13) {
            HStack {
                Label("Live map",systemImage:"map.fill").font(.system(size:20,weight:.heavy,design:.rounded))
                Spacer()
                ForEach(0..<3,id:\.self) { i in
                    Button { tab = i } label: {
                        Text(["Nearby",track.isRoaming ? "Recent trail" : "Route","World"][i])
                            .fontWeight(.semibold).padding(.horizontal,15).frame(height:30).tile(tab == i)
                    }.buttonStyle(.plain)
                }
                Spacer()
                IconButton(icon:"xmark",label:"Back to ride  ·  V",size:30) { game.expandedMap = false }
            }
            HStack(spacing:14) {
                if tab == 2 { EarthMap(markers:rows,selected:highlighted) }
                else {
                    TrackMapView(track:track,distance:game.ride.routeDistance,overview:tab == 1,
                                 streets:scenery.snapshot?.mapRoads ?? [],others:online.locations,roam:game.ride.roam)
                }
                VStack(alignment:.leading,spacing:9) {
                    Text(online.riding ? "ROOM  ·  "+online.roomLabel : "OFFLINE").captionStyle(Paint.mint)
                    ScrollView {
                        LazyVStack(spacing: 5) {
                            ForEach(rows) { user in
                                Button { selected = user.id; tab = 2 } label: {
                                    VStack(alignment:.leading,spacing:4) {
                                        HStack {
                                            Circle().fill(user.id == "me" ? Paint.orange : Paint.mint).frame(width:8,height:8)
                                            Text(user.name).fontWeight(.bold).lineLimit(1)
                                            Spacer()
                                        }
                                        Text(String(format:"%.4f°, %.4f°",user.latitude,user.longitude)).digits(12).foregroundStyle(Paint.dim)
                                        Text(user.trackID == track.id ? track.name : "Another ride").font(.caption).lineLimit(1)
                                    }.padding(9).tile(user.id == highlighted)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    if online.reconnecting {
                        Text("Reconnecting…").foregroundStyle(Paint.dim).font(.caption)
                    } else if online.state?.hasMap == false {
                        Text("Live map unavailable on this server.").foregroundStyle(Paint.dim).font(.caption)
                    }
                }.frame(width:193)
            }
            if let roam = game.ride.roam {
                HStack(spacing: 12) {
                    RoamCompass(degrees: roam.pose.bearing * 180 / .pi, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(roam.status).fontWeight(.bold).lineLimit(1)
                        Text("← → or A / D to steer  ·  X to brake").font(.caption).foregroundStyle(Paint.dim)
                    }
                    Spacer()
                    Text(RoamCompass.label(roam.pose.bearing * 180 / .pi)).digits(15).foregroundStyle(Paint.mint)
                    Text(String(format: "%.2f km ridden  ·  %.0f m elevation",game.ride.distance/1000,roam.pose.elevation)).digits(14)
                }
            } else {
                HStack {
                    Text(track.name).fontWeight(.bold).lineLimit(1)
                    Spacer()
                    Text(String(format:"%.2f km left  ·  %d W",(track.length-game.ride.routeDistance)/1000,game.ride.drivingWatts)).digits(14)
                }
                ProfileGraph(distance:game.ride.routeDistance,world:.real(track)).frame(height:36)
            }
            EarthCredits()
        }.padding(18).frame(width:792,height:452).glass(22)
    }
}
