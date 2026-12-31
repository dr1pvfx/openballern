import SwiftUI

struct DesktopLauncher: View {
    @ObservedObject var game: Game
    var onPresentation: (Bool) -> Void = { _ in }
    @State private var configure = false

    var body: some View {
        IconButton(icon: "rectangle.on.rectangle", label: "Desktop HUD  ·  O") { configure = true }
            .onChange(of: configure) { _, open in onPresentation(open) }
            .popover(isPresented: $configure, arrowEdge: .top) {
                DesktopControls(game: game, settings: game.desktopSettings, running: false,
                                close: { configure = false }, switchMode: {
                    configure = false
                    DispatchQueue.main.async { game.requestDesktop?() }
                })
            }
    }
}

struct DesktopControls: View {
    @ObservedObject var game: Game
    @ObservedObject var settings: DesktopSettings
    let running: Bool
    let close, switchMode: () -> Void
    @State private var page = Page.stats
    private enum Page: String, CaseIterable {
        case stats = "Numbers", graphs = "Graphs & extras", layout = "Layout"
    }

    var body: some View {
        VStack(spacing: 13) {
            HStack(spacing: 10) {
                Image(systemName: "rectangle.on.rectangle").font(.title2.bold()).foregroundStyle(Paint.mint)
                Text("Desktop HUD").font(.system(size: 20, weight: .heavy, design: .rounded))
                Spacer()
                IconButton(icon: "xmark", label: "Close controls", size: 29, action: close)
            }
            HStack(spacing: 6) {
                ForEach(DesktopPreset.allCases, id: \.self) { preset in
                    Button { settings.preferences.preset = preset } label: {
                        Text(preset.rawValue).font(.system(size: 14, weight: .bold)).frame(maxWidth: .infinity)
                            .frame(height: 37).tile(preset == settings.preferences.preset)
                    }.buttonStyle(.plain)
                }
            }
            HStack(spacing: 5) {
                ForEach(Page.allCases, id: \.self) { tab in
                    Button { page = tab } label: {
                        Text(tab.rawValue).font(.system(size: 13, weight: .bold))
                            .foregroundStyle(tab == page ? Paint.mint : Paint.dim)
                            .frame(maxWidth: .infinity).frame(height: 29)
                            .background(tab == page ? Paint.mint.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            Group {
                switch page {
                case .stats: checklist(DesktopItem.primary + DesktopItem.secondary)
                case .graphs:
                    VStack(alignment: .leading, spacing: 15) {
                        checklist(DesktopItem.extras)
                        Divider()
                        Text("Traces show the last three minutes. The workout graph includes the current interval and countdown.")
                        Text("Hints and missions appear when available. Change them in AI Trainer and Career.")
                    }.foregroundStyle(Paint.dim).font(.system(size: 13)).lineSpacing(2)
                case .layout: layout
                }
            }.frame(maxWidth: .infinity, minHeight: 254, maxHeight: 254, alignment: .top)
            HStack(spacing: 8) {
                if page == .layout {
                    Text("Applies to all three layouts").font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim)
                    Spacer()
                    Button("Reset layout") {
                        settings.preferences.scale = 1
                        settings.preferences.opacity = 0.83
                        settings.preferences.corner = .topLeft
                        settings.preferences.displayID = nil
                        settings.preferences.showsRideControls = true
                    }.buttonStyle(Press(small: true))
                } else {
                    Text("\(settings.preferences.items.count) elements selected")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim)
                    Spacer()
                    Button("Reset \(settings.preferences.preset.rawValue)") {
                        settings.preferences.resetPreset()
                    }.buttonStyle(Press(small: true))
                }
            }
            Divider()
            footer
        }.foregroundStyle(.white).padding(17).frame(width: 414)
            .background(Paint.ink).environment(\.colorScheme, .dark).tint(Paint.mint)
    }

    @ViewBuilder private var footer: some View {
        if running {
            if game.result == nil {
                if game.ride.mode == .free && !game.preview { freeRideControls }
                HStack(spacing: 8) {
                    Button(game.paused ? "Resume" : "Pause") { game.pause() }.buttonStyle(Press(small: true))
                    if !game.preview {
                        Button {
                            game.finish()
                        } label: {
                            Label((game.usesControl ? "End & release" : "Finish demo") +
                                  (settings.endShortcut ? "   ⌃⌥⌘E" : ""), systemImage: "stop.fill")
                        }.buttonStyle(Press(accent: true, small: true))
                    }
                    Spacer(minLength: 0)
                }
            }
            Button(action: switchMode) {
                HStack {
                    Label(game.result == nil ? "Back to openballern" : "Show ride results", systemImage: "macwindow")
                    Spacer()
                    if settings.returnShortcut { Text("⌃⌥⌘O").foregroundStyle(Paint.dim) }
                }
            }.buttonStyle(Press())
        } else {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "bicycle").font(.title2).foregroundStyle(Paint.mint)
                Text("Only the ride controls take clicks. Use the bicycle in the menu bar for settings or to return to the game.")
                    .foregroundStyle(Paint.dim).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }.font(.system(size: 13, weight: .medium))
            Button(action: switchMode) {
                Label("Show over desktop", systemImage: "rectangle.on.rectangle").frame(maxWidth: .infinity)
            }.buttonStyle(Press(accent: true))
        }
    }

