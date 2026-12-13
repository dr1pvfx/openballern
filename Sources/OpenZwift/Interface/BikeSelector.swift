import SwiftUI

extension RiderKit {
    var stockBike: Bool { factoryPaint == true && bike == .road && customWheels == nil
        && !DesignCatalog.bikeFields.contains { designValue($0.key) != nil } }
}

struct BikeSelector: View {
    @Binding var draft: RiderKit

    @State private var hovered: ClubBike?

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(draft.model.name).font(.system(size: 17, weight: .heavy, design: .rounded))
                    Text(draft.model.detail).font(.system(size: 12, weight: .medium)).foregroundStyle(Paint.dim)
                }.lineLimit(1).minimumScaleFactor(0.82)
                Spacer(minLength: 0)
                Button("Restore stock") { draft.select(draft.model) }
                    .buttonStyle(Press(small:true)).disabled(draft.stockBike)
            }.frame(height: 39)
            bikes
            Text("Selecting a frame restores its stock parts and paint. Save a look to keep this build.")
                .font(.system(size:12)).foregroundStyle(Paint.dim).fixedSize(horizontal:false,vertical:true)
        }.padding(.vertical, 8)
    }

    private var bikes: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2), spacing: 5) {
                    ForEach(Array(ClubBike.allCases.enumerated()), id: \.element.id) { index, bike in
                        let selected = draft.model == bike
                        Button {
                            if !selected { draft.select(bike) }
                        } label: {
                            HStack(spacing: 7) {
                                number(index + 1, paint: bike.paint)
                                Text(bike.name)
                                    .font(.system(size: 12.5, weight: selected ? .bold : .semibold))
                                    .lineLimit(1).minimumScaleFactor(0.8)
                                    .foregroundStyle(selected ? .white : Paint.dim)
                            }
                            .padding(.horizontal, 7)
                            .frame(maxWidth: .infinity, alignment: .leading).frame(height: 40)
                            .tile(selected).contentShape(Rectangle())
                            .brightness(hovered == bike ? 0.095 : 0)
                        }
                        .buttonStyle(.plain)
                        .onHover { inside in hovered = inside ? bike : nil }
                        .help(bike.detail)
                        .accessibilityLabel(bike.name).accessibilityValue(bike.detail)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .id(bike.id)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .onAppear { proxy.scrollTo(draft.model.id) }
            .onChange(of: draft.model) { _, model in proxy.scrollTo(model.id) }
        }
    }

    private func number(_ number: Int, paint: UInt32) -> some View {
        let r = paint >> 16, g = (paint >> 8) & 255, b = paint & 255
        let light = 299 * r + 587 * g + 114 * b > 125_000
        return Text(String(format: "%02d", number)).digits(10)
            .foregroundStyle(light ? Paint.ink : .white)
            .frame(width: 21, height: 21)
            .background(RiderKit.color(paint), in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.28)))
    }

}
