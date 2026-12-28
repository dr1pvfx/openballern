import SwiftUI
import MetalKit

@main
struct RideApp: App {
    #if DEBUG && targetEnvironment(simulator)
    @StateObject private var game = Game(previewOnly: SimulatorCheck.enabled)
    #else
    @StateObject private var game = Game()
    #endif
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            GeometryReader { proxy in
                // Keep fixed-size dashboards and Garage controls reachable on
                // smaller iPads and in resizable iPadOS windows.
                let scale = max(0.1, min(1, proxy.size.width / 1024, proxy.size.height / 700))
                ZStack {
                    RideSurface(game: game).ignoresSafeArea()
                    RideOverlay(game: game)
                        .modifier(RideKeys(game: game))
                        .frame(width: proxy.size.width / scale, height: proxy.size.height / scale)
                        .scaleEffect(scale)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
            .background(Paint.ink)
            .preferredColorScheme(.dark)
            .statusBarHidden()
            .onAppear {
                #if DEBUG && targetEnvironment(simulator)
                if SimulatorCheck.enabled {
                    Task { await SimulatorCheck.run(game) }
                    return
                }
                #endif
                game.roamControls.enableGamepad()
            }
            .onChange(of: phase == .active && game.keepsDisplayAwake, initial: true) { _, awake in
                UIApplication.shared.isIdleTimerDisabled = awake
            }
            .onChange(of: phase, initial: true) { _, state in
                let active = state == .active
                game.roamControls.focused = active
                // Wait for the first active scene so the initial inactive
                // phase cannot cancel Bluetooth restoration at launch.
                if active {
                    if !game.previewOnly { game.startClock() }
                } else { game.interruptRide() }
            }
        }
    }
}

private struct RideSurface: UIViewRepresentable {
    let game: Game

    func makeUIView(context: Context) -> RideSceneView {
        let scene = RideSceneView(frame: .zero)
        game.scene = scene
        game.updateScene(moving: false)
        return scene
    }

    func updateUIView(_ scene: RideSceneView, context: Context) {}
}

struct TouchControls: View {
    @ObservedObject var game: Game
    @ObservedObject var voice: VoiceChat

    var body: some View {
        if game.ride.source == .demo && game.ride.target == nil && !game.canSteer {
            Menu {
                Button("Add 10 W") { game.adjustDemo(10) }
                Button("Subtract 10 W") { game.adjustDemo(-10) }
            } label: {
                Image(systemName: "bolt.fill").foregroundStyle(Paint.orange).frame(width: 44, height: 44)
            }.accessibilityLabel("Demo power")
        }
        if game.canSteer {
            hold("arrow.left", "Steer left") { game.roamControls.touch(.left, down: $0) }
            hold("hand.raised.fill", "Brake") { game.roamControls.touch(.brake, down: $0) }
            hold("arrow.right", "Steer right") { game.roamControls.touch(.right, down: $0) }
        } else if game.canTalk {
            hold("mic.fill", "Hold to talk") { voice.input(.touch, down: $0) }
        }
    }

    private func hold(_ icon: String, _ label: String, action: @escaping (Bool) -> Void) -> some View {
        HoldControl(icon: icon, label: label, action: action)
    }
}

private struct HoldControl: View {
    let icon: String
    let label: String
    let action: (Bool) -> Void
    @GestureState private var pressed = false

    var body: some View {
        Image(systemName: icon).font(.title2.bold())
            .frame(width: 50, height: 48)
            .background(pressed ? Paint.orange : Color.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
            .accessibilityLabel(label)
            .gesture(DragGesture(minimumDistance: 0).updating($pressed) { _, down, _ in down = true })
            .onChange(of: pressed) { _, down in action(down) }
            .onDisappear { action(false) }
    }
}

struct TicketDraft: View {
    let session: HardwareSupportSession
    @ObservedObject var probe: HardwareProbe
    @State private var model = ""
    @State private var notes = ""

    var body: some View {
        let draft = HardwareSupportPackage(transport: .bluetooth, model: model, firmware: nil,
                                          notes: "iPadOS · " + notes, bluetooth: probe.capture)
        VStack(spacing: 8) {
            HStack {
                TextField("Device make and model", text: $model).fieldStyle()
                Button("Review ticket") {
                    if let draft { session.review(draft) }
                }.buttonStyle(Press(small: true))
                    .disabled(probe.busy || draft == nil || notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            TextField("What happened when you tried to connect?", text: $notes).fieldStyle()
            Text("Review your report and any captured readings before uploading.")
                .foregroundStyle(Paint.dim)
        }
    }
}

private struct RideKeys: ViewModifier {
    @ObservedObject var game: Game
    @FocusState private var focused: Bool
    private var riding: Bool { game.panel == nil && game.result == nil && game.exportRide == nil && game.computerEditor == nil }

    func body(content: Content) -> some View {
        content
            .focusable(riding)
            .focusEffectDisabled()
            .focused($focused)
            .onChange(of: riding, initial: true) { _, value in focused = value }
            .onChange(of: focused) { _, value in
                if !value {
                    game.roamControls.reset()
                    game.online.voice.release()
                }
            }
            .onKeyPress(phases: [.down, .up, .repeat]) { press in
                let key = press.key
                let character = String(key.character).lowercased()
                if press.phase == .up {
                    // A modifier can change while a key is held.
                    if character == "k" {
                        game.online.voice.input(.keyboard(0), down: false)
                        return .handled
                    }
                    if let id = RideControl.key(character), let code = Self.steering[id],
                       game.roamControls.keyUp(code: code) { return .handled }
                    return .ignored
                }
                guard riding, press.modifiers.intersection([.command, .option, .control]).isEmpty else { return .ignored }
                if game.handleRideKey(character, shift: press.modifiers.contains(.shift),
                                      repeating: press.phase == .repeat) { return .handled }
                guard press.phase == .down else { return .ignored }
                if key == "k", game.canTalk {
                    game.online.voice.input(.keyboard(0), down: true)
                    return .handled
                }
                if game.canSteer, let id = RideControl.key(character), let code = Self.steering[id] {
                    _ = game.roamControls.keyDown(code: code, characters: character,
                        repeating: false, shift: press.modifiers.contains(.shift), canSteer: true)
                    return .handled
                }
                switch key {
                case .space: game.pause()
                case .upArrow: game.shift(1)
                case .downArrow: game.shift(-1)
                case .escape: if game.usesControl { game.finish() } else { game.open(.setup) }
                case "m": game.open(.setup)
                case "e": game.toggleFreeERG()
                case "h": game.minimal.toggle()
                case "g", "G":
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    if !game.preview, !game.minimal, !game.expandedMap { game.hudSettings.showGraph.toggle() }
                case "c": game.nextCamera()
                case "f": game.finish()
                case "n": if game.active { game.skip() }
                case "v": if game.ride.world.track != nil { game.expandedMap.toggle() }
                case "w": game.adjustDemo(10)
                case "s": game.adjustDemo(-10)
                default: return .ignored
                }
                return .handled
            }
    }

    private static let steering: [String: UInt16] = ["left": 123, "right": 124, "a": 0, "d": 2, "x": 7]
}
