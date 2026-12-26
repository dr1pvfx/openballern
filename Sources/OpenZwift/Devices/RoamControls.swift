import Combine
import Foundation
import GameController

/// Sample only for active steering, mapped buttons and visible ride choices.
/// No global keyboard hooks, discovery sessions or background handlers.
@MainActor
final class RoamControls: ObservableObject {
    var controllerName: String? { readPad(false)?.name }
    var menuPad: Pad? { focused ? readPad(true) : nil }
    @Published var clickSteering = false {
        didSet { pulseUntil = 0 }
    }

    var focused = true {
        didSet { if !focused { reset() } }
    }

    enum Action { case left, right, brake }
    private var touches = Set<Action>()

    func touch(_ action: Action, down: Bool) {
        if down && focused { touches.insert(action) }
        else { touches.remove(action) }
    }

    private var held: [UInt16: Action] = [:]
    private var pulse = 0, arrows = 0
    private var pulseUntil = 0.0, arrowsUntil = 0.0
    private var padID: ObjectIdentifier?
    private var needsNeutral = true
    private var buttonPadID: ObjectIdentifier?
    private var heldButtons = Set<RideButton>()
    private var mappedButtons = Set<RideButton>()
    private var readPad: (Bool) -> Pad?
    private let now: () -> TimeInterval

    init(readPad: @escaping (Bool) -> Pad? = { _ in nil },
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.readPad = readPad
        self.now = now
    }

    /// Only the interactive application uses GameController. Headless rides,
    /// preview generation and tests never enumerate physical controllers.
    func enableGamepad() {
        readPad = Pad.current
    }

    func reset() {
        held.removeAll()
        touches.removeAll()
        pulseUntil = 0
        arrowsUntil = 0
        needsNeutral = true
        buttonPadID = nil
        heldButtons.removeAll()
        mappedButtons.removeAll()
    }

    /// The first sample on connection, resume or returning from a menu is
    /// the baseline. A held button must be released before its next action.
    func pollButtons(enabled: Bool, mapped: Set<RideButton>) -> [RideButton] {
        mappedButtons = focused && enabled ? mapped : []
        guard mappedButtons.contains(where: { !$0.isClick }), let pad = readPad(true) else {
            buttonPadID = nil
            heldButtons.removeAll()
            return []
        }
        let down = pad.buttons
        defer {
            buttonPadID = pad.id
            heldButtons = down
        }
        guard buttonPadID == pad.id, down != heldButtons else { return [] }
        return RideButton.allCases.filter { mapped.contains($0) && down.contains($0) && !heldButtons.contains($0) }
    }

    /// Keep Shift+A/D available for the existing report and device shortcuts.
    func keyDown(code: UInt16, characters: String?, repeating: Bool, shift: Bool, canSteer: Bool) -> Bool {
        guard canSteer, focused else { return false }
        let action: Action
        switch code {
        case 123: action = .left
        case 124: action = .right
        default:
            switch characters?.lowercased() {
            case "a" where !shift: action = .left
            case "d" where !shift: action = .right
            case "x": action = .brake
            default: return false
            }
        }
        // A held key can repeat after switching back to this app or resuming.
        // Only a fresh press should arm steering again.
        if !repeating { held[code] = action }
        return true
    }

    func keyUp(code: UInt16) -> Bool {
        held.removeValue(forKey: code) != nil
    }

    /// Opt-in fallback for the original two-button Click.
    func click(_ direction: Int) {
        guard focused, clickSteering else { return }
        pulse = direction.signum()
        pulseUntil = now() + 0.35
    }

    /// The v2 left pod has its own arrows, independent of the shifters.
    func steerClick(_ direction: Int) {
        guard focused else { return }
        arrows = direction.signum()
        // An interrupted BLE stream can lose the release before disconnect.
        arrowsUntil = now() + 5
    }

