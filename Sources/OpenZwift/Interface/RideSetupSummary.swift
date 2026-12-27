import SwiftUI

/// A draft for the next ride. Never edit the active ride's frozen physics.
struct RideSetupPreview {
    let model: SpeedModel
    let equipped: SpeedModel
    let settings: SpeedSettings
    let riderKg: Double
    private let measuredBike: Bool

    init?(_ rider: Rider, source: RideInput, body: BodyDraft? = nil, kit: RiderKit? = nil,
          settings: SpeedSettings? = nil, preset: SpeedPreset? = nil) {
        var next = rider
        // An untouched editor may display a rounded weight. Keep the saved precision.
        if let body {
            guard body.message == nil else { return nil }
            if body != BodyDraft(rider) { body.apply(to: &next) }
        }
        if let kit { next.kit = kit }
        if let settings { next.speedSettings = settings }
        if let preset { next.speedPreset = preset }
        self.settings = next.speedSettings ?? SpeedSettings()
        guard self.settings.valid else { return nil }
        riderKg = next.weight
        measuredBike = self.settings.bikeKg == nil && next.kit?.measuredBuild != nil
        model = SpeedModel(rider: next, source: source)

        // Compare the saved bike, rider, posture and calibration under the same
        // road and power reference. Moving the meter cannot save any power.
        var baseline = rider
        var saved = rider.speedSettings ?? SpeedSettings()
        saved.surface = self.settings.surface
        saved.meter = self.settings.meter
        baseline.speedSettings = saved
        equipped = SpeedModel(rider: baseline, source: source)
    }

    // Use the HUD’s effective drag area with the bike moving forward in calm
    // air. Any positive speed opens the canopy without altering calibration.
    var stillAirCdA: Double { model.load(grade: 0).effectiveCdA(at: 35.0 / 3.6) }

    enum ValueSource: String {
        case estimated = "Estimated", manual = "Manual", minimum = "Bike minimum"

        init(_ value: Double?, applied: Double) {
            guard let value else { self = .estimated; return }
            self = value == applied ? .manual : .minimum
        }
    }

    var bikeSource: ValueSource { ValueSource(settings.bikeKg, applied: model.bikeKg) }
    var dragSource: ValueSource { ValueSource(settings.cda, applied: model.cda) }
    var rollingSource: ValueSource { ValueSource(settings.crr, applied: model.crr) }

    var weightHelp: String {
        if measuredBike {
            return String(format: "%.2f kg rider + %.2f kg measured bike. This build’s weight already includes equipment.",
                          riderKg, model.bikeKg)
        }
        return String(format: "%.2f kg rider + %.2f kg loaded bike. %@", riderKg, model.bikeKg,
               settings.bikeKg == nil ? "Includes fitted wheels and luggage. Wheel rotation affects acceleration separately." :
                "Manual bike weight replaces the whole build, including luggage. Clear it under Speed → Calibration to follow parts.")
    }

    var dragHelp: String {
        let detail = switch dragSource {
        case .manual: "Your measured CdA replaces position, body and equipment estimates. Clear it under Speed → Calibration to follow the build."
        case .minimum: "This bike sets a minimum drag area above your manual value."
        case .estimated: "\(model.preset.name) estimates it from your position, body and equipment."
        }
        let canopy = model.windbreak.diameter == 0 ? "" :
            String(format: " Includes %.4f m² rider and bike plus %.4f m² windbreak in still air.", model.cda, model.windbreak.dragArea)
        return "CdA is drag coefficient times frontal area. A lower value means less air resistance at the same speed. " + detail + canopy
    }

    var rollingHelp: String {
        let detail = switch rollingSource {
        case .manual: "Your manual value replaces the tyre and surface estimate. Clear it under Speed → Calibration to follow the tyres."
        case .minimum: "This bike sets a minimum rolling resistance above your manual value."
        case .estimated: model.usesRacingTyres
            ? "Virtual Racing uses road tyres on pavement. Switch to Realistic to use your fitted tyres."
            : "The estimate uses the bike, tyres and selected surface."
        }
        return "Crr is the rolling resistance coefficient on a dry road. Lower values roll more easily. " + detail + " Wet roads add resistance."
    }
}

/// Signed changes are draft minus equipped. Power saved has the opposite sign.
/// At steady speed the wheels have no rotational acceleration.
struct RideSetupComparison {
    let massChange, dragChange, rollingChange: Double
    let equippedWatts, previewWatts: Double
    var wattsSaved: Double { equippedWatts - previewWatts }

    init(_ preview: RideSetupPreview, kmh: Int, grade: Int) {
        let speed = Double(kmh) / 3.6
        let saved = preview.equipped
        let draft = preview.model
        let before = saved.load(grade: Double(grade))
        let after = draft.load(grade: Double(grade))
        massChange = draft.mass - saved.mass
        dragChange = after.effectiveCdA(at: speed) - before.effectiveCdA(at: speed)
        rollingChange = draft.crr - saved.crr
        equippedWatts = before.total(at: speed) * speed / saved.efficiency
        previewWatts = after.total(at: speed) * speed / draft.efficiency
    }

