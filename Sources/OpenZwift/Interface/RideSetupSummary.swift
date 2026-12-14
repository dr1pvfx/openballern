import SwiftUI

/// A draft for the next ride. Never edit the active ride's frozen physics.
struct RideSetupPreview {
    let model: SpeedModel
    let settings: SpeedSettings
    let riderKg: Double

    init?(_ rider: Rider, source: RideInput, body: BodyDraft? = nil, kit: RiderKit? = nil,
          settings: SpeedSettings? = nil) {
        var next = rider
        // An untouched editor may display a rounded weight. Keep the saved precision.
        if let body {
            guard body.message == nil else { return nil }
            if body != BodyDraft(rider) { body.apply(to: &next) }
        }
        if let kit { next.kit = kit }
        if let settings { next.speedSettings = settings }
        self.settings = next.speedSettings ?? SpeedSettings()
        guard self.settings.valid else { return nil }
        riderKg = next.weight
        model = SpeedModel(rider: next, source: source)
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
        String(format: "%.2f kg rider + %.2f kg loaded bike. %@", riderKg, model.bikeKg,
               settings.bikeKg == nil ? "Includes fitted wheels and luggage. Wheel rotation affects acceleration separately." :
                "Manual bike weight replaces the whole build, including luggage. Clear it under Speed → Calibration to follow parts.")
    }

    var dragHelp: String {
        let detail = switch dragSource {
        case .manual: "Your measured CdA replaces position, body and equipment estimates. Clear it under Speed → Calibration to follow the build."
        case .minimum: "This bike sets a minimum drag area above your manual value."
        case .estimated: "The game estimates it from your position, body and equipment."
        }
        let canopy = model.windbreak.diameter == 0 ? "" :
            String(format: " Includes %.4f m² rider and bike plus %.4f m² windbreak in still air.", model.cda, model.windbreak.dragArea)
        return "CdA is drag coefficient times frontal area. A lower value means less air resistance at the same speed. " + detail + canopy
    }

    var rollingHelp: String {
        let detail = switch rollingSource {
        case .manual: "Your manual value replaces the tyre and surface estimate. Clear it under Speed → Calibration to follow the tyres."
        case .minimum: "This bike sets a minimum rolling resistance above your manual value."
        case .estimated: "The estimate uses the bike, tyres and selected surface."
        }
        return "Crr is the rolling resistance coefficient on a dry road. Lower values roll more easily. " + detail + " Wet roads add resistance."
    }
}

struct RideSetupSummary: View {
    let preview: RideSetupPreview
    @State private var details = false

    var body: some View {
        let model = preview.model
        HStack(spacing: 8) {
            metric("System weight", String(format: "%.2f kg", model.mass),
                   String(format: "%.2f kg bike", model.bikeKg), preview.bikeSource, preview.weightHelp,
                   manual: String(format: "%.2f kg · manual", model.bikeKg))
            Divider()
            metric("Drag area · CdA", String(format: "%.4f m²", preview.stillAirCdA),
                   model.windbreak.diameter > 0 ? "With canopy" : model.position.rawValue,
                   preview.dragSource, preview.dragHelp, manual: model.windbreak.diameter > 0 ? "Manual + canopy" : "Manual")
            Divider()
            metric("Rolling · Crr", String(format: "%.4f", model.crr),
                   model.surface.rawValue.capitalized, preview.rollingSource, preview.rollingHelp)
            Button { details.toggle() } label: {
                Image(systemName: "info.circle").font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Paint.dim).frame(width: 26, height: 36).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("How the next ride is calculated")
                .help("See weight, drag and rolling resistance for this setup in calm air.")
                .popover(isPresented: $details) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Next ride · solo in calm air").font(.headline)
                        Text(preview.weightHelp)
                        Text(preview.dragHelp)
                        Text(preview.rollingHelp)
                    }.font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                        .padding(18).frame(width: 330)
                }
        }.padding(.horizontal, 12).padding(.vertical, 9).frame(height: 76).tile()
    }

    private func metric(_ label: String, _ value: String, _ detail: String,
                        _ source: RideSetupPreview.ValueSource, _ help: String, manual: String = "Manual") -> some View {
        let caption = switch source {
        case .estimated: detail
        case .manual: manual
        case .minimum: source.rawValue
        }
        return VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(Paint.dim)
            Text(value).digits(19).foregroundStyle(Paint.mint)
            Text(caption)
                .font(.system(size: 11, weight: .medium)).foregroundStyle(source == .estimated ? Paint.dim : Paint.gold)
        }.lineLimit(1).minimumScaleFactor(0.82).frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle()).help(help)
            .accessibilityElement(children: .combine).accessibilityHint(help)
    }
}
