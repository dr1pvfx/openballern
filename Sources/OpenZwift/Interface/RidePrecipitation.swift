import SwiftUI

/// Camera-relative precipitation for either Real Life renderer. Each drop
/// has its own short flight, so turning after an hour of riding only changes
/// the drift within that flight. No particle history survives a dry spell.
struct PrecipitationField {
    let intensity: Double
    let snow: Bool
    let drift, approach: Double

    init?(ride: Ride, sideView: Bool) {
        guard ride.world.track != nil, let weather = ride.weather,
              weather.precipitationIntensity > 0 else { return nil }
        intensity = weather.precipitationIntensity
        snow = weather.snow
        let wind = weather.components(heading:ride.heading)
        let relative = ride.speed + wind.head
        drift = max(-1, min(1, -(sideView ? relative : wind.cross) / 16))
        approach = max(-1, min(1, (sideView ? -wind.cross : relative) / 22))
    }

    func count(in size: CGSize) -> Int {
        let area = size.width * size.height / (1280 * 720)
        return Int(min(720, (70 + 420 * intensity) * min(2, max(0.5, area))))
    }

    struct Drop {
        let start, end: CGPoint
    }

    /// The three planes each draw in one batch. Coordinates wrap beyond
    /// the viewport, with longer, brighter streaks close to the camera.
    func drop(_ index: Int, at time: Double, in size: CGSize) -> Drop {
        var random = LandscapeRandom(index + 197)
        let plane = Double(index % 3)
        let depth = 0.56 + plane * 0.44
        let x = Double(random.next())
        let speed = (0.8 + Double(random.next()) * 0.4) * depth * (snow ? 0.115 : 1.12)
        let age = time * speed + Double(random.next())
        let phase = age - floor(age)
        let width = size.width + 96, height = size.height + 96
        let slope = drift * 0.81 + approach * (x - 0.5) * 0.84 + (Double(random.next()) - 0.5) * 0.06
        let sway = snow ? 12 * sin(phase * 9 + x * 35) : 0
        let offset = x * width + (phase - 0.5) * height * slope + sway
        let start = CGPoint(x:offset - floor(offset/width) * width - 48, y:phase * height - 48)
        let streak = snow ? 0.7 : min(34, speed * height * 0.016)
        return Drop(start:start, end:CGPoint(x:start.x + streak * slope, y:start.y + streak))
    }

    func draw(_ context: inout GraphicsContext, size: CGSize, time: Double) {
        let count = count(in:size)
        for layer in 0..<3 {
            var path = Path()
            for index in stride(from:layer, to:count, by:3) {
                let particle = drop(index,at:time,in:size)
                path.move(to:particle.start)
                path.addLine(to:particle.end)
            }
            let depth = Double(layer)
            let width = snow ? 1.6 + depth : 0.82 + 0.35 * depth
            let opacity = snow ? 0.45 + depth * 0.16 : 0.20 + depth * 0.12
            // A cool edge keeps the rain visible against a bright sky.
            if !snow && layer == 2 {
                context.stroke(path, with:.color(.indigo.opacity(0.11)), lineWidth:width + 1.4)
            }
            context.stroke(path, with:.color(.white.opacity(opacity)),
                           style:StrokeStyle(lineWidth:width, lineCap:.round))
        }
    }
}

extension Game {
    var visiblePrecipitation: PrecipitationField? {
        guard active, !desktopActive, liveEarth, ride.roam?.ready != false else { return nil }
        return PrecipitationField(ride:ride, sideView:graphicsMode == .game && camera == 4)
    }
}

/// Keep animation local to this non-interactive canvas. The stats HUD
/// publishes much more slowly and should not be redrawn for every drop.
struct RidePrecipitation: View {
    let field: PrecipitationField

    var body: some View {
        TimelineView(.animation(minimumInterval:1.0/30)) { tick in
            Canvas { context,size in
                field.draw(&context, size:size, time:tick.date.timeIntervalSinceReferenceDate)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
