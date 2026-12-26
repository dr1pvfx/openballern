import SwiftUI

struct PanelEditor: View {
    let ride: Ride
    let panel: HUDPanel
    @Binding var config: HUDFields
    @Binding var picking: Int?

    var body: some View {
        VStack(spacing: 12) {
            HUDReadout(ride: ride, panel: panel, config: config, picking: picking, select: { picking = $0 })
                .frame(width: panel == .topLeft ? 234 : panel == .topCenter ? 413 : 570)
                .padding(.horizontal, panel == .topLeft ? 14 : 8).padding(.vertical, panel == .topLeft ? 10 : 0)
                .ridePanel()
                .frame(maxWidth: .infinity, minHeight: 128)
                .background(LinearGradient(colors: [Paint.mint.opacity(0.19), Paint.panel, .cyan.opacity(0.19)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 16))
            if let slot = picking, config.fields.indices.contains(slot) {
                MetricPicker(wide: true, position: config.layout.positions[slot], current: config.fields[slot]) { choice in
                    if let choice, config.fields.indices.contains(slot) { config.fields[slot] = choice }
                    picking = nil
                }.id(slot)
            } else {
                HStack(spacing: 8) {
                    ForEach(panel.layouts, id: \.self) { item in
                        layout(item)
                    }
                }
                HStack {
                    Text("DATA FIELDS").captionStyle()
                    Spacer()
                    Button { config = panel.preset } label: {
                        Label("Reset panel", systemImage: "arrow.counterclockwise")
                            .foregroundStyle(Paint.mint).font(.system(size: 13, weight: .semibold))
                            .frame(height: 24).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                let fields = config.fields
                let positions = config.layout.positions
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(fields.indices, id: \.self) { slot in
                        let info = fields[slot].info
                        Button { picking = slot } label: {
                            HStack(spacing: 7) {
                                Image(systemName: info.group.icon).foregroundStyle(info.group.tint).frame(width: 20)
                                Text(positions[slot]).foregroundStyle(Paint.dim).font(.system(size: 12, weight: .medium))
                                Spacer(minLength: 0)
                                Text(info.title).font(.system(size: 14, weight: .bold))
                                Image(systemName: "chevron.right").foregroundStyle(Paint.mint).font(.system(size: 11, weight: .bold))
                            }.lineLimit(1).minimumScaleFactor(0.8)
                                .padding(.horizontal, 10).frame(height: 43).tile().contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityLabel("\(positions[slot]) field").accessibilityValue(info.title)
                    }
                }
            }
        }
        .onChange(of: config) { _, _ in picking = nil }
    }

    private func layout(_ item: HUDLayout) -> some View {
        let active = config.layout == item
        return Button {
            config.resize(item, panel: panel)
        } label: {
            VStack(spacing: 4) {
                HUDGrid(layout: item) { _ in
                    RoundedRectangle(cornerRadius: 1.5).fill(active ? Paint.mint : Paint.dim)
                }.frame(width: 44, height: 24)
                Text(item.rawValue.capitalized).font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(active ? Paint.mint : .white)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background((active ? Paint.mint : Color.white).opacity(active ? 0.1 : 0.05), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? Paint.mint : Paint.line))
        }.buttonStyle(.plain).accessibilityLabel("\(item.rawValue), \(item.positions.count) \(item == .single ? "field" : "fields")")
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct HUDControlsEditor: View {
    enum Source: String, CaseIterable {
        case click = "Zwift Click", pad = "Gamepad", keyboard = "Keyboard"
        var icon: String {
            switch self {
            case .click: "plusminus.circle"
            case .pad: "gamecontroller.fill"
            case .keyboard: "keyboard"
            }
        }
    }

    @Binding var bindings: [String: RideAction]
    @State private var source = Source.click
    @State private var click = RideButton.clickPlus
    @State private var pad = RideButton.padA
    @State private var key = "g"
    @State private var shifted = false

    private var input: String {
        switch source {
        case .click: click.rawValue
        case .pad: pad.rawValue
        case .keyboard: RideControl.keyID(key, shift: shifted)
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(Source.allCases, id: \.self) { device in
                    let selected = source == device
                    Button { source = device } label: {
                        Label(device.rawValue, systemImage: device.icon)
                            .font(.system(size: 14, weight: .bold))
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .foregroundStyle(selected ? Paint.ink : Color.white)
                            .background(selected ? Paint.mint : Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(source == .keyboard ? "CHOOSE A HOTKEY" : "CHOOSE A BUTTON").captionStyle()
                    if source == .keyboard {
                        keyboard
                    } else {
                        buttons
                    }
                }.frame(width: 258)
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    selection
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 7) {
                            ForEach(RideAction.groups.indices, id: \.self) { i in
                                let group = RideAction.groups[i]
                                let actions = group.items.map(\.0).filter(\.supported)
                                if !actions.isEmpty {
                                    Text(group.name.uppercased()).captionStyle().padding(.top, 6)
                                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                                        ForEach(actions, id: \.self) { action in
                                            choice(action)
                                        }
                                    }
                                }
                            }
                        }.padding(.trailing, 6)
                    }
                }
            }
        }
    }

    private var selection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(RideControl.inputs[input] ?? input).font(.system(size: 16, weight: .bold))
                Text(bindings[input]?.title ?? RideControl.standard(input))
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Paint.mint)
                if bindings[input] != nil {
                    Text("Replaces \(RideControl.standard(input))").foregroundStyle(Paint.dim).font(.system(size: 11))
                }
            }.lineLimit(1).minimumScaleFactor(0.75)
            Spacer()
            Button("Default") { bindings[input] = nil }.buttonStyle(Press(small: true))
                .disabled(bindings[input] == nil)
                .accessibilityLabel("Restore default action")
        }.frame(height: 62)
    }

    private var buttons: some View {
        let isClick = source == .click
        return VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                ForEach(RideButton.allCases.filter { $0.isClick == isClick }, id: \.self) { button in
                    let id = button.rawValue
                    let active = id == input
                    Button {
                        if isClick { click = button } else { pad = button }
                    } label: {
                        VStack(spacing: 4) {
                            Text(button.label).font(.system(size: 14, weight: .bold))
                            Text(bindings[id]?.title ?? RideControl.standard(id))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(bindings[id] == nil ? Paint.dim : Paint.mint)
                        }.lineLimit(1).minimumScaleFactor(0.72)
                            .padding(.horizontal, 4).frame(maxWidth: .infinity, minHeight: 49)
                            .background(active ? Paint.mint.opacity(0.13) : Color.white.opacity(0.05),
                                        in: RoundedRectangle(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(active ? Paint.mint : Paint.line))
                    }.buttonStyle(.plain)
                        .accessibilityLabel(button.label).accessibilityValue(bindings[id]?.title ?? RideControl.standard(id))
                        .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            Text(isClick ? "Click v1 uses + and −. Extra buttons require v2. The voice chord stays available." :
                 "Mappings apply during rides. Menu navigation and analog controls stay available.")
                .font(.system(size: 12)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var keyboard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { shifted.toggle() } label: {
                Label("Shift", systemImage: shifted ? "shift.fill" : "shift")
                    .font(.system(size: 13, weight: .bold)).frame(maxWidth: .infinity, minHeight: 32)
                    .foregroundStyle(shifted ? Paint.ink : .white)
                    .background(shifted ? Paint.mint : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain).accessibilityAddTraits(shifted ? .isSelected : [])
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 4) {
                ForEach(RideControl.keys, id: \.self) { item in
                    let mapped = bindings[RideControl.keyID(item, shift: shifted)] != nil
                    Button { key = item } label: {
                        Text(RideControl.label(item)).digits(14)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 31)
                            .foregroundStyle(key == item ? Paint.ink : mapped ? Paint.mint : .white)
                            .background(key == item ? Paint.mint : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain).accessibilityAddTraits(key == item ? .isSelected : [])
                }
            }
        }
    }

    private func choice(_ action: RideAction) -> some View {
        let active = bindings[input] == action
        return Button { bindings[input] = action } label: {
            HStack(spacing: 4) {
                Text(action.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.77)
                Spacer(minLength: 0)
                if active { Image(systemName: "checkmark").font(.caption.bold()) }
            }.padding(.horizontal, 9).frame(height: 37)
                .foregroundStyle(active ? Paint.ink : .white)
                .background(active ? Paint.mint : Color.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }
}
