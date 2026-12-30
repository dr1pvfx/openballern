import Foundation

/// User bindings override the built-in press for one input. Held controls
/// (steering, braking and voice) and Escape keep their original release paths.
enum RideAction: String, Codable, CaseIterable {
    case previousPage, nextPage, rider, page1, page2, page3, page4
    case stats, graph, expandGraph, compactGraph, hideGraph, nextRange, five, fifteen, thirty, fullRide
    case heartTrace, cadenceTrace, speedDetails, minimal
    case increaseTransparency, decreaseTransparency, editTransparency
    case editPages, editLeft, editCenter, editStats, editControls
    case easier, harder, erg, pause, camera, map, skip, finish, alerts, workoutRange, demoUp, demoDown
    case menu, devices, garage, bikes, career, friends, online, desktop
    case traffic, horn, interact, report, disabled

    static let groups: [(name: String, items: [(RideAction, String)])] = [
        ("HUD", [(.stats, "Extra stats"), (.graph, "Toggle graph"), (.minimal, "Hide / show HUD"),
                 (.speedDetails, "Speed breakdown"), (.increaseTransparency, "More transparent"),
                 (.decreaseTransparency, "More opaque")]),
        ("Bike computer", [(.previousPage, "Previous page"), (.nextPage, "Next page"), (.rider, "Rider card"),
                           (.page1, "Page 1"), (.page2, "Page 2"), (.page3, "Page 3"), (.page4, "Page 4")]),
        ("Ride history", [(.expandGraph, "Expand graph"), (.compactGraph, "Compact graph"),
                          (.hideGraph, "Close graph"), (.nextRange, "Next time range"),
                          (.five, "Last 5 minutes"), (.fifteen, "Last 15 minutes"), (.thirty, "Last 30 minutes"),
                          (.fullRide, "Full ride"), (.heartTrace, "Heart rate line"), (.cadenceTrace, "Cadence line")]),
        ("Ride", [(.easier, "Easier / lower"), (.harder, "Harder / raise"), (.erg, "Free ride ERG"),
                  (.pause, "Pause / resume"), (.camera, "Change camera"), (.map, "Expand / close map"),
                  (.skip, "Next interval"), (.workoutRange, "Workout graph range"), (.alerts, "Ride alerts"),
                  (.finish, "Finish ride")]),
        ("Edit", [(.editPages, "Edit pages"), (.editLeft, "Edit top left"), (.editCenter, "Edit top center"),
                  (.editStats, "Edit stats row"), (.editControls, "Map controls"), (.editTransparency, "HUD transparency")]),
        ("Menus", [(.menu, "Ride menu"), (.devices, "Devices"), (.garage, "Garage"), (.bikes, "Bike picker"),
                   (.career, "Career"), (.friends, "Friends"), (.online, "Multiplayer"), (.desktop, "Desktop HUD")]),
        ("Traffic", [(.traffic, "Toggle traffic"), (.horn, "Mute / unmute horn"),
                     (.interact, "Interact with car"), (.report, "Report passing car")]),
        ("Demo", [(.demoUp, "Demo +10 W"), (.demoDown, "Demo −10 W")]),
        ("Other", [(.disabled, "Disable input")])
    ]

    static let titles = Dictionary(uniqueKeysWithValues: groups.flatMap(\.items))
    var title: String { Self.titles[self] ?? rawValue }

    var supported: Bool {
        #if !os(macOS)
        if self == .desktop { return false }
        #endif
        #if !DEBUG
        if self == .demoUp || self == .demoDown { return false }
        #endif
        return true
    }
}

enum RideControl {
    static let keys = Array("abcdefghijklmnopqrstuvwxyz0123456789").map(String.init) +
        ["minus", "plus", "left", "right", "up", "down", "space"]

    static func label(_ key: String) -> String {
        switch key {
        case "minus": "−"
        case "plus": "+"
        case "left": "←"
        case "right": "→"
        case "up": "↑"
        case "down": "↓"
        case "space": "Space"
        default: key.uppercased()
        }
    }

    static func keyID(_ key: String, shift: Bool) -> String {
        (shift ? "shift." : "key.") + key
    }

    static let inputs: [String: String] = {
        var result = Dictionary(uniqueKeysWithValues: RideButton.allCases.map { ($0.rawValue, $0.label) })
        for key in keys {
            result[keyID(key, shift: false)] = label(key)
            result[keyID(key, shift: true)] = "Shift + " + label(key)
        }
        return result
    }()

