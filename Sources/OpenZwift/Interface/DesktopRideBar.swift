import SwiftUI

/// The only mouse-active part of the overlay. Keep the buttons in the same
/// place as the ride changes between gears, an ERG target and intervals.
struct DesktopRideBar: View {
    @ObservedObject var game: Game
    let back: () -> Void
    private var ride: Ride { game.ride }
    private static let size = CGSize(width: 390, height: 48)
    static let inset: CGFloat = 18

    // AppKit coordinates, relative to the usable display (excluding the Dock
    // and menu bar). Keep the controls large enough to hit at small HUD scales.
    static func frame(in bounds: CGRect, preferences: DesktopPreferences) -> CGRect {
        let split = !preferences.items.isDisjoint(with: DesktopItem.secondary + [.terrain, .workout, .mission])
        let scale = min(max(0.85, preferences.scale), max(1, bounds.width - 2 * inset) / (split ? 820 : size.width),
                        max(1, bounds.height - 2 * inset) / (535 + size.height + 8))
        let width = (size.width * scale).rounded(), height = (size.height * scale).rounded()
        let corner = preferences.corner
        return CGRect(x: corner.left ? bounds.minX + inset : bounds.maxX - inset - width,
                      y: corner.top ? bounds.maxY - inset - height : bounds.minY + inset,
                      width: width, height: height)
    }

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 7) {
                if game.result == nil && !game.preview {
                    drive
                    Divider().frame(height: 22)
                    IconButton(icon: game.paused ? "play.fill" : "pause.fill",
                               label: game.paused ? "Resume" : "Pause", size: 32,
                               color: game.paused ? Paint.gold : .white) { game.pause() }
                } else {
                    Text(game.result == nil ? "Desktop HUD" : "Ride finished").font(.headline)
                    Spacer()
                }
                Button(action: back) {
                    Label(game.result == nil ? "Back" : "Show results", systemImage: "macwindow")
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(Paint.mint)
                        .padding(.horizontal, 9).frame(height: 32)
                        .background(Paint.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .help(game.result == nil ? "Back to openballern" : "Show ride results")
            }
            .padding(.horizontal, 8)
            .frame(width: Self.size.width, height: Self.size.height)
            .lineLimit(1).foregroundStyle(.white).glass(13)
            .scaleEffect(x: proxy.size.width / Self.size.width, y: proxy.size.height / Self.size.height,
                         anchor: .topLeading)
        }.environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var drive: some View {
        if ride.mode == .free {
            FreeERGSwitch(game: game, showsKey: false)
        } else {
            Text(ride.target == nil ? "Shifting" : ride.mode.isTest ? "Fixed target" : "Intensity")
                .font(.system(size: 13, weight: .bold)).foregroundStyle(Paint.dim)
                .frame(width: 100)
        }
        let fixed = ride.mode.isTest && ride.target != nil
        HStack(spacing: 4) {
            if !fixed { adjust(-1) }
            VStack(spacing: 0) {
                if let target = ride.target {
                    Text("\(target) W").digits(16)
                    if let ftp = ride.freeERGFTPLabel {
                        Text(ftp).digits(11).foregroundStyle(Paint.mint)
                    } else if ride.mode == .workout {
                        Text("\(100 + ride.bias)%").digits(11).foregroundStyle(Paint.mint)
                    }
                } else {
                    Text("Gear \(ride.gear)").digits(15).foregroundStyle(Paint.gold)
                }
            }.minimumScaleFactor(0.8).frame(maxWidth: .infinity)
            if !fixed { adjust(1) }
        }
    }

    private func adjust(_ direction: Int) -> some View {
        let up = direction > 0
        let change = ride.target == nil ? "gear" : ride.mode == .free ? "target by 5 W" : "intensity by 5%"
        return IconButton(icon: up ? "plus" : "minus", label: (up ? "Raise " : "Lower ") + change, size: 32) {
            game.shift(direction)
        }.disabled(!game.active || (ride.freeERGEnabled && !game.canToggleFreeERG))
    }
}
