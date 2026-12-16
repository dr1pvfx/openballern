import SwiftUI

enum DesignSection: Int, CaseIterable {
    case jersey, rider, bike
    var title: String { ["Jersey","Rider","Bike"][rawValue] }
    var icon: String { ["tshirt.fill","person.fill","bicycle"][rawValue] }
    var fields: [DesignField] { DesignCatalog.custom[rawValue] }
    var groups: [String] {
        var list: [String] = self == .bike ? ["Frames"] : []
        for field in fields where !list.contains(field.group) { list.append(field.group) }
        return list + ["Originals"]
    }
}

struct Garage: View {
    @ObservedObject var game: Game
    @ObservedObject private var audio: BikeAudio
    @StateObject private var editor: DesignerSession
    @StateObject private var studio = KitStudio()
    @State private var section: DesignSection
    @State private var group: String
    @State private var rotation: Double
    @State private var focus: StudioFocus
    @State private var measurements: BodyDraft
    @State private var playing = false
    @State private var rpm = 90
    @State private var showRider = false
    @State private var showLooks = false
    @State private var showHelp = false
    @GestureState private var drag = 0.0
    @State private var undo: [RiderKit] = []
    @State private var redo: [RiderKit] = []
    @State private var replaying = false
    private var rider: Rider { game.library.rider }
    private var saved: RiderKit { rider.kit ?? .standard }
    private var level: Int { game.progress.level }
    private var draft: RiderKit { editor.draft }
    private var unlocked: Bool { draft.isUnlocked(at:level) }
    private var bikeOnly: Bool { section == .bike && !showRider }
    private var bodyChanged: Bool { measurements != BodyDraft(rider) }
    private var editedBody: RiderBody { measurements.previewBody ?? rider.body }
    private var pages: [String] { section.groups }

    init(game: Game, showBikes: Bool = false, initial: DesignSection? = nil, page: String? = nil) {
        self.game = game
        self.audio = game.bikeAudio
        let first: DesignSection = initial ?? (showBikes ? .bike : .jersey)
        _editor = StateObject(wrappedValue: DesignerSession(kit:game.library.rider.kit ?? .standard,level:game.progress.level))
        _section = State(initialValue:first)
        let target = page ?? first.groups[0]
        _group = State(initialValue:target)
        _measurements = State(initialValue:BodyDraft(game.library.rider))
        let view = Self.viewpoint(first, target)
        _rotation = State(initialValue:view.angle)
        _focus = State(initialValue:view.focus)
    }

    var body: some View {
        let preview = section == .jersey ? nil : RideSetupPreview(rider, source: game.source, body: measurements, kit: draft)
        VStack(spacing:16) {
            header
            GeometryReader { geo in
                HStack(spacing:20) {
                    stage(preview)
                    controls(preview).frame(width:min(494,max(406,geo.size.width*0.43)))
                }
            }
            footer
        }
        .padding(22).glass(26)
        .onAppear {
            guard !game.previewOnly else { return }
            let id = rider.id
            editor.start(save: { [weak game] kit in
                guard let game, game.library.active == id, game.panel == .career, game.careerTab == .garage else { return false }
                return game.saveKit(kit)
            }, preview: { [weak studio, weak game] kit, view in
                studio?.preview(kit,view,body:game?.library.rider.body ?? .standard)
            })
        }
        .onDisappear { audio.stopPreview(); editor.stop() }
        .onChange(of: draft) { previous, _ in
            if replaying { replaying = false; return }
            undo.append(previous)
            if undo.count > 80 { undo.removeFirst() }
            redo.removeAll()
        }
    }