    private var freeRideControls: some View {
        HStack(spacing: 10) {
            FreeERGSwitch(game: game, showsKey: false)
            Spacer(minLength: 0)
            if let watts = game.ride.target, let percentage = game.ride.freeERGFTPLabel {
                HStack(spacing: 9) {
                    IconButton(icon: "minus", label: "Lower target by 5 W", size: 32) { game.shift(-1) }
                    Text("\(watts) W").digits(17)
                    Text(percentage).digits(12).foregroundStyle(Paint.mint)
                    IconButton(icon: "plus", label: "Raise target by 5 W", size: 32) { game.shift(1) }
                }.disabled(!game.canToggleFreeERG)
            } else {
                Text("Gear \(game.ride.gear)").digits(14).foregroundStyle(Paint.gold)
            }
        }.lineLimit(1)
    }

    private func checklist(_ fields: [DesktopItem]) -> some View {
        LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 4) {
            ForEach(fields, id: \.self) { item in
                let visible = settings.preferences.items.contains(item)
                Button { settings.toggle(item) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: visible ? "checkmark.square.fill" : "square")
                            .font(.system(size: 16, weight: .medium)).foregroundStyle(visible ? Paint.mint : Paint.dim)
                        Text(item.rawValue).font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(visible ? .white : Paint.dim)
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 7).frame(height: fields.count > 16 ? 24 : 28)
                        .background(.white.opacity(visible ? 0.055 : 0), in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityValue(visible ? "Shown" : "Hidden")
            }
        }
    }

    private var layout: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("MAIN STATS POSITION").captionStyle()
            HStack(spacing: 6) {
                ForEach(DesktopCorner.allCases, id: \.self) { corner in
                    Button { settings.preferences.corner = corner } label: {
                        VStack(spacing: 5) {
                            Image(systemName: corner.icon).font(.system(size: 15, weight: .heavy))
                            Text(corner.rawValue).font(.system(size: 11, weight: .bold))
                        }.frame(maxWidth: .infinity).frame(height: 50).tile(settings.preferences.corner == corner)
                    }.buttonStyle(.plain)
                }
            }
            HStack {
                Text("Size").frame(width: 90, alignment: .leading)
                Slider(value: $settings.preferences.scale, in: 0.7...1.6, step: 0.05)
                Text("\(Int((settings.preferences.scale * 100).rounded()))%").digits(13).frame(width: 45)
            }
            HStack {
                Text("Background").frame(width: 90, alignment: .leading)
                Slider(value: $settings.preferences.opacity, in: 0.25...1, step: 0.05)
                Text("\(Int((settings.preferences.opacity * 100).rounded()))%").digits(13).frame(width: 45)
            }
            Picker("Display", selection: $settings.preferences.displayID) {
                Text("Game display").tag(UInt32?.none)
                ForEach(NSScreen.screens, id: \.desktopID) { screen in
                    Text(screen.localizedName).tag(screen.desktopID)
                }
            }
            Toggle("Show clickable ride controls", isOn: $settings.preferences.showsRideControls)
            Text("Hide the controls to let all clicks pass through to your desktop.")
                .font(.system(size: 12)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
        }.font(.system(size: 13, weight: .semibold))
    }
}
