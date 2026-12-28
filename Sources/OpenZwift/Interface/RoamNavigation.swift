import SwiftUI

struct RoamCompass: View {
    let degrees: Double
    let size: CGFloat

    static func label(_ degrees: Double) -> String {
        guard degrees.isFinite else { return "–" }
        let angle = (Int(degrees.remainder(dividingBy: 360).rounded()) + 360) % 360
        let direction = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"][((angle + 22) / 45) % 8]
        return direction + "  " + String(format: "%03d°", angle)
    }

    var body: some View {
        ZStack {
            Circle().fill(Paint.ink).overlay(Circle().strokeBorder(Paint.line, lineWidth: 1.5))
            ForEach(1..<8) { tick in
                Capsule().fill(Paint.dim.opacity(0.7)).frame(width: 1.5, height: 4)
                    .offset(y: 4 - size/2).rotationEffect(.degrees(Double(tick) * 45))
            }
            Text("N").font(.system(size: 9, weight: .heavy)).offset(y: 7 - size/2)
            Image(systemName: "location.north.fill").font(.system(size: size * 0.41))
                .foregroundStyle(Paint.orange).rotationEffect(.degrees(degrees))
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct RoamSteeringHUD: View {
    @ObservedObject var game: Game
    let roam: RoamState

    private var heading: Double { roam.pose.bearing * 180 / .pi }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                RoamCompass(degrees: heading, size: 50)
                VStack(alignment: .leading, spacing: 3) {
                    Text("FREE ROAM").captionStyle(Paint.mint)
                    Text(RoamCompass.label(heading)).digits(18)
                }
                Spacer(minLength: 0)
                Text(String(format: "%+.1f%%", roam.pose.grade)).digits(16)
                    .foregroundStyle(roam.pose.grade < 0 ? Paint.mint : .white)
            }
            if roam.status == "Free roam", let p = game.ride.location {
                Text(String(format: "%.5f°, %.5f°", p.latitude, p.longitude)).digits(13)
            } else {
                Text(roam.status).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            HStack(spacing: 6) {
                Image(systemName: "arrow.left")
                GeometryReader { proxy in
                    let center = proxy.size.width * 0.5
                    let steer = min(1, max(-1, roam.steer))
                    ZStack {
                        Capsule().fill(Paint.line).frame(height: 4)
                        Rectangle().fill(Paint.dim).frame(width: 1, height: 14)
                        Circle().fill(Paint.orange).frame(width: 11, height: 11)
                            .offset(x: (center - 6) * steer)
                    }.frame(height: 16)
                }.frame(height: 16)
                Image(systemName: "arrow.right")
                Text(String(format: "Brake %.0f%%", 100 * roam.brake))
                    .digits(12).foregroundStyle(roam.brake > 0 ? Paint.orange : Paint.dim)
                    .frame(width: 76, alignment: .trailing)
            }.font(.system(size: 11, weight: .bold))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(String(format: "Steering %+.0f%%, braking %.0f%%", 100 * roam.steer, 100 * roam.brake))
            Text(instructions).foregroundStyle(Paint.dim).font(.system(size: 12, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.85)
        }.padding(14).frame(width: 262).ridePanel()
    }

    private var instructions: String {
        if game.preview { return "Open Ride menu to start steering." }
        if !game.canSteer { return "Steering paused" }
        #if os(macOS)
        if game.roamControls.clickSteering { return "Click − / + steers   ·   X brakes   ·   ↑ ↓ shift" }
        if game.roamControls.controllerName != nil { return "Stick or D-pad steers  ·  Trigger brakes" }
        return "← → or A / D steer   ·   X brakes   ·   ↑ ↓ shift"
        #else
        return "Hold ← or → to steer  ·  Hold the hand to brake"
        #endif
    }
}
