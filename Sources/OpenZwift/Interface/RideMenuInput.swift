import SwiftUI

enum RideMenuAction: Equatable {
    case up, down, left, right, confirm, back
}

/// Treat a press as one selection. Opening a page, returning from a popover
/// or plugging in a controller always requires letting go first.
struct RideMenuPad {
    private var device: ObjectIdentifier?
    private var ready = false

    mutating func update(_ pad: RoamControls.Pad?) -> RideMenuAction? {
        if device != pad?.id {
            device = pad?.id
            ready = false
        }
        guard let pad else { return nil }
        let x = abs(pad.dpad) > 0.4 ? pad.dpad : pad.stick
        let y = abs(pad.dpadY) > 0.4 ? pad.dpadY : pad.stickY
        if !pad.confirm && !pad.back && max(abs(x), abs(y)) < 0.3 {
            ready = true
            return nil
        }
        guard ready, pad.confirm || pad.back || max(abs(x), abs(y)) > 0.6 else { return nil }
        ready = false
        if pad.back { return .back }
        if abs(x) > 0.6 || abs(y) > 0.6 {
            if abs(y) > abs(x) { return y > 0 ? .up : .down }
            return x > 0 ? .right : .left
        }
        return .confirm
    }
}

struct RideMenuInput: ViewModifier {
    let game: Game
    let panel: Panel
    let enabled: Bool
    var backOnly = false
    let handle: (RideMenuAction) -> Void
    @FocusState private var focused: Bool

    private var active: Bool {
        enabled && game.preview && game.panel == panel && game.problem == nil && game.result == nil
    }

    func body(content: Content) -> some View {
        content.focusable(active).focusEffectDisabled().focused($focused)
            .onChange(of: active, initial: true) { _, value in focused = value }
            .onKeyPress(phases: .down) { key in
                guard active, key.modifiers.intersection([.command, .control, .option]).isEmpty else { return .ignored }
                if backOnly && key.key != .delete { return .ignored }
                switch key.key {
                case .upArrow: handle(.up)
                case .downArrow: handle(.down)
                case .leftArrow: handle(.left)
                case .rightArrow: handle(.right)
                case .return, .space: handle(.confirm)
                case .delete: handle(.back)
                default: return .ignored
                }
                return .handled
            }
            .task(id: active) { @MainActor in
                guard active, !game.previewOnly else { return }
                var input = RideMenuPad()
                while !Task.isCancelled && active {
                    let pad = game.roamControls.menuPad
                    if let action = input.update(pad), !backOnly || action == .back { handle(action) }
                    do { try await Task.sleep(for: .milliseconds(pad == nil ? 250 : 25)) }
                    catch { return }
                }
            }
    }
}

extension View {
    func rideCursor(_ highlighted: Bool) -> some View {
        overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(highlighted ? Paint.mint : Color.clear, lineWidth: 3)
            .padding(-4).allowsHitTesting(false))
    }
}
