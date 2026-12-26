import SwiftUI

struct OnlineHUD: View {
    @ObservedObject var game: Game
    @ObservedObject var online: Multiplayer
    @State private var showCourseMap = false
    private var ride: Ride { game.ride }

    var body: some View {
        if online.riding {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    riderMenu
                    Text(online.inScheduledRide ? "GROUP RIDE" : online.roomLabel.uppercased()).captionStyle(.white).lineLimit(1)
                    Spacer(minLength: 0)
                    if ride.roam != nil {
                        Text("Free roam").digits(12).foregroundStyle(Paint.dim)
                    } else if let state = online.state {
                        Text(ride.world.track == nil ? "\(state.count) riding" : "\(state.count) on route")
                            .digits(12).foregroundStyle(Paint.dim)
                    }
                }
                if let state = online.state {
                    if ride.world.track == nil && state.liveMap == true {
                        courseMap
                    }
                    if ride.roam == nil {
                        VoiceStatus(voice: online.voice, available: state.voiceAvailable == true)
                    }
                    if let cheer = online.cheerMessage {
                        Label(cheer, systemImage: "hands.clap.fill")
                            .font(.system(size: 13, weight: .bold)).foregroundStyle(Paint.orange).lineLimit(1)
                    } else if let track = ride.world.track {
                        let left = max(0, track.length - ride.routeDistance)
                        HStack(spacing: 5) {
                            if let roam = ride.roam {
                                Label(RoamCompass.label(roam.pose.bearing * 180 / .pi), systemImage: "location.north")
                            } else {
                                Label(left < 1000 ? "\(Int(ceil(left))) m left" : String(format: "%.1f km left", left / 1000),
                                      systemImage: "flag.checkered")
                            }
                            Spacer(minLength: 0)
                            Label(state.hasMap ? "\(online.locations.count) on map" : "Map unavailable",
                                  systemImage: "map.fill").foregroundStyle(state.hasMap ? Paint.mint : Paint.orange)
                        }.font(.system(size: 12, weight: .semibold)).foregroundStyle(Paint.dim)
                    } else {
                        sprint(state)
                    }
                    if let pacer = online.pacerOffer {
                        pacerButton(pacer)
                    }
                    if !online.riders.isEmpty {
                        Divider()
                        ForEach(Self.nearby(online.riders, ride: ride)) { peer in row(peer) }
                    }
                } else {
                    Text(online.reconnecting ? "Reconnecting · Ride continues" : "Joining room…")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Paint.dim)
                }
            }.padding(13).frame(width: 262).ridePanel()
            .alert(item: $online.blockCandidate) { target in
                Alert(title: Text("Block \(target.name)?"),
                      message: Text("This hides the rider and stops voice and video in both directions. You can unblock them under L → Blocked."),
                      primaryButton: .destructive(Text("Block")) {
                          if online.block(target) {
                              game.scene?.pack.removeAll { $0.id == target.id }
                          }
                      },
                      secondaryButton: .cancel())
            }
        }
    }

    /// Includes riders outside the three closest rows and map-only participants.
    private var riderMenu: some View {
        Menu {
            ForEach(online.riders) { peer in
                Button("Block \(peer.name)…  \(String(format: "%+.0f m", gap(peer)))") {
                    online.requestBlock(peer.id)
                }
            }
            ForEach(online.locations.filter { marker in
                !online.riders.contains { $0.id == marker.id }
            }) { marker in
                Button("Block \(marker.name)…  Map") { online.requestBlock(marker.id) }
            }
            ForEach(online.courseLocations.filter { marker in
                !online.riders.contains { $0.id == marker.id }
            }) { marker in
                Button("Block \(marker.name)…  Map") { online.requestBlock(marker.id) }
            }
        } label: {
            Image(systemName: online.banded && !ride.mode.isTest && ride.roam == nil ? "link" : "person.2.fill")
                .foregroundStyle(Paint.mint).frame(width: 24, height: 22)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .disabled(online.riders.isEmpty && online.locations.isEmpty && online.courseLocations.isEmpty)
        .help("Block a rider in this room").accessibilityLabel("Block a rider")
    }

    private var courseMap: some View {
        Button { showCourseMap.toggle() } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Label("Live map", systemImage: "map.fill")
                    Spacer()
                    Text("\(online.courseLocations.count + 1) riders")
                }.font(.system(size: 12, weight: .semibold)).foregroundStyle(Paint.mint)
                CourseMap(world: ride.world, distance: ride.lapDistance, riders: online.courseLocations)
                    .frame(height: 76)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .popover(isPresented: $showCourseMap) {
                ExpandedCourseMap(game: game, online: online)
            }
    }

    private func sprint(_ state: OnlineState) -> some View {
        let start = ride.world.sprintStart, end = ride.world.sprintEnd
        let distance = ride.lapDistance
        let next = distance < start ? start - distance : ride.world.length - distance + start
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "tshirt.fill").foregroundStyle(Paint.mint)
                Text(state.green ? "You lead" : state.leader.isEmpty ? "200 m sprint" : state.leader)
                    .font(.system(size: 13, weight: .bold)).lineLimit(1)
                Spacer(minLength: 0)
                if state.best > 0 { Text(String(format: "%.2f s", state.best)).digits(13).foregroundStyle(Paint.mint) }
            }
            HStack {
                if ride.sprint.startedAt != nil && (start..<end).contains(distance) {
                    Text("Sprint · \(Int(ceil(end - distance))) m left").foregroundStyle(Paint.mint)
                } else {
                    Text(next < 1000 ? "Sprint in \(Int(ceil(next))) m" : String(format: "Sprint in %.1f km", next / 1000))
                }
                Spacer(minLength: 0)
                if state.last > 0 { Text(String(format: "Last %.2f s", state.last)) }
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim)
        }
    }

    private func pacerButton(_ pacer: OnlinePacer) -> some View {
        let selected = online.pacerID == pacer.id
        let tint = selected ? Paint.mint : Paint.gold
        let action = selected ? "Leave" : "Join"
        let speed = String(format: "%.1f km/h", pacer.speed * 3.6)
        let gap = String(format: "%+.0f m", pacer.gap)
        return Button { online.togglePacer(pacer.id) } label: {
            HStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text(selected ? (pacer.joined ? "IN GROUP" : "JOINING") : "BOT PACER")
                            .font(.system(size: 10, weight: .heavy)).foregroundStyle(tint).fixedSize()
                        Text(pacer.hudName).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    }
                    Text("\(speed) · \(pacer.size) bots · \(gap)")
                        .font(.system(size: 11, weight: .medium)).monospacedDigit()
                        .foregroundStyle(Paint.dim).minimumScaleFactor(0.9)
                }
                Spacer(minLength: 0)
                Text(action).font(.system(size: 12, weight: .bold)).foregroundStyle(Paint.ink)
                    .frame(width: 46, height: 28).background(tint, in: Capsule())
            }.lineLimit(1).padding(8)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel("\(action) bot pacer \(pacer.hudName), \(speed), \(pacer.size) bots, \(gap)")
            .help(selected ? "Leave the pacer group" : "Keep pedalling to follow this group. Pacing pauses for sprints.")
    }

    private func gap(_ rider: OnlineRider) -> Double {
        rider.gap(from: ride.routeDistance, world: ride.world)
    }

    static func nearby(_ riders: [OnlineRider], ride: Ride) -> [OnlineRider] {
        func gap(_ rider: OnlineRider) -> Double {
            abs(rider.gap(from: ride.routeDistance, world: ride.world))
        }
        return Array(riders.sorted {
            if $0.isBot != $1.isBot { return !$0.isBot }
            return gap($0) < gap($1)
        }.prefix(3))
    }

    private func row(_ rider: OnlineRider) -> some View {
        HStack(spacing: 5) {
            Button { online.requestBlock(rider.id) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "tshirt.fill").font(.system(size: 11))
                        .foregroundStyle(rider.green ? Paint.mint : RiderKit.color(rider.color))
                    Text(rider.hudName).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    if rider.demo && !rider.isBot {
                        Image(systemName: "play.circle").font(.system(size: 11)).foregroundStyle(Paint.dim).help("Demo rider")
                    }
                    Spacer(minLength: 0)
                    Text("\(rider.watts) W").digits(11).foregroundStyle(Paint.dim)
                    Text(String(format: "%+.0f m", gap(rider))).digits(11)
                }.frame(height: 24).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Block \(rider.name)").accessibilityLabel("Block \(rider.name)")
            if rider.isBot {
                Text("BOT").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Paint.dim).frame(width: 26, height: 20)
                    .background(Paint.dim.opacity(0.13), in: RoundedRectangle(cornerRadius: 5))
                    .help("Simulated rider")
            } else {
                Button { online.cheer(rider) } label: {
                    Image(systemName: "hands.clap.fill").font(.system(size: 13))
                        .foregroundStyle(Paint.orange).frame(width: 26, height: 24)
                        .background(Paint.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 7))
                }.buttonStyle(.plain).help("Cheer \(rider.name)").accessibilityLabel("Cheer \(rider.name)")
            }
        }
    }
}