    static func standard(_ input: String) -> String {
        switch input {
        case "clickPlus": return "Harder / steer right"
        case "clickMinus": return "Easier / steer left"
        case "clickLeft", "padLeft": return "Steer left"
        case "clickRight", "padRight": return "Steer right"
        case "clickA": return "Push to talk"
        case "clickB": return "Easier on right pod"
        case "padA": return "Brake on micro pad"
        case "shift.g": return "Toggle graph"
        default: break
        }
        let shifted = input.hasPrefix("shift.")
        let key = String(input.split(separator: ".").last ?? "")
        #if os(iOS)
        if shifted || key == "plus" || key == "minus" { return "Unassigned" }
        switch key {
        case "left", "a": return "Steer left"
        case "right", "d": return "Steer right"
        case "x": return "Brake"
        default: break
        }
        #endif
        switch key {
        case "a" where !shifted: return "Steer left / report"
        case "d" where !shifted: return "Steer right / devices"
        case "x": return "Brake / interact"
        case "left": return "Steer left / easier"
        case "right": return "Steer right / harder"
        case "k": return "Push to talk"
        default: break
        }
        let shortcuts: [String: RideAction] = [
            "up": .harder, "plus": .harder, "down": .easier, "minus": .easier,
            "e": .erg, "space": .pause, "v": .map, "m": .menu, "c": .camera, "h": .minimal,
            "f": .finish, "n": .skip, "w": .demoUp, "s": .demoDown
        ]
        if let action = shortcuts[key], action.supported { return action.title }
        #if os(macOS)
        let mac: [String: RideAction] = ["d": .devices, "a": .report, "p": .career, "t": .traffic,
                                       "g": .garage, "b": .bikes, "l": .online, "j": .friends, "o": .desktop]
        if let action = mac[key] { return action.title }
        #endif
        return "Unassigned"
    }

    static func key(_ character: String) -> String? {
        switch character {
        case "\u{f700}": return "up"
        case "\u{f701}": return "down"
        case "\u{f702}": return "left"
        case "\u{f703}": return "right"
        case " ": return "space"
        case "=", "+": return "plus"
        case "-", "_": return "minus"
        default:
            let lower = character.lowercased()
            return keys.contains(lower) ? lower : nil
        }
    }
}

extension RideHUDSettings {
    /// Prefer the original on-screen hint until that particular key is reassigned.
    func shortcut(_ action: RideAction, fallback: String?) -> String? {
        let id: String?
        if let fallback, hud.bindings[fallback] == nil { id = fallback }
        else {
            id = hud.bindings.filter { ($0.key.hasPrefix("key.") || $0.key.hasPrefix("shift.")) && $0.value == action }
                .keys.min()
        }
        guard let id else { return nil }
        return RideControl.inputs[id]?.replacingOccurrences(of: "Shift + ", with: "⇧")
    }

    func hint(_ title: String, _ action: RideAction, _ fallback: String?) -> String {
        guard let key = shortcut(action, fallback: fallback) else { return title }
        return "\(title)  ·  \(key)"
    }
}

extension Game {
    func editComputer(_ section: EditorSection, slot: Int? = nil) {
        guard computerEditor == nil else { return }
        showSpeed = false
        computerEditor = ComputerSession(settings: hudSettings, section: section, slot: slot)
    }

    private var allowsRideActions: Bool {
        !preview && panel == nil && result == nil && !desktopActive && exportRide == nil &&
            computerEditor == nil && roamControls.focused
    }

    /// Events mapped to an unavailable action must still consume the native
    /// command. A graph key must never shift or finish a ride on key repeat.
    @discardableResult
    func handleRideKey(_ character: String, shift: Bool, repeating: Bool, code: UInt16? = nil) -> Bool {
        // AppKit recomputes modifiers on every repeat. Releasing Shift while
        // ↑ is held must not turn a mapped command back into a gear change.
        if let code {
            if repeating && mappedKeysDown.contains(code) { return true }
            if !repeating { mappedKeysDown.remove(code) }
        }
        guard !preview, let key = RideControl.key(character) else { return false }
        guard let action = hudSettings.hud.bindings[RideControl.keyID(key, shift: shift)] else {
            #if os(macOS) && arch(arm64)
            if !shift, canAnswerCoach, let question = coach.question, key == "1" || key == "2" {
                if !repeating { replyToCoach(question.id, right: key == "2") }
                return true
            }
            #endif
            return false
        }
        if let code { mappedKeysDown.insert(code) }
        if allowsRideActions && !repeating { performRideAction(action) }
        return true
    }

