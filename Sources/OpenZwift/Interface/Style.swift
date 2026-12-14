import SwiftUI

enum Paint {
    static let ink = Color(red: 0.045, green: 0.085, blue: 0.15)
    static let panel = Color(red: 0.075, green: 0.135, blue: 0.22)
    static let orange = Color(red: 1, green: 0.375, blue: 0.14)
    static let mint = Color(red: 0.22, green: 0.91, blue: 0.81)
    static let pink = Color(red: 1, green: 0.35, blue: 0.47)
    static let dim = Color(red: 0.70, green: 0.78, blue: 0.87)
    static let line = Color.white.opacity(0.13)
    static let zones: [Color] = [.gray, .cyan, mint, .yellow, orange, .pink, .purple]
    static func zone(_ fraction: Double) -> Int {
        [0.55, 0.75, 0.90, 1.05, 1.20, 1.50].firstIndex(where: { fraction < $0 }) ?? 6
    }
}

extension View {
    func glass(_ radius: CGFloat = 18) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(
            shape.fill(LinearGradient(colors: [Paint.panel.opacity(0.96), Paint.ink.opacity(0.94)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(shape.strokeBorder(.white.opacity(0.17), lineWidth: 1))
                .shadow(color: .black.opacity(0.19), radius: 11, y: 5)
        )
    }

    func tile(_ selected: Bool = false) -> some View {
        background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(selected ? Paint.orange.opacity(0.14) : Color.white.opacity(0.055)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(selected ? Paint.orange.opacity(0.9) : Paint.line, lineWidth: selected ? 1.5 : 1))
    }

    func captionStyle(_ color: Color = Paint.dim) -> some View {
        font(.system(size: 11, weight: .heavy)).tracking(1).foregroundStyle(color)
    }
    func digits(_ size: Double) -> some View {
        font(.system(size: size, weight: .bold, design: .rounded)).monospacedDigit()
    }
    func fieldStyle() -> some View {
        textFieldStyle(.plain).padding(.horizontal, 12).frame(height: 37)
            .background(Paint.ink.opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Paint.line))
    }
}

struct Press: ButtonStyle {
    var accent = false
    var small = false
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: small ? 13 : 15, weight: .bold))
            .padding(.horizontal, small ? 12 : 17)
            .frame(height: small ? 33 : 44)
            .foregroundStyle(.white)
            .background(accent ? Paint.orange : Color.white.opacity(hovered ? 0.18 : 0.09),
                        in: RoundedRectangle(cornerRadius: small ? 9 : 12, style: .continuous))
            .brightness(hovered && accent ? 0.075 : 0)
            .opacity(isEnabled ? 1 : 0.38)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .contentShape(Rectangle()).onHover { hovered = $0 }
    }
}

struct IconButton: View {
    let icon: String
    let label: String
    var size: CGFloat = 44
    var color = Color.white
    var action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.41, weight: .semibold)).foregroundStyle(color)
                .frame(width: size, height: size)
                .background(.white.opacity(hovered ? 0.18 : 0.055), in: RoundedRectangle(cornerRadius: 11))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }.help(label).accessibilityLabel(label)
    }
}

struct Brand: View {
    var body: some View {
        HStack(spacing: 7) {
            Canvas { context, size in
                context.withCGContext { BallernMark.draw(in:$0, side:size.width) }
            }.frame(width: 30, height: 30)
            Text(AppIdentity.name).font(.system(size: 19, weight: .black, design: .rounded).italic()).tracking(-0.4)
        }
    }
}

struct BlockGraph: View {
    let blocks: [Interval]
    let ftp: Int
    var index: Int? = nil
    var blockElapsed = 0.0

    var body: some View {
        Canvas { context, size in
            let duration = max(1, blocks.reduce(0) { $0 + $1.seconds })
            let peak = Double(max(ftp, blocks.map { $0.watts(ftp: ftp) }.max() ?? 1))
            var x = 0.0
            let y = size.height - 2
            let ftpY = y * (1 - Double(ftp) / peak) + 1
            var line = Path()
            line.move(to: .init(x: 0, y: ftpY))
            line.addLine(to: .init(x: size.width, y: ftpY))
            context.stroke(line, with: .color(.white.opacity(0.4)), style: .init(lineWidth: 1, dash: [4, 3]))
            for (i, block) in blocks.enumerated() {
                let w = size.width * Double(block.seconds) / Double(duration)
                let power = block.percent == 0 ? Double(ftp) : Double(block.watts(ftp: ftp))
                let h = y * power / peak
                let color = Paint.zones[Paint.zone(power / Double(ftp))]
                let bar = CGRect(x: x, y: size.height - h, width: max(1, w - 2), height: h)
                context.fill(Path(roundedRect: bar, cornerRadius: 2), with: .color(color.opacity(i < (index ?? 0) ? 0.28 : 0.9)))
                if i == index {
                    let tip = x + w * blockElapsed / max(1, Double(block.seconds))
                    context.fill(Path(CGRect(x: tip, y: 0, width: 2, height: size.height)), with: .color(.white))
                }
                x += w
            }
        }
    }
}

extension View {
    /// Allow room for the wide route and trainer editors on iPad.
    @ViewBuilder
    func rideSheet<Item: Identifiable, Content: View>(
        item: Binding<Item?>, onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        #if os(iOS)
        fullScreenCover(item: item, onDismiss: onDismiss) { value in
            ZStack {
                Paint.ink.ignoresSafeArea()
                ScrollView([.horizontal, .vertical]) {
                    content(value)
                }.scrollBounceBehavior(.basedOnSize)
                    .defaultScrollAnchor(.center)
            }.preferredColorScheme(.dark)
        }
        #else
        sheet(item: item, onDismiss: onDismiss, content: content)
        #endif
    }
}