    var powerLabel: String {
        guard abs(wattsSaved) > 1e-8 else { return "0 W change" }
        let amount = abs(wattsSaved) < 0.05 ? "<0.1" : String(format: "%.1f", abs(wattsSaved))
        return amount + (wattsSaved > 0 ? " W saved" : " W more")
    }
}

struct RideSetupSummary: View {
    static let height: CGFloat = 110
    let preview: RideSetupPreview
    @State private var details = false
    @State private var kmh = 35
    @State private var grade = 0

    var body: some View {
        let model = preview.model
        let change = RideSetupComparison(preview, kmh: kmh, grade: grade)
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                metric("System weight", String(format: "%.2f kg", model.mass),
                       String(format: "%.2f kg bike", model.bikeKg), preview.bikeSource, preview.weightHelp,
                       delta: change.massChange * 1000, format: abs(change.massChange) < 0.001 ? "%+.2g g" : "%+.0f g",
                       manual: String(format: "%.2f kg · manual", model.bikeKg))
                Divider()
                metric("Drag area · CdA", String(format: "%.4f m²", preview.stillAirCdA),
                       model.windbreak.diameter > 0 ? "With canopy" : model.position.rawValue,
                       preview.dragSource, preview.dragHelp, delta: change.dragChange, format: abs(change.dragChange) < 0.0001 ? "%+.6f m²" : "%+.4f m²",
                       manual: model.windbreak.diameter > 0 ? "Manual + canopy" : "Manual")
                Divider()
                metric("Rolling · Crr", String(format: "%.4f", model.crr),
                       model.surface.rawValue.capitalized, preview.rollingSource, preview.rollingHelp,
                       delta: change.rollingChange, format: abs(change.rollingChange) < 0.0001 ? "%+.6f" : "%+.4f")
                Button { details.toggle() } label: {
                    Image(systemName: "info.circle").font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Paint.dim).frame(width: 26, height: 36).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("How the next ride compares")
                    .help("See power for both setups and how the comparison works.")
                    .popover(isPresented: $details) { explanation(change) }
            }
            Divider()
            HStack(spacing: 8) {
                Text("vs equipped").font(.system(size: 12, weight: .semibold)).foregroundStyle(Paint.dim)
                Picker("Comparison speed", selection: $kmh) {
                    ForEach(Array(stride(from: 10, through: 60, by: 5)), id: \.self) { value in
                        Text("\(value) km/h").tag(value)
                    }
                }.labelsHidden().fixedSize().help("Hold both setups at this speed. This only changes the comparison.")
                Picker("Comparison grade", selection: $grade) {
                    ForEach([0, 3, 5, 8, 10], id: \.self) { value in
                        Text(value == 0 ? "Flat" : "+\(value)%").tag(value)
                    }
                }.labelsHidden().fixedSize().help("Compare on a flat road or a climb. Weight matters more uphill.")
                Spacer(minLength: 0)
                Text(change.powerLabel).digits(14).foregroundStyle(tint(-change.wattsSaved))
                    .help(powerDetail(change))
            }.controlSize(.small).lineLimit(1).minimumScaleFactor(0.85)
        }.padding(.horizontal, 12).padding(.vertical, 8).frame(height: Self.height).tile()
    }

    private func powerDetail(_ change: RideSetupComparison) -> String {
        let meter = preview.model.meter == .hub ? "at the wheel" : "at the pedals"
        return String(format: "Equipped %.1f W → Preview %.1f W %@", change.equippedWatts, change.previewWatts, meter)
    }

    private func explanation(_ change: RideSetupComparison) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Compared with your equipped setup").font(.headline)
            Text(powerDetail(change)).fontWeight(.semibold).foregroundStyle(Paint.mint)
            Text("Both setups ride solo at \(kmh) km/h on a \(grade)% grade in calm air. They use the same dry surface and power meter. The comparison includes air drag, rolling resistance, bearings and climbing.")
            Divider()
            Text(preview.weightHelp)
            Text(preview.dragHelp)
            Text(preview.rollingHelp)
        }.font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            .padding(18).frame(width: 350)
    }

    private func tint(_ change: Double) -> Color {
        abs(change) < 1e-8 ? Paint.dim : change < 0 ? Paint.mint : Paint.gold
    }

    private func metric(_ label: String, _ value: String, _ detail: String,
                        _ source: RideSetupPreview.ValueSource, _ help: String,
                        delta: Double, format: String, manual: String = "Manual") -> some View {
        let caption = switch source {
        case .estimated: detail
        case .manual: manual
        case .minimum: source.rawValue
        }
        return VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(Paint.dim)
            Text(value).digits(19).foregroundStyle(Paint.mint)
            HStack(spacing: 5) {
                if abs(delta) > 1e-8 {
                    Text(String(format: format, delta)).monospacedDigit().bold()
                        .foregroundStyle(tint(delta)).layoutPriority(1)
                }
                Text(caption).foregroundStyle(source == .estimated ? Paint.dim : Paint.gold)
            }.font(.system(size: 11, weight: .medium))
        }.lineLimit(1).minimumScaleFactor(0.82).frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle()).help(help)
            .accessibilityElement(children: .combine).accessibilityHint(help)
    }
}
