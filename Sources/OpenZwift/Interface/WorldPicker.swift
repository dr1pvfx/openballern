import SwiftUI

struct WorldPicker: View {
    @ObservedObject var game: Game
    private var current: RideWorld { game.preview ? game.world : game.ride.world }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Choose a world").font(.system(size: 21, weight: .heavy, design: .rounded))
                Spacer()
                Button { game.panel = .realLife } label: {
                    Label("Real Life  ·  Strava & GPX",systemImage:"map.fill")
                }.buttonStyle(Press(accent:true,small:true)).disabled(!game.preview)
            }
            WorldGrid(current: current, select: game.chooseWorld)
                .disabled(!game.preview)
        }
    }
}

struct WorldGrid: View {
    let current: RideWorld
    let select: (RideWorld) -> Void
    @State private var hovered: RideWorld?

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
            ForEach(RideWorld.allCases.sorted { $0.length < $1.length }) { world in
                Button { select(world) } label: {
                    card(world)
                }
                .buttonStyle(.plain)
                .onHover { inside in hovered = inside ? world : nil }
                .accessibilityAddTraits(world == current ? .isSelected : [])
                .accessibilityLabel("\(world.name), \(Int(world.length / 1000)) kilometers, \(world.ascent) meters ascent")
            }
        }
    }

    private func card(_ world: RideWorld) -> some View {
        let color = RiderKit.color(world.accent)
        let chosen = world == current
        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                GeometryReader { geo in
                    if let image = WorldPicker.pictures[world] {
                        Image(nsImage: image).resizable().scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height).clipped()
                    } else {
                        LinearGradient(colors: [color.opacity(0.65),Paint.panel], startPoint: .top, endPoint: .bottom)
                    }
                }
                if chosen {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 20))
                        .symbolRenderingMode(.palette).foregroundStyle(.white,Paint.orange)
                        .padding(8)
                }
            }.frame(height: 76)
            VStack(alignment: .leading, spacing: 3) {
                Text(world.name).font(.system(size: 15, weight: .bold, design: .rounded))
                HStack {
                    Text("\(Int(world.length / 1000)) km")
                    Spacer()
                    Label("\(world.ascent) m", systemImage: "mountain.2.fill")
                }.font(.system(size: 12,weight:.semibold)).foregroundStyle(Paint.dim)
                ProfileGraph(distance: 0, world: world, marker: false).frame(height: 27)
            }.padding(.horizontal,10).padding(.bottom,5)
        }.background(Paint.ink.opacity(0.55)).clipShape(RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(chosen ? Paint.orange : hovered == world ? color : Paint.line, lineWidth: chosen ? 2 : 1))
            .brightness(hovered == world ? 0.06 : 0)
    }
}

extension WorldPicker {
    static let pictures: [RideWorld:NSImage] = {
        var images = [RideWorld:NSImage]()
        for world in RideWorld.allCases {
            images[world] = NSImage(contentsOf: RealResources.url(world.rawValue + ".jpg", in:"Worlds"))
        }
        return images
    }()
}

struct OnlineButton: View {
    @ObservedObject var game: Game
    @ObservedObject var online: Multiplayer
    var body: some View {
        Button { game.open(.online) } label: {
            Label(online.enabled ? (online.inScheduledRide ? "Group ride" : online.room.isEmpty ? "Online" : "In room") : "Multiplayer", systemImage: online.enabled ? "person.2.fill" : "person.2")
                .lineLimit(1).font(.system(size: 13, weight: .bold))
                .foregroundStyle(online.enabled ? Paint.mint : .white)
                .padding(.horizontal,10).frame(height:32).tile(game.panel == .online)
        }.buttonStyle(.plain).help(online.enabled ? (online.inScheduledRide ? "Scheduled group ride" : online.status) + "  ·  L" : "Multiplayer lobby  ·  L")
    }
}