    private var header: some View {
        HStack(spacing:12) {
            IconButton(icon:"chevron.left",label:"Back to career",size:36) { game.careerTab = .overview }
            VStack(alignment:.leading,spacing:2) {
                Text("Garage").font(.system(size:25,weight:.heavy,design:.rounded))
                Text(rider.name + "  ·  LV \(level)").font(.system(size:12,weight:.medium))
                    .foregroundStyle(Paint.dim).lineLimit(1).frame(maxWidth:145,alignment:.leading)
            }
            Spacer(minLength:0)
            HStack(spacing:4) {
                ForEach(DesignSection.allCases,id:\.self) { item in
                    Button { section = item; select(item.groups[0]) } label: {
                        Label(item.title,systemImage:item.icon)
                            .font(.system(size:14,weight:.bold)).frame(width:105,height:37)
                            .foregroundStyle(item == section ? Paint.ink : Paint.dim)
                            .background(item == section ? Paint.mint : Color.clear,in:RoundedRectangle(cornerRadius:10))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(item == section ? .isSelected : [])
                        .help(item == .bike ? "Choose a bike and compare parts for the next ride." :
                              item == .rider ? "Edit measurements, build and appearance." : "Customize jersey colours, graphics and logos.")
                }
            }.padding(4).background(Paint.ink.opacity(0.7),in:RoundedRectangle(cornerRadius:14))
            Spacer(minLength:0)
            Button { showLooks.toggle() } label: { Label("Looks",systemImage:"square.stack.3d.up") }
                .buttonStyle(Press(small:true))
                .help("Save a combination of colours and parts or load a saved look.")
                .popover(isPresented:$showLooks) { LookShelf(game:game,draft:$editor.draft) }
            IconButton(icon:"xmark",label:"Close Garage",size:36) { game.close() }
        }
    }

    private func select(_ target: String) {
        audio.stopPreview()
        group = target
        (focus, rotation) = Self.viewpoint(section, target)
    }

    private static func viewpoint(_ section: DesignSection, _ target: String) -> (focus: StudioFocus, angle: Double) {
        switch section {
        case .jersey:
            return (.jersey, target == "Details" ? 0.62 : target == "Print" ? 0 : 0.23)
        case .rider:
            if ["Body","Kit","Originals"].contains(target) { return (.full, 2.03) }
            return (.head, target == "Hair" ? 2.03 : 2.78)
        case .bike:
            if target == "Hubs" { return (.hub, 0.62) }
            if target == "Cockpit" { return (.bars, 2.04) }
            if target == "Drive" { return (.drive, 1.33) }
            return (["Frame","Decals"].contains(target) ? .frame : .full, 1.53)
        }
    }

    private var shots: [StudioFocus] {
        guard section == .bike else { return [.full,.jersey,.head] }
        if group == "Hubs" { return [.full,.hub,.rear,.front,.drive] }
        if group == "Drive" {
            return draft.model.singleSpeed ? [.full,.drive,.crank,.bars] : [.full,.drive,.crank,.cassette,.bars]
        }
        return [.full,.frame,.drive,.bars,.front,.rear]
    }

    private func stage(_ preview: RideSetupPreview?) -> some View {
        VStack(spacing:10) {
            GeometryReader { geo in
                let size = geo.size
                ZStack {
                    if game.previewOnly {
                        Image(nsImage:studio.snapshot(kit:draft,angle:rotation+drag,bikeOnly:bikeOnly,focus:focus,
                                                      aspect:max(0.45,min(2.4,size.width/max(1,size.height))),body:editedBody))
                            .resizable().frame(width:size.width,height:size.height)
                    } else {
                        StudioViewport(kit:draft,riderBody:editedBody,angle:rotation+drag,focus:focus,
                                       bikeOnly:bikeOnly,playing:playing,rpm:rpm,coastRPS:audio.previewRPS)
                            .frame(width:size.width,height:size.height).allowsHitTesting(false)
                    }
                    Color.clear.contentShape(Rectangle()).help("Drag to rotate")
                        .accessibilityLabel("Rotatable 3D preview of \(draft.bikeName) and kit")
                        .gesture(DragGesture().updating($drag) { value, offset, _ in
                            offset = value.translation.width / 80
                        }.onEnded { value in rotation += value.translation.width / 80 })
                    VStack {
                        HStack {
                            Label(section == .bike ? draft.bikeName : "\(section.title) studio",systemImage:"cube")
                                .lineLimit(1).minimumScaleFactor(0.75).studioLabel()
                            Spacer()
                            if section == .bike {
                                Button { showRider.toggle() } label: {
                                    Label(showRider ? "Bike only" : "Show rider",systemImage:showRider ? "bicycle":"figure.outdoor.cycle")
                                        .studioLabel()
                                }.buttonStyle(.plain)
                            } else {
                                Button { rotation += .pi } label: {
                                    Label("Flip",systemImage:"arrow.triangle.2.circlepath").studioLabel()
                                }.buttonStyle(.plain)
                            }
                        }
                        Spacer()
                        HStack {
                            IconButton(icon:"arrow.uturn.left",label:"Rotate left",size:34) { rotation -= .pi/4 }
                            Spacer()
                            if audio.listening {
                                Label("Coasting at \(Int(audio.kmh)) km/h",systemImage:"waveform").studioLabel()
                            } else {
                                Button { playing.toggle() } label: {
                                    Label(playing ? "Pause" : bikeOnly ? "Spin" : "Pedal",
                                          systemImage:playing ? "pause.fill" : "play.fill").studioLabel()
                                }.buttonStyle(.plain).help("Preview the pedal stroke. Drag anywhere on the model to rotate.")
                                Menu {
                                    Picker("Cadence", selection:$rpm) {
                                        ForEach([45,60,75,90,105,120], id:\.self) { rate in
                                            Text("\(rate) rpm").tag(rate)
                                        }
                                    }
                                } label: {
                                    Label("\(rpm) rpm",systemImage:"gauge.with.needle").studioLabel()
                                }.menuStyle(.borderlessButton).fixedSize().tint(.white)
                                    .padding(.horizontal,10).padding(.vertical,6)
                                    .background(Paint.ink.opacity(0.72),in:Capsule())
                                    .help("Preview cadence only. Leaves the trainer unchanged.")
                            }
                            Spacer()
                            IconButton(icon:"arrow.uturn.right",label:"Rotate right",size:34) { rotation += .pi/4 }
                        }
                    }.padding(14)
                }.clipShape(RoundedRectangle(cornerRadius:18))
            }
            if section != .jersey {
                if let preview {
                    RideSetupSummary(preview: preview)
                } else {
                    Button("Check Rider → Body to preview weight and drag") { section = .rider; select("Body") }
                        .buttonStyle(.plain).foregroundStyle(Paint.gold).frame(maxWidth: .infinity)
                        .frame(height: RideSetupSummary.height).tile()
                }
            }
            HStack(spacing:6) {
                ForEach(shots,id:\.self) { shot in
                    Button { focus = shot } label: {
                        Text(shot.rawValue).font(.system(size:13,weight:.semibold))
                            .foregroundStyle(shot == focus ? .white : Paint.dim)
                            .frame(maxWidth:.infinity).frame(height:34).tile(shot == focus)
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private func pageTitle(_ item: String) -> String {
        switch item {
        case "Frames": "Bikes"
        case "Frame": "Paint & fork"
        case "Drive": "Drivetrain"
        case "Gear": "Luggage & gear"
        case "Extras": "Aero extras"
        default: item
        }
    }

    private func controls(_ preview: RideSetupPreview?) -> some View {
        VStack(alignment:.leading,spacing:12) {
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:5),count:section == .jersey ? 5 : 3),spacing:5) {
                ForEach(pages,id:\.self) { item in
                    Button { select(item) } label: {
                        Text(pageTitle(item)).font(.system(size:13,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.85)
                            .foregroundStyle(group == item ? .white : Paint.dim)
                            .frame(maxWidth:.infinity).frame(height:33).tile(group == item)
                    }.buttonStyle(.plain).accessibilityAddTraits(group == item ? .isSelected : [])
                }
            }
            if group == "Frames" {
                BikeSelector(draft:$editor.draft, level:level, distance:game.progress.distance)
            } else if group == "Extras" {
                ScrollView {
                    BikeCatalogueControls(kit: $editor.draft, level: level, model: preview?.model)
                }.scrollBounceBehavior(.basedOnSize)
            } else {
                let fields = group == "Originals" ? DesignCatalog.base[section.rawValue].filter { $0.group != "Frames" }
                    : section.fields.filter { $0.group == group }
                ScrollView {
                    VStack(alignment:.leading,spacing:0) {
                        if section == .jersey && group == "Colors" {
                            StyleStrip(draft:$editor.draft)
                        }
                        if group == "Body" {
                            BodyEditor(draft:$measurements).padding(.vertical,12)
                            Divider().opacity(0.6)
                        }
                        if group == "Drive" {
                            let text = draft.model.singleSpeed
                                ? "This frame has a single-speed drivetrain. Rear derailleur and cassette options are visible on multi-speed frames."
                                : "Crankset, derailleur and cassette selections override the groupset. Reset each part to follow the groupset."
                            Text(text).font(.system(size:12)).foregroundStyle(Paint.dim).padding(.vertical,8)
                        }
                        if group == "Cosmetics" || group == "Decals" {
                            Text("Appearance only").font(.system(size:12)).foregroundStyle(Paint.dim).padding(.vertical,8)
                        }
                        if group == "Hubs" {
                            HubAudition(kit:$editor.draft,audio:audio,level:level).padding(.bottom,5)
                        }
                        let rows = fields.filter { $0.key != "hubs" }
                        if section == .bike && rows.contains(where: { $0.rideEffect != nil }) {
                            designRows(rows.filter { $0.rideEffect != nil }, title: "RIDE PERFORMANCE")
                            designRows(rows.filter { $0.rideEffect == nil }, title: "APPEARANCE")
                        } else {
                            designRows(rows)
                        }
                        if group == "Originals" {
                            Text("Classic finishes and level rewards. Choosing one replaces the corresponding custom option.")
                                .font(.system(size:12)).foregroundStyle(Paint.dim).padding(.top,12)
                        }
                    }.padding(.trailing,6)
                }.scrollBounceBehavior(.basedOnSize).id(section.title+group)
            }
        }.frame(maxHeight:.infinity,alignment:.top)
    }

    @ViewBuilder private func designRows(_ fields: [DesignField], title: String? = nil) -> some View {
        if let title, !fields.isEmpty {
            Text(title).captionStyle().padding(.top, 12)
        }
        ForEach(fields) { field in
            DesignRow(field: field, kit: $editor.draft, level: level)
            Divider().opacity(0.6)
        }
    }

    private var footer: some View {
        HStack(spacing:10) {
            #if os(macOS)
            Button { showHelp.toggle() } label: {
                Label(editor.available ? "MCP ready" : "MCP",systemImage:"terminal")
                    .foregroundStyle(editor.available ? Paint.mint : Paint.dim)
                    .font(.system(size:13,weight:.semibold))
            }.buttonStyle(.plain).popover(isPresented:$showHelp) {
                VStack(alignment:.leading,spacing:10) {
                    Text("Design with Codex").font(.headline)
                    Text(editor.available ? "Leave this Garage open. Ask Codex to read the design, change parts and preview them. It can also equip the result." : "The local designer connection is unavailable. Reopen the Garage to retry.")
                    Text("Try “Give me a violet kit with my initials, Kivaro wheels and a matching frame. Show me before saving.”")
                        .foregroundStyle(Paint.dim)
                }.padding(18).frame(width:305)
            }
            #endif
            Divider().frame(height:20)
            Toggle("Share design online",isOn:Binding(get:{ rider.shareDesign == true },set:{ enabled in
                game.updateGarage { $0.shareDesign = enabled }
            })).toggleStyle(.switch).controlSize(.small).font(.system(size:12))
                .help("Send your equipped appearance, including printed names and logos, to nearby riders when riding online.")
            Spacer(minLength:0)
            if !unlocked {
                Label("Level \(draft.requiredLevel) required",systemImage:"lock.fill").foregroundStyle(Paint.gold)
            } else if measurements.message != nil {
                Button("Check body") { section = .rider; select("Body") }.foregroundStyle(Paint.gold).buttonStyle(.plain)
            } else if draft == saved && !bodyChanged {
                Label("Equipped",systemImage:"checkmark.circle.fill").foregroundStyle(Paint.mint)
            } else {
                Text("Unsaved").foregroundStyle(Paint.dim)
            }
            IconButton(icon:"arrow.uturn.backward",label:"Undo edit",size:34) {
                if let last = undo.popLast() { replaying = true; redo.append(draft); editor.draft = last }
            }.disabled(undo.isEmpty).opacity(undo.isEmpty ? 0.4:1)
            IconButton(icon:"arrow.uturn.forward",label:"Redo edit",size:34) {
                if let last = redo.popLast() { replaying = true; undo.append(draft); editor.draft = last }
            }.disabled(redo.isEmpty).opacity(redo.isEmpty ? 0.4:1)
            Menu("Reset") {
                Button("Revert to equipped") {
                    editor.draft = saved
                    measurements = BodyDraft(rider)
                }.disabled(draft == saved && !bodyChanged)
                Button("Reset \(section.title.lowercased())") {
                    let keys = DesignCatalog.base[section.rawValue]+section.fields
                    let changes = Dictionary(uniqueKeysWithValues:keys.map { ($0.key,"") })
                    if section == .bike {
                        editor.draft.restoreStockBike()
                        return
                    }
                    if let reset = try? DesignCatalog.applying(changes,to:draft) { editor.draft = reset }
                }
                Button("Factory defaults") { editor.draft = .starter }
            }.fixedSize()
            Button(bodyChanged ? "Save rider" : "Save kit") {
                if bodyChanged {
                    var next = rider
                    if measurements.apply(to:&next), editor.equip(using: { game.saveKit($0, for: next) }) {
                        measurements = BodyDraft(rider)
                    }
                } else { editor.equip() }
            }.buttonStyle(Press(accent:true))
                .disabled(!unlocked || measurements.message != nil || (draft == saved && !bodyChanged))
        }.font(.system(size:13,weight:.semibold))
    }
}

private extension View {
    func studioLabel() -> some View {
        font(.system(size:12,weight:.semibold)).padding(.horizontal,12).padding(.vertical,8)
            .background(Paint.ink.opacity(0.72),in:Capsule())
    }
}
