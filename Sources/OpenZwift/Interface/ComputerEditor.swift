import SwiftUI

struct ComputerEditor: View {
    @ObservedObject var game: Game
    @ObservedObject var session: ComputerSession
    @State var picking: Int? = nil
    @Environment(\.dismiss) private var dismiss
    private var page: ComputerPage { session.current }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 5) {
                ForEach(EditorSection.allCases, id: \.self) { section in
                    let selected = session.section == section
                    Button { session.section = section } label: {
                        Text(section.rawValue).font(.system(size: 14, weight: .bold))
                            .padding(.horizontal, 12).frame(height: 37)
                            .foregroundStyle(selected ? Paint.ink : Paint.dim)
                            .background(selected ? Paint.mint : Color.white.opacity(0.055),
                                        in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
                Spacer(minLength: 0)
                #if os(macOS)
                if session.available {
                    Label("MCP ready", systemImage: "circle.fill")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Paint.mint)
                        .help("MCP can read and save pages, HUD fields, transparency and bindings while this editor is open.")
                }
                #endif
            }
            Group {
                if let panel = session.section.panel {
                    PanelEditor(ride: game.ride, panel: panel,
                                config: Binding(get: { session.hud[panel] }, set: { session.hud[panel] = $0 }),
                                picking: $picking)
                        .id(panel)
                } else if session.section == .transparency {
                    TransparencyEditor(game: game, config: $session.hud)
                } else if session.section == .controls {
                    HUDControlsEditor(bindings: $session.hud.bindings)
                } else {
                    pageEditor
                }
            }.frame(height: 407, alignment: .top)
            Divider()
            HStack(spacing: 10) {
                if let invalid = session.pages.firstIndex(where: { !$0.valid }) {
                    Text("Enter a name for page \(invalid + 1).").foregroundStyle(.yellow)
                } else if session.section == .controls {
                    Text("Ride controls only. Escape stays reserved.").foregroundStyle(Paint.dim)
                } else if session.section != .pages {
                    Text("Save applies edits from all tabs on this device.").foregroundStyle(Paint.dim)
                } else {
                    Text("Save all edits and show page \(session.index + 1) on the HUD.").foregroundStyle(Paint.dim)
                }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(Press()).keyboardShortcut(.cancelAction)
                Button(session.section == .pages && session.hud == game.hudSettings.hud ? "Save pages" : "Save changes") {
                    if session.save() { dismiss() }
                }.buttonStyle(Press(accent: true)).disabled(!session.pages.allSatisfy(\.valid))
            }.font(.system(size: 13, weight: .medium))
        }
        .environment(\.rideTransparency, session.hud.transparency)
        .frame(width: 630).padding(24).background(Paint.ink).foregroundStyle(.white)
        .tint(Paint.mint).preferredColorScheme(.dark)
        .onChange(of: session.section) { _, _ in picking = nil }
        .onChange(of: session.index) { _, _ in picking = nil }
        .onChange(of: session.pages) { _, _ in picking = nil }
        .onAppear { if !game.previewOnly { session.start() } }
        .onDisappear { session.stop() }
    }

    private var pageEditor: some View {
        VStack(spacing: 17) {
            HStack(spacing: 5) {
                ForEach(session.pages.indices, id: \.self) { i in
                    let selected = session.index == i
                    Button { session.index = i } label: {
                        HStack(spacing: 8) {
                            Text("\(i + 1)").digits(13)
                                .frame(width: 23, height: 23)
                                .background(.black.opacity(0.15), in: Circle())
                            Text(session.pages[i].name.isEmpty ? "Page \(i + 1)" : session.pages[i].name)
                                .font(.system(size: 14, weight: .bold)).lineLimit(1).minimumScaleFactor(0.72)
                        }
                        .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(selected ? Paint.ink : Color.white)
                        .background(selected ? Paint.mint : Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain)
                        .accessibilityLabel("Page \(i + 1), \(session.pages[i].name)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("PREVIEW").captionStyle()
                    VStack(spacing: 0) {
                        HStack {
                            previewArrow(-1)
                            Spacer()
                            Text(page.name.uppercased()).captionStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                            Spacer()
                            previewArrow(1)
                        }.font(.system(size: 12, weight: .bold)).frame(height: 32).padding(.horizontal, 12)
                        Rectangle().fill(Paint.line).frame(height: 1).padding(.horizontal, 12)
                        ComputerReadout(ride: game.ride, config: page).frame(height: 92)
                            .overlay {
                                ComputerGrid(layout: page.layout) { slot in
                                    Button { picking = slot } label: {
                                        RoundedRectangle(cornerRadius: 6)
                                            .strokeBorder(slot == picking ? Paint.mint : Color.clear, lineWidth: 1.5)
                                            .contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .accessibilityHidden(true)
                            }
                    }
                    .frame(width: 262).ridePanel()
                    .padding(12)
                    .background(LinearGradient(colors: [Paint.mint.opacity(0.24), Paint.panel, .cyan.opacity(0.25)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 17))
                    Text("LAYOUT").captionStyle().padding(.top, 6)
                    Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                        GridRow { layout(.single); layout(.split); layout(.triple) }
                        GridRow { layout(.focus); layout(.grid); layout(.rows) }
                    }
                }.frame(width: 286)
                Group {
                    if let picking, page.fields.indices.contains(picking) {
                        MetricPicker(position: page.layout.positions[picking], current: page.fields[picking]) { choice in
                            if let choice, session.current.fields.indices.contains(picking) {
                                session.current.fields[picking] = choice
                            }
                            self.picking = nil
                        }.id(picking)
                    } else {
                        fields(page, index: session.index)
                    }
                }.frame(width: 320)
            }
        }
    }

    private func layout(_ item: ComputerLayout) -> some View {
        let active = page.layout == item
        return Button {
            picking = nil
            session.current.resize(to: item)
        } label: {
            VStack(spacing: 5) {
                ComputerGrid(layout: item) { _ in
                    RoundedRectangle(cornerRadius: 1.5).fill(active ? Paint.mint : Paint.dim)
                }.frame(width: 39, height: 23)
                Text(item.rawValue.capitalized).font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(active ? Paint.mint : .white)
            .frame(width: 90, height: 62)
            .background((active ? Paint.mint : Color.white).opacity(active ? 0.1 : 0.05), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? Paint.mint : Paint.line))
        }.buttonStyle(.plain).accessibilityLabel("\(item.rawValue), \(item.count) fields")
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func previewArrow(_ offset: Int) -> some View {
        Button {
            session.index = (session.index + offset + session.pages.count) % session.pages.count
        } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .frame(width: 32, height: 32).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(offset < 0 ? "Previous page" : "Next page")
    }

    private func fields(_ config: ComputerPage, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PAGE NAME").captionStyle()
            TextField("Page \(session.index + 1)", text: Binding(
                get: { session.pages[index].name },
                set: { if session.index == index { session.current.name = String($0.prefix(ComputerPage.nameLimit)) } }
            )).fieldStyle().id(session.index).accessibilityLabel("Page name")
            HStack {
                Text("DATA FIELDS").captionStyle()
                Spacer()
                Button { session.resetPage() } label: {
                    Label("Reset page", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Paint.mint)
                        .frame(height: 26).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.padding(.top, 3)
            ForEach(config.fields.indices, id: \.self) { slot in
                fieldButton(slot, page: config)
            }
        }
    }

    private func fieldButton(_ slot: Int, page: ComputerPage) -> some View {
        let metric = page.fields[slot]
        let label = page.layout.positions[slot]
        let group = metric.info.group
        return Button { picking = slot } label: {
            HStack(spacing: 10) {
                Image(systemName: group.icon).foregroundStyle(group.tint)
                    .frame(width: 32, height: 32).background(group.tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(Paint.dim)
                    Text(metric.info.title).font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                }
                Spacer()
                Text(metric.info.unit).digits(12).foregroundStyle(Paint.dim)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Paint.mint)
            }.padding(.horizontal, 12).frame(height: 49).tile().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label) field").accessibilityValue(metric.info.title)
    }
}

struct MetricPicker: View {
    var wide = false
    let position: String
    let current: ComputerMetric
    let select: (ComputerMetric?) -> Void
    @State private var category: ComputerMetric.Group?
    private var group: ComputerMetric.Group { category ?? current.info.group }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { select(nil) } label: {
                Label("Fields", systemImage: "chevron.left")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Paint.mint)
                    .padding(.horizontal, 4).frame(height: 32).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Text("Choose a reading · \(position)").font(.system(size: 17, weight: .bold))
            HStack(spacing: 4) {
                ForEach(ComputerMetric.Group.allCases, id: \.self) { item in
                    Button { category = item } label: {
                        VStack(spacing: 4) {
                            Image(systemName: item.icon).font(.system(size: 16, weight: .bold))
                            Text(item == .heart ? "Heart" : item.rawValue)
                                .font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.78)
                        }
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(group == item ? Paint.ink : item.tint)
                        .background(group == item ? item.tint : Color.white.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain).accessibilityLabel(item.rawValue)
                        .accessibilityAddTraits(group == item ? .isSelected : [])
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: wide ? 4 : 2), spacing: 8) {
                ForEach(ComputerMetric.allCases.filter { $0.info.group == group }, id: \.self) { metric in
                    Button { select(metric) } label: {
                        HStack(spacing: 3) {
                            Text(metric.info.title).font(.system(size: 14, weight: .semibold))
                                .lineLimit(1).minimumScaleFactor(0.78)
                            Spacer(minLength: 0)
                            if metric == current { Image(systemName: "checkmark").foregroundStyle(Paint.mint) }
                        }
                        .padding(.horizontal, 10).frame(height: 45).tile()
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(metric == current ? Paint.mint : .clear))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(metric == current ? .isSelected : [])
                }
            }
        }
    }
}

private struct TransparencyEditor: View {
    @ObservedObject var game: Game
    @Binding var config: HUDConfiguration
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var scenery: Image?

    var body: some View {
        VStack(spacing: 12) {
            preview
            HStack(spacing: 10) {
                Text("Panel transparency").font(.system(size: 17, weight: .bold))
                Spacer()
                Text("\(config.transparency)%").digits(20).foregroundStyle(Paint.mint)
            }.frame(height: 27)
            HStack(spacing: 14) {
                Text("Opaque")
                Slider(value: Binding(get: { Double(config.transparency) },
                                      set: { config.transparency = Int($0.rounded()) }),
                       in: 0...100)
                    .tint(Paint.mint)
                    .accessibilityLabel("HUD background transparency")
                    .accessibilityValue("\(config.transparency) percent")
                Text("Clear")
            }.font(.system(size: 13, weight: .semibold)).foregroundStyle(Paint.dim)
            HStack(spacing: 8) {
                preset("Solid", 0)
                preset("Default", HUDConfiguration.defaultTransparency)
                preset("Light", 65)
                preset("Clear", 100)
            }
            Text(opaque ? "Reduce Transparency is on. Panels stay opaque until you turn it off." :
                 "Applies to ride panels, controls and graphs. Readings stay fully visible.")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(opaque ? .yellow : Paint.dim)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var preview: some View {
        LinearGradient(colors: [.cyan, .blue, .green], startPoint: .top, endPoint: .bottom)
            .overlay {
                if let scenery { scenery.resizable().scaledToFill() }
            }
            .overlay(alignment: .topLeading) {
                HUDReadout(ride: game.ride, panel: .topLeft, config: config.topLeft)
                    .frame(width: 234).padding(.horizontal, 14).padding(.vertical, 10)
                    .ridePanel().padding(12)
            }
            .overlay(alignment: .bottomTrailing) {
                HUDReadout(ride: game.ride, panel: .topCenter, config: config.topCenter)
                    .frame(width: 413).padding(.horizontal, 8).ridePanel().padding(12)
            }
            .frame(height: 232)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .allowsHitTesting(false).accessibilityHidden(true)
            .onAppear {
                // Capture once, so dragging the slider never requests another Metal render.
                guard scenery == nil, let scene = game.scene else { return }
                #if os(macOS)
                scenery = Image(nsImage: scene.snapshot())
                #else
                scenery = Image(uiImage: scene.snapshot())
                #endif
            }
    }

    private func preset(_ name: String, _ amount: Int) -> some View {
        let active = config.transparency == amount
        return Button { config.transparency = amount } label: {
            HStack(spacing: 6) {
                Text(name).font(.system(size: 14, weight: .bold))
                Text("\(amount)%").digits(12).opacity(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .foregroundStyle(active ? Paint.ink : .white)
            .background(active ? Paint.mint : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain)
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}
