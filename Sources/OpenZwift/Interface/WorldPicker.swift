import SwiftUI

struct WorldPicker: View {
    @ObservedObject var game: Game
    var inputEnabled = true
    @State private var cursor: RideWorld?
    private var current: RideWorld { game.preview ? game.world : game.ride.world }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Choose a world").font(.system(size: 24, weight: .heavy, design: .rounded))
            WorldGrid(current: current, cursor: cursor, select: game.chooseWorld)
                .disabled(!game.preview)
        }
        .modifier(RideMenuInput(game: game, panel: .worlds, enabled: inputEnabled) { action in
            let worlds = WorldGrid.courses
            let i = worlds.firstIndex(of: cursor ?? current) ?? 0
            switch action {
            case .up: cursor = worlds[i >= 4 ? i - 4 : i]
            case .down: cursor = worlds[i + 4 < worlds.count ? i + 4 : i]
            case .left: cursor = worlds[max(i - 1, 0)]
            case .right: cursor = worlds[min(i + 1, worlds.count - 1)]
            case .confirm: game.chooseWorld(worlds[i])
            case .back: game.panel = .setup
            }
        })
    }
}

struct WorldGrid: View {
    static let courses = RideWorld.allCases.sorted { $0.length < $1.length }
    let current: RideWorld
    var cursor: RideWorld? = nil
    let select: (RideWorld) -> Void
    @State private var hovered: RideWorld?

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
            ForEach(Self.courses) { world in
                Button { select(world) } label: {
                    card(world)
                }
                .buttonStyle(.plain).rideCursor(cursor == world)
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
            VStack(alignment: .leading, spacing: 2) {
                Label(online.enabled ? (online.inScheduledRide ? "Group ride" : online.room.isEmpty ? "Online" : "In room") : "Multiplayer", systemImage: "network")
                if let account = online.identity, !account.guest {
                    Label(account.name, systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Paint.mint)
                        .frame(maxWidth: 112, alignment: .leading)
                        .accessibilityLabel("Signed in as \(account.name)")
                }
            }
                .lineLimit(1).font(.system(size: 14, weight: .bold))
                .foregroundStyle(online.enabled ? Paint.mint : .white)
                .padding(.horizontal, 6).frame(height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).help(online.enabled ? (online.inScheduledRide ? "Scheduled group ride" : online.status) + "  ·  L" : "Multiplayer lobby  ·  L")
    }
}