    func sample() -> (steer: Double, brake: Double) {
        guard focused else { return (0, 0) }
        let pad = readPad(true)
        if padID != pad?.id {
            padID = pad?.id
            needsNeutral = true
        }
        let analog = pad?.axes(excluding: mappedButtons) ?? (steer: 0.0, brake: 0.0)
        if analog.steer == 0 && analog.brake == 0 { needsNeutral = false }
        var steer = needsNeutral ? 0 : analog.steer
        let brake = needsNeutral ? 0 : analog.brake
        let time = now()
        if time < pulseUntil { steer = Double(pulse) }
        if time < arrowsUntil && arrows != 0 { steer = Double(arrows) }
        let left = held.values.contains(.left) || touches.contains(.left)
        let right = held.values.contains(.right) || touches.contains(.right)
        if left || right { steer = left == right ? 0 : (left ? -1 : 1) }
        return (steer, held.values.contains(.brake) || touches.contains(.brake) ? 1 : brake)
    }

    struct Pad {
        let id: ObjectIdentifier
        let name: String
        var stick = 0.0, dpad = 0.0, trigger = 0.0

        var stickY = 0.0, dpadY = 0.0
        var confirm = false, back = false

        var x = false, y = false, lb = false, rb = false, micro = false

        var buttons: Set<RideButton> {
            var down = Set<RideButton>()
            if confirm { down.insert(.padA) }
            if back { down.insert(micro ? .padX : .padB) }
            if x { down.insert(.padX) }
            if y { down.insert(.padY) }
            if lb { down.insert(.padLB) }
            if rb { down.insert(.padRB) }
            if dpad <= -0.5 { down.insert(.padLeft) }
            if dpad >= 0.5 { down.insert(.padRight) }
            if dpadY >= 0.5 { down.insert(.padUp) }
            if dpadY <= -0.5 { down.insert(.padDown) }
            return down
        }

        func axes(excluding mapped: Set<RideButton>) -> (steer: Double, brake: Double) {
            func scale(_ value: Double, deadZone: Double) -> Double {
                guard value.isFinite, abs(value) > deadZone else { return 0 }
                let magnitude = min(1, (abs(value) - deadZone) / (1 - deadZone))
                return value < 0 ? -magnitude : magnitude
            }
            let useDpad = abs(dpad) >= 0.5 && !mapped.contains(dpad < 0 ? .padLeft : .padRight)
            let direction = useDpad ? (dpad < 0 ? -1.0 : 1.0) : scale(stick, deadZone: 0.16)
            let brake = micro && mapped.contains(.padA) ? 0 : max(0, scale(trigger, deadZone: 0.04))
            return (direction, brake)
        }

        /// Read the live list each frame so unplugging (including while
        /// turning) never leaves a cached nonzero input in the simulation.
        static func current(withAxes: Bool) -> Self? {
            let pads = GCController.controllers()
            guard !pads.isEmpty else { return nil }
            func read(_ device: GCController) -> Self? {
                let id = ObjectIdentifier(device)
                let name = device.vendorName ?? device.productCategory
                if !withAxes, device.extendedGamepad != nil || device.microGamepad != nil {
                    return Self(id: id, name: name)
                }
                if let pad = device.extendedGamepad {
                    return Self(id: id, name: name, stick: Double(pad.leftThumbstick.xAxis.value),
                                dpad: Double(pad.dpad.xAxis.value),
                                trigger: Double(max(pad.leftTrigger.value, pad.rightTrigger.value)),
                                stickY: Double(pad.leftThumbstick.yAxis.value), dpadY: Double(pad.dpad.yAxis.value),
                                confirm: pad.buttonA.isPressed, back: pad.buttonB.isPressed,
                                x: pad.buttonX.isPressed, y: pad.buttonY.isPressed,
                                lb: pad.leftShoulder.isPressed, rb: pad.rightShoulder.isPressed)
                }
                if let pad = device.microGamepad {
                    return Self(id: id, name: name, dpad: Double(pad.dpad.xAxis.value),
                                trigger: Double(pad.buttonA.value), dpadY: Double(pad.dpad.yAxis.value),
                                confirm: pad.buttonA.isPressed, back: pad.buttonX.isPressed, micro: true)
                }
                return nil
            }
            if let current = GCController.current, pads.contains(where: { $0 === current }),
               let input = read(current) { return input }
            return pads.lazy.compactMap(read).first
        }
    }
}
