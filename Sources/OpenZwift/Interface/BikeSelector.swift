import SwiftUI

struct BikeSelector: View {
    @Binding var draft: RiderKit
    let level: Int
    let distance: Double

    @State private var hovered: CatalogueBike?
    @State private var lastReward = CatalogueBike.ballern67

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                mode("Catalogue", icon: "trophy", selected: draft.catalogueBike != nil) {
                    if draft.catalogueBike == nil { draft.select(lastReward) }
                }
                mode("Custom build", icon: "wrench.and.screwdriver", selected: draft.catalogueBike == nil) {
                    if let reward = draft.catalogueBike {
                        lastReward = reward
                        draft.select(.huso)
                    }
                }
            }
            if let reward = draft.catalogueBike {
                summary(reward)
                bikes
            } else {
                customFrame
            }
        }.padding(.vertical, 8)
    }

    private func mode(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(selected ? .white : Paint.dim)
                .frame(maxWidth: .infinity).frame(height: 34).tile(selected)
        }.buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func summary(_ reward: CatalogueBike) -> some View {
        let physics = BikePhysics(kit: draft)
        let remaining = max(0, Progression.distanceRequired(for: reward.level) - distance)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(reward.name).font(.system(size: 18, weight: .heavy, design: .rounded))
                Text(reward.spec.detail).font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim)
                HStack(spacing: 10) {
                    Text(String(format: "%.1f kg", physics.mass))
                    if reward.level > level {
                        Label("\(Int((remaining / 1000).rounded(.up)).formatted()) km to unlock", systemImage: "lock")
                            .foregroundStyle(Paint.gold)
                    } else {
                        Label("Unlocked", systemImage: "checkmark.circle").foregroundStyle(Paint.mint)
                    }
                }.font(.system(size: 11, weight: .semibold))
            }.lineLimit(1).minimumScaleFactor(0.82)
            Spacer(minLength: 0)
            Button("Restore stock") { draft.select(reward) }
                .buttonStyle(Press(small: true)).disabled(draft.stockBike)
        }.padding(9).tile()
    }

    private var bikes: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2), spacing: 5) {
                    ForEach(CatalogueBike.allCases) { bike in
                        let selected = draft.catalogueBike == bike
                        let locked = bike.level > level
                        Button {
                            if !selected { draft.select(bike) }
                        } label: {
                            HStack(spacing: 8) {
                                Circle().fill(RiderKit.color(bike.spec.paint))
                                    .overlay(Circle().trim(from: 0.64, to: 0.86)
                                        .stroke(RiderKit.color(bike.spec.accent), lineWidth: 3))
                                    .overlay(Circle().strokeBorder(.white.opacity(0.26)))
                                    .frame(width: 19, height: 19)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(bike.name).font(.system(size: 12, weight: .semibold))
                                        .lineLimit(1).minimumScaleFactor(0.75)
                                    Label("Level \(bike.level)", systemImage: locked ? "lock.fill" : "checkmark")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(locked ? Paint.gold : Paint.dim)
                                }
                            }.foregroundStyle(selected ? .white : Paint.dim)
                                .padding(.horizontal, 8)
                                .frame(maxWidth: .infinity, alignment: .leading).frame(height: 43)
                                .tile(selected).contentShape(Rectangle())
                                .brightness(hovered == bike ? 0.08 : 0)
                        }
                        .buttonStyle(.plain)
                        .onHover { hovered = $0 ? bike : nil }
                        .help(bike.spec.detail)
                        .accessibilityLabel(bike.name)
                        .accessibilityValue(locked ? "Requires level \(bike.level)" : "Unlocked at level \(bike.level)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .id(bike.id)
                    }
                }
            }.scrollBounceBehavior(.basedOnSize)
                .onAppear {
                    if let bike = draft.catalogueBike { proxy.scrollTo(bike.id) }
                }
        }
    }

    private var customFrame: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("All parts available from level 1").font(.headline).foregroundStyle(Paint.mint)
            Text("Choose a frame, then build it in Wheels, Drive, Cockpit and Gear. Your rides still earn catalogue rewards.")
                .font(.system(size: 12)).foregroundStyle(Paint.dim).fixedSize(horizontal: false, vertical: true)
            Picker("Frame shape", selection: Binding(get: { draft.model }, set: { draft.select($0) })) {
                ForEach(ClubBike.allCases) { model in Text(model.builderName).tag(model) }
            }
            Button("Restore stock") { draft.select(draft.model) }
                .buttonStyle(Press(small: true)).disabled(draft.stockBike)
        }.padding(13).frame(maxWidth: .infinity, alignment: .leading).tile()
    }
}
