import SwiftUI

struct OnlineHUD: View {
    @ObservedObject var game: Game
    @ObservedObject var online: Multiplayer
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
                            if online.shareLocation {
                                Label(state.mapAvailable == true ? "\(online.locations.count) on map" : "Map unavailable",
                                      systemImage: "map.fill").foregroundStyle(state.mapAvailable == true ? Paint.mint : Paint.orange)
                            }
                        }.font(.system(size: 12, weight: .semibold)).foregroundStyle(Paint.dim)
                    } else {
                        sprint(state)
                    }
                    if !nearby.isEmpty {
                        Divider()
                        ForEach(nearby) { peer in row(peer) }
                    }
                } else {
                    Text(online.reconnecting ? "Reconnecting · Ride continues" : "Joining room…")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Paint.dim)
                }
            }.padding(13).frame(width: 262).glass(15)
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
        } label: {
            Image(systemName: online.banded && !ride.mode.isTest && ride.roam == nil ? "link" : "person.2.fill")
                .foregroundStyle(Paint.mint).frame(width: 24, height: 22)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .disabled(online.riders.isEmpty && online.locations.isEmpty)
        .help("Block a rider in this room").accessibilityLabel("Block a rider")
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

    private func gap(_ rider: OnlineRider) -> Double {
        rider.gap(from: ride.routeDistance, world: ride.world)
    }

    private var nearby: [OnlineRider] {
        Array(online.riders.sorted { abs(gap($0)) < abs(gap($1)) }.prefix(3))
    }

    private func row(_ rider: OnlineRider) -> some View {
        HStack(spacing: 5) {
            Button { online.requestBlock(rider.id) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "tshirt.fill").font(.system(size: 11))
                        .foregroundStyle(rider.green ? Paint.mint : RiderKit.color(rider.color))
                    Text(rider.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    if rider.demo {
                        Image(systemName: "play.circle").font(.system(size: 11)).foregroundStyle(Paint.dim).help("Demo rider")
                    }
                    Spacer(minLength: 0)
                    Text("\(rider.watts) W").digits(11).foregroundStyle(Paint.dim)
                    Text(String(format: "%+.0f m", gap(rider))).digits(11)
                }.frame(height: 24).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Block \(rider.name)").accessibilityLabel("Block \(rider.name)")
            Button { online.cheer(rider) } label: {
                Image(systemName: "hands.clap.fill").font(.system(size: 13))
                    .foregroundStyle(Paint.orange).frame(width: 26, height: 24)
                    .background(Paint.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 7))
            }.buttonStyle(.plain).help("Cheer \(rider.name)").accessibilityLabel("Cheer \(rider.name)")
        }
    }
}
