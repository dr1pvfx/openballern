import SwiftUI

struct BikeSelector: View {
    @Binding var draft: RiderKit
    let level: Int
    let distance: Double

    @State private var hovered: String?
    @State private var lastReward = CatalogueBike.ballern67
    @State private var lastBonus = ClubBike.terraRace

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                mode("Catalogue", icon: "trophy", selected: draft.catalogueBike != nil) {
                    guard draft.catalogueBike == nil else { return }
                    rememberSelection()
                    draft.select(lastReward)
                }
                mode("Bonus Bikes", icon: "gift", selected: draft.bonusBike != nil) {
                    guard draft.bonusBike == nil else { return }
                    rememberSelection()
                    draft.select(lastBonus, bonus: true)
                }
                mode("Custom build", icon: "wrench.and.screwdriver", selected: draft.catalogueBike == nil && draft.bonusBike == nil) {
                    guard draft.catalogueBike != nil || draft.bonusBike != nil else { return }
                    rememberSelection()
                    draft.select(.huso)
                }
            }
            if let reward = draft.catalogueBike {
                summary(detail: reward.spec.detail, requiredLevel: reward.level)
                bikeGrid(selectedID: reward.id) {
                    ForEach(CatalogueBike.allCases) { bike in
                        bikeCard(id: bike.id, name: bike.name, detail: "Level \(bike.level)", help: bike.spec.detail,
                                 paint: bike.spec.paint, accent: bike.spec.accent, selected: reward == bike,
                                 lock: bike.level > level) {
                            if reward != bike { draft.select(bike) }
                        }
                    }
                }
            } else if let bonus = draft.bonusBike {
                summary(detail: bonus.detail)
                Text("Original RSVE club builds · Available from level 1")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim)
                bikeGrid(selectedID: bonus.id) {
                    ForEach(ClubBike.allCases) { bike in
                        bikeCard(id: bike.id, name: bike.name, detail: bike.detail, help: bike.detail,
                                 paint: bike.paint, selected: bonus == bike) {
                            if bonus != bike { draft.select(bike, bonus: true) }
                        }
                    }
                }
            } else {
                customFrame
            }
        }.padding(.vertical, 8)
    }

    private func rememberSelection() {
        if let reward = draft.catalogueBike { lastReward = reward }
        if let bonus = draft.bonusBike { lastBonus = bonus }
    }

    private func mode(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 13, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.85)
                .foregroundStyle(selected ? .white : Paint.dim)
                .frame(maxWidth: .infinity).frame(height: 34).tile(selected)
        }.buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func summary(detail: String, requiredLevel: Int? = nil) -> some View {
        let physics = BikePhysics(kit: draft)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(draft.bikeName).font(.system(size: 18, weight: .heavy, design: .rounded))
                Text(detail).font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim)
                HStack(spacing: 10) {
                    Text(String(format: "%.2f kg build", physics.mass))
                        .help("Estimated loaded bike before manual calibration. System weight includes your rider and any weight override.")
                    if let requiredLevel {
                        if requiredLevel > level {
                            let remaining = max(0, Progression.distanceRequired(for: requiredLevel) - distance)
                            Label("\(Int((remaining / 1000).rounded(.up)).formatted()) km to unlock", systemImage: "lock")
                                .foregroundStyle(Paint.gold)
                        } else {
                            Label("Unlocked", systemImage: "checkmark.circle").foregroundStyle(Paint.mint)
                        }
                    }
                }.font(.system(size: 11, weight: .semibold))
            }.lineLimit(1).minimumScaleFactor(0.82)
            Spacer(minLength: 0)
            restoreStock
        }.padding(9).tile()
    }

    private func bikeGrid<Content: View>(selectedID: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2), spacing: 5) {
                    content()
                }
            }.scrollBounceBehavior(.basedOnSize)
                .onAppear { proxy.scrollTo(selectedID) }
        }
    }

    private func bikeCard(id: String, name: String, detail: String, help: String, paint: UInt32,
                          accent: UInt32? = nil, selected: Bool, lock: Bool? = nil,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle().fill(RiderKit.color(paint))
                    .overlay {
                        if let accent {
                            Circle().trim(from: 0.64, to: 0.86)
                                .stroke(RiderKit.color(accent), lineWidth: 3)
                        }
                    }
                    .overlay(Circle().strokeBorder(.white.opacity(0.26)))
                    .frame(width: 19, height: 19)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.system(size: 12, weight: .semibold))
                    Group {
                        if let lock {
                            Label(detail, systemImage: lock ? "lock.fill" : "checkmark")
                        } else {
                            Text(detail)
                        }
                    }.font(.system(size: 10, weight: .medium))
                        .foregroundStyle(lock == true ? Paint.gold : Paint.dim)
                }.lineLimit(1).minimumScaleFactor(0.75)
            }.foregroundStyle(selected ? .white : Paint.dim)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: 43)
                .tile(selected).contentShape(Rectangle())
                .brightness(hovered == id ? 0.08 : 0)
        }.buttonStyle(.plain)
            .onHover { hovered = $0 ? id : nil }
            .help(help)
            .accessibilityLabel(name)
            .accessibilityValue(lock.map { $0 ? "Requires \(detail.lowercased())" : "Unlocked at \(detail.lowercased())" } ?? detail)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .id(id)
    }

    private var restoreStock: some View {
        Button("Restore stock") { draft.restoreStockBike() }
            .buttonStyle(Press(small: true)).disabled(draft.stockBike)
            .help("Restore this bike’s original parts and finishes. Your rider measurements and speed settings stay the same.")
    }

    private var customFrame: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("All parts available from level 1").font(.headline).foregroundStyle(Paint.mint)
            Text("Choose a frame, then build it in Wheels, Drivetrain, Cockpit and Luggage & gear. Your rides still earn catalogue rewards.")
                .font(.system(size: 12)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
            Picker("Frame shape", selection: Binding(get: { draft.model }, set: { draft.select($0) })) {
                ForEach(ClubBike.allCases) { model in Text(model.builderName).tag(model) }
            }.help("The frame sets stock weight, wheels and drivetrain. Switching frames restores stock parts.")
            if let build = draft.measuredBuild {
                Label(build.summary, systemImage: "ruler")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Paint.mint)
                    .help("Measurements apply to this custom build. Reset Bike fit under Decals to use estimated values.")
            }
            restoreStock
        }.padding(13).frame(maxWidth: .infinity, alignment: .leading).tile()
    }
}