    func handleRideButton(_ button: RideButton) -> Bool {
        guard let action = hudSettings.hud.bindings[button.rawValue] else { return false }
        if button.isClick && panel == .devices {
            clickStatus = "\(button.label)  \(action.title)"
        }
        if allowsRideActions { performRideAction(action) }
        return true
    }

    func pollRideButtons() {
        let buttons = roamControls.pollButtons(enabled: allowsRideActions, mapped: hudSettings.mappedButtons)
        for button in buttons { _ = handleRideButton(button) }
    }

    private func performRideAction(_ action: RideAction) {
        guard action.supported else { return }
        let hud = hudSettings
        func reveal() {
            minimal = false
            expandedMap = false
        }
        func showRange(_ range: RideHistoryRange) {
            reveal()
            hud.graphRange = range
            if !hud.compactGraph { hud.showGraph = true }
        }
        func next<T: CaseIterable & Equatable>(_ item: T) -> T {
            let cases = Array(T.allCases)
            return cases[((cases.firstIndex(of: item) ?? 0) + 1) % cases.count]
        }
        switch action {
        case .nextPage: reveal(); hud.page = hud.page.neighbor(forward: true)
        case .previousPage: reveal(); hud.page = hud.page.neighbor(forward: false)
        case .rider: reveal(); hud.page = .rider
        case .page1: reveal(); hud.page = .averages
        case .page2: reveal(); hud.page = .fiveMinutes
        case .page3: reveal(); hud.page = .heart
        case .page4: reveal(); hud.page = .power
        case .stats: reveal(); hud.showStats.toggle()
        case .graph: reveal(); hud.showGraph.toggle()
        case .expandGraph: reveal(); hud.showGraph = true
        case .compactGraph: reveal(); hud.dockGraph()
        case .hideGraph: hud.closeGraph()
        case .nextRange: showRange(next(hud.graphRange))
        case .five: showRange(.five)
        case .fifteen: showRange(.fifteen)
        case .thirty: showRange(.thirty)
        case .fullRide: showRange(.ride)
        case .heartTrace: showRange(hud.graphRange); hud.graphHeart.toggle()
        case .cadenceTrace: showRange(hud.graphRange); hud.graphCadence.toggle()
        case .speedDetails: reveal(); showSpeed.toggle()
        case .minimal: expandedMap = false; minimal.toggle()
        case .camera: nextCamera()
        case .map: if ride.world.track != nil { expandedMap.toggle() }
        case .menu: open(.setup)
        case .devices: open(.devices)
        case .garage: openCareer(.garage)
        case .bikes: openCareer(.garage, showBikes: true)
        case .career: openCareer()
        case .friends: open(.friends)
        case .online: open(.online)
        case .desktop: requestDesktop?()
        case .easier: shift(-1)
        case .harder: shift(1)
        case .erg: if canToggleFreeERG { toggleFreeERG() }
        case .pause: pause()
        case .finish: finish()
        case .skip: if active, ride.mode == .workout, ride.current != nil { skip() }
        case .workoutRange: hud.workoutScale = next(hud.workoutScale)
        case .alerts: alerts.settings.enabled.toggle(); flash(alerts.settings.enabled ? "Ride alerts on" : "Ride alerts off")
        case .traffic: if ride.roam == nil { setTraffic(!trafficEnabled) }
        case .horn: toggleHorn()
        case .interact: if let id = ride.traffic.parked?.id { interactWithTraffic(id) }
        case .report: if let id = ride.traffic.pass?.id { reportCar(id) }
        case .demoUp: adjustDemo(10)
        case .demoDown: adjustDemo(-10)
        case .increaseTransparency, .decreaseTransparency:
            reveal()
            var updated = hud.hud
            let change = action == .increaseTransparency ? 10 : -10
            updated.transparency = min(100, max(0, updated.transparency + change))
            if updated != hud.hud { hud.saveHUD(updated) }
            flash("HUD transparency \(updated.transparency)%")
        case .editTransparency: editComputer(.transparency)
        case .editLeft: editComputer(.topLeft)
        case .editCenter: editComputer(.topCenter)
        case .editStats: editComputer(.stats)
        case .editPages: editComputer(.pages)
        case .editControls: editComputer(.controls)
        case .disabled: break
        }
    }
}
