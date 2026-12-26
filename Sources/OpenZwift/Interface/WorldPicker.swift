import SwiftUI

struct WorldPicker: View {
    @ObservedObject var game: Game
    var inputEnabled = true
    @State private var cursor: RideWorld?
    @State private var results: [RideWorld]?
    private var current: RideWorld { game.preview ? game.world : game.ride.world }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Choose a route").font(.system(size: 24, weight: .heavy, design: .rounded))
            WorldGrid(current: current, cursor: cursor, browse: { cursor = $0 },
                      filtered: { results = $0 }, select: game.chooseWorld)
                .disabled(!game.preview)
        }
        .modifier(RideMenuInput(game: game, panel: .worlds, enabled: inputEnabled) { action in
            let active = cursor ?? (current.track == nil ? current : .dunes)
            let worlds = active.circuit != nil && results != nil
                ? Array(WorldGrid.courses.prefix { $0.circuit == nil }) + (results ?? [])
                : WorldGrid.courses
            guard let oval = worlds.firstIndex(of:.glenmore) else { return }
            let i = worlds.firstIndex(of: active) ?? min(oval+1,worlds.count-1)
            let step = active.circuit == nil ? 4 : 3
            switch action {
            case .up:
                if active.circuit != nil && i-step <= oval { cursor = .glenmore }
                else { cursor = worlds[i >= step ? i - step : i] }
            case .down:
                if active.routeGroup == .track && i+1 < worlds.count { cursor = worlds[i+1] }
                else if active.routeGroup == .hills && i+step >= oval { cursor = .glenmore }
                else if i + step < worlds.count { cursor = worlds[i + step] }
            case .left: cursor = worlds[max(i - 1, 0)]
            case .right: cursor = worlds[min(i + 1, worlds.count - 1)]
            case .confirm: if active.circuit == nil || results?.isEmpty != true { game.chooseWorld(worlds[i]) }
            case .back: game.panel = .setup
            }
        })
    }
}

struct WorldGrid: View {
    // Arrow keys and the controller continue across collections in grid order.
    static let courses = RideWorld.RouteGroup.allCases.flatMap(\.routes)
    let current: RideWorld
    var cursor: RideWorld?
    var browse: ((RideWorld) -> Void)?
    var filtered: (([RideWorld]?) -> Void)?
    let select: (RideWorld) -> Void
    @State private var hovered: RideWorld?

    private var collection: RideWorld.RouteGroup { (cursor ?? current).routeGroup }

    private var selectedCollection: Binding<RideWorld.RouteGroup> {
        Binding(get: { collection }, set: { group in
            if let first = group.routes.first { (browse ?? select)(first) }
        })
    }

    var body: some View {
        VStack(spacing: 10) {
            Picker("Routes", selection: selectedCollection) {
                ForEach(RideWorld.RouteGroup.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).frame(maxWidth: 690)

            if collection == .grandPrix {
                GrandPrixPicker(current:current,cursor:cursor,filtered:filtered,select:select)
            } else {
                GeometryReader { bounds in
                    // Two rows share the space left by the route labels and profiles.
                    let imageHeight = min(112, max(58, (bounds.size.height - 172) / 2))
                    let track = collection == .track
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: track ? 1 : 4), spacing: 10) {
                        ForEach(collection.routes) { world in
                            Button { select(world) } label: {
                                card(world, imageHeight: track ? min(235, max(90, bounds.size.height - 100)) : imageHeight)
                            }
                            .buttonStyle(.plain).rideCursor(cursor == world)
                            .onHover { inside in hovered = inside ? world : nil }
                            .accessibilityAddTraits(world == current ? .isSelected : [])
                            .accessibilityLabel("\(world.name), \(world.distanceLabel)")
                            .accessibilityValue(track ? "Outdoor oval, 29 degree banks, timed flying 200 metres" : world.isFlat ? (world.isStraight ? "Straight, zero percent grade" : "Bends, zero percent grade") : "\(world.ascent) meters ascent")
                        }
                    }
                    .frame(maxWidth: track ? 540 : .infinity)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func card(_ world: RideWorld, imageHeight: CGFloat) -> some View {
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
            }.frame(height: imageHeight)
            VStack(alignment: .leading, spacing: 3) {
                Text(world.name).font(.system(size: 15, weight: .bold, design: .rounded))
                HStack {
                    Text(world.distanceLabel)
                    Spacer()
                    if world == .glenmore {
                        Text("Outdoor oval · 29° banks · 0%").foregroundStyle(Paint.mint)
                    } else if world.isFlat {
                        Text(world.isStraight ? "Straight · 0%" : "Bends · 0%").foregroundStyle(Paint.mint)
                    } else {
                        Label("\(world.ascent) m", systemImage: "mountain.2.fill")
                    }
                }.font(.system(size: 12,weight:.semibold)).foregroundStyle(Paint.dim)
                if world == .glenmore {
                    Text("Calgary, Canada · Flying 200 m every lap")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Paint.dim)
                } else {
                    ProfileGraph(distance: 0, world: world, marker: false).frame(height: 22)
                }
            }.padding(.horizontal,10).padding(.bottom,5)
        }.background(Paint.ink.opacity(0.55)).clipShape(RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(chosen ? Paint.orange : hovered == world ? color : Paint.line, lineWidth: chosen ? 2 : 1))
            .brightness(hovered == world ? 0.06 : 0)
    }
}

extension WorldPicker {
    static let pictures: [RideWorld:NSImage] = {
        var artwork = [RideWorld.Scenery:NSImage]()
        var images = [RideWorld:NSImage]()
        for world in RideWorld.allCases {
            if let circuit = world.circuit {
                images[world] = GrandPrixPicker.diagram(circuit)
                continue
            }
            let theme = world.scenery
            if artwork[theme] == nil {
                artwork[theme] = NSImage(contentsOf: RealResources.url(theme.rawValue + ".jpg", in:"Worlds"))
            }
            images[world] = artwork[theme]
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