private struct ExpandedCourseMap: View {
    @ObservedObject var game: Game
    @ObservedObject var online: Multiplayer
    @State private var selected: String?

    var body: some View {
        HStack(spacing: 12) {
            CourseMap(world: game.ride.world, distance: game.ride.lapDistance,
                      riders: online.courseLocations, selected: selected)
                .frame(width: 460, height: 245)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    Text("You").foregroundStyle(Paint.orange).padding(5)
                    ForEach(online.courseLocations) { marker in
                        Button { selected = marker.id } label: {
                            Text(marker.name).lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(5).tile(selected == marker.id)
                        }.buttonStyle(.plain)
                    }
                }
            }.frame(width: 150, height: 245)
        }.padding(12)
    }
}

private struct CourseMap: View {
    let world: RideWorld
    let distance: Double
    let riders: [CourseLocation]
    var selected: String?

    private static let paths = Dictionary(uniqueKeysWithValues: RideWorld.allCases.map { world in
        let points = (0...180).map { world.sample(Float(world.length * Double($0) / 180)).p }
        return (world, points)
    })

    var body: some View {
        Canvas { context, size in
            guard let points = Self.paths[world],
                  let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
                  let minZ = points.map(\.z).min(), let maxZ = points.map(\.z).max() else { return }
            let scale = min(max(1, size.width - 22) / max(1, CGFloat(maxX - minX)),
                            max(1, size.height - 22) / max(1, CGFloat(maxZ - minZ)))
            func project(_ point: SIMD3<Float>) -> CGPoint {
                CGPoint(x: size.width / 2 + CGFloat(point.x - (minX + maxX) / 2) * scale,
                        y: size.height / 2 + CGFloat(point.z - (minZ + maxZ) / 2) * scale)
            }
            var path = Path()
            path.addLines(points.map(project))
            context.stroke(path, with: .color(RiderKit.color(world.accent).opacity(0.65)),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            func dot(_ at: Double, color: Color, radius: CGFloat) {
                let p = project(world.sample(Float(at)).p)
                let pin = Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius,
                                                 width: radius * 2, height: radius * 2))
                context.fill(pin, with: .color(color))
                context.stroke(pin, with: .color(.white), lineWidth: 0.8)
            }
            for rider in riders where rider.id != selected {
                dot(rider.distance, color: Paint.mint, radius: 3)
            }
            dot(distance, color: Paint.orange, radius: 4)
            if let rider = riders.first(where: { $0.id == selected }) {
                dot(rider.distance, color: Paint.mint, radius: 6)
            }
        }.background(Paint.ink).clipShape(RoundedRectangle(cornerRadius: 7))
            .accessibilityLabel("Live course map")
    }
}
