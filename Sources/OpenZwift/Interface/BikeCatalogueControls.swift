import SwiftUI

struct BikeCatalogueControls: View {
    @Binding var kit: RiderKit
    let level: Int
    let model: SpeedModel?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            accessory(.aeroSocks, key: "aeroSocks", icon: "wind")
            accessory(.aeroBra, key: "aeroBra", icon: "wind")
            Divider()
            HStack {
                Label(BikeCatalogue.Extra.windbreak.name, systemImage: "parachute")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                requirement(.windbreak)
            }
            Picker("Canopy diameter", selection: Binding(
                get: { kit.windbreak.diameter },
                set: { set("windbreakDiameter", to: $0 == 0 ? "" : String($0)) }
            )) {
                ForEach(Windbreak.diameters, id: \.self) { cm in
                    Text(cm == 0 ? "Off" : "\(cm) cm").tag(cm)
                }
            }
            .help("A larger canopy adds more drag. It collapses when a tailwind overtakes you.")
            if let model, model.windbreak.diameter > 0 {
                let extra = model.load(grade: 0).windbreakWatts(at: 35.0 / 3.6)
                Text(String(format: "Adds %.0f W of drag at 35 km/h in calm air", extra))
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Paint.gold)
            }
            Text("The drag area includes the open canopy in calm air. Its pull changes with your speed and the wind.")
                .font(.system(size: 12)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
        }.padding(13).tile()
    }

    private func accessory(_ extra: BikeCatalogue.Extra, key: String, icon: String) -> some View {
        HStack {
            Toggle(isOn: Binding(get: { kit.wears(extra) }, set: { set(key, to: $0 ? "Equipped" : "") })) {
                Label(extra.name, systemImage: icon).font(.system(size: 13, weight: .semibold))
            }.toggleStyle(.switch).controlSize(.small)
            .help("Reduces estimated drag area. A manual CdA already includes your kit.")
            Spacer()
            requirement(extra)
        }
    }

    @ViewBuilder private func requirement(_ extra: BikeCatalogue.Extra) -> some View {
        if kit.catalogueBike != nil && level < extra.level {
            Label("Level \(extra.level)", systemImage: "lock").font(.caption).foregroundStyle(Paint.gold)
        }
    }

    private func set(_ key: String, to value: String) {
        if let revised = try? DesignCatalog.applying([key: value], to: kit) { kit = revised }
    }
}
