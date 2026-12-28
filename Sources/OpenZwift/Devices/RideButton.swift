/// Stable identifiers shared by physical controllers and saved ride shortcuts.
enum RideButton: String, CaseIterable, Codable {
    case clickPlus, clickMinus, clickUp, clickDown, clickLeft, clickRight, clickA, clickB, clickY, clickZ
    case padA, padB, padX, padY, padLB, padRB, padUp, padDown, padLeft, padRight

    var isClick: Bool { rawValue.hasPrefix("click") }

    var label: String {
        let name: String = switch self {
        case .clickPlus: "+"
        case .clickMinus: "−"
        case .clickUp, .padUp: "Up"
        case .clickDown, .padDown: "Down"
        case .clickLeft, .padLeft: "Left"
        case .clickRight, .padRight: "Right"
        case .clickA, .padA: "A"
        case .clickB, .padB: "B"
        case .clickY, .padY: "Y"
        case .clickZ: "Z"
        case .padX: "X"
        case .padLB: "LB"
        case .padRB: "RB"
        }
        return (isClick ? "Click " : "Pad ") + name
    }
}
