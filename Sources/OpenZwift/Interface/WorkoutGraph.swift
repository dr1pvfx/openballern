import SwiftUI

struct WorkoutGraph: View {
    enum Scale: String, CaseIterable {
        case minute = "1m", five = "5m", all = "All"

        var help: String {
            switch self {
            case .minute: return "Show the last minute of power"
            case .five: return "Show the last five minutes of power"
            case .all: return "Show the entire workout"
            }
        }
    }

    let ride: Ride
    let scale: Scale

    var body: some View {
        let current = ride.current.map(ride.intervalPowerLabel) ?? "–"
        let target = ride.mode == .ramp ? current : "\(current) at \(ride.rider.ftp) W FTP"
        return Canvas { context, size in
            let timeline = Timeline(ride: ride, scale: scale, columns: Int(size.width - 40))
            timeline.draw(in: &context, size: size)
        }
        .accessibilityLabel("Workout power. White line shows actual power, colored blocks show targets.")
        .accessibilityValue("\(ride.watts) watts. Target \(target).")
        .help("Target \(target). White shows measured power, colors show targets.")
    }

    private struct Timeline {
        struct Target {
            let from: Double
            var to: Double
            let watts: Int?
            let label: String?
        }

        let start, end, now, completion: Double
        let ftp: Int
        private var blocks = [Target]()
        private var trace = [(second: Double, watts: Int)]()
        private var ceiling: Int

        init(ride: Ride, scale: Scale, columns: Int) {
            let remaining = ride.blocks.dropFirst(ride.index).reduce(0) { $0 + $1.seconds }
            let finish = ride.elapsed + Double(remaining) - ride.blockElapsed
            let span = min(finish, scale == .minute ? 60 : (scale == .five ? 300 : finish))
            start = max(0, ride.elapsed - span)
            end = start + max(1, span)
            now = ride.elapsed
            completion = min(1, ride.elapsed / max(1, finish))
            ftp = ride.rider.ftp
            ceiling = max(50, ftp)

            // Recorded targets retain intensity changes and never reinsert skipped seconds.
            // At full scale keep the extremes of each pixel column, including short sprints.
            let points = ride.points
            let first = min(points.count, Int(start))
            let stride = max(1, (points.count - first) / max(1, columns))
            for lower in Swift.stride(from: first, to: points.count, by: stride) {
                let upper = min(points.count, lower + stride)
                var low = lower, high = lower
                for i in lower..<upper {
                    if points[i].watts < points[low].watts { low = i }
                    if points[i].watts > points[high].watts { high = i }
                    if i == first || points[i].erg != points[i-1].erg {
                        let time = max(start, Double(points[i].second - 1))
                        if !blocks.isEmpty { blocks[blocks.count-1].to = time }
                        add(from: time, to: now, watts: points[i].erg)
                    }
                }
                let a = points[min(low, high)], b = points[max(low, high)]
                trace.append((Double(a.second), a.watts))
                if low != high { trace.append((Double(b.second), b.watts)) }
                ceiling = max(ceiling, points[high].watts)
            }
            trace.append((now, ride.watts))
            ceiling = max(ceiling, ride.watts)
            var cursor = now
            for (i, block) in ride.blocks.enumerated().dropFirst(ride.index) where cursor < end {
                let duration = Double(block.seconds) - (i == ride.index ? ride.blockElapsed : 0)
                let target = i == ride.index ? ride.target : (block.percent == 0 ? nil : block.watts(ftp: ftp, bias: ride.bias))
                add(from: cursor, to: min(end, cursor + duration), watts: target,
                    label: ride.intervalPowerLabel(block))
                cursor += duration
            }
            ceiling = ((ceiling + 49) / 50) * 50
        }

        private mutating func add(from: Double, to: Double, watts: Int?, label: String? = nil) {
            blocks.append(.init(from: from, to: to, watts: watts, label: label))
            ceiling = max(ceiling, watts ?? 0)
        }

        func draw(in context: inout GraphicsContext, size: CGSize) {
            let left = 37.0, right = size.width - 5, top = 6.0, base = size.height - 6
            func x(_ time: Double) -> Double { left + (time-start) / (end-start) * (right-left) }
            func y(_ watts: Int) -> Double { base - Double(watts) / Double(ceiling) * (base-top) }
            func horizontal(_ power: Int, _ from: Double, _ to: Double) -> Path {
                Path { p in
                    p.move(to: CGPoint(x: from, y: y(power)))
                    p.addLine(to: CGPoint(x: to, y: y(power)))
                }
            }

            for tick in [0, ceiling / 2, ceiling] {
                let text = Text(tick == ceiling ? "\(tick)W" : "\(tick)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundColor(Paint.dim)
                context.draw(text, at: CGPoint(x: left - 6, y: y(tick)), anchor: .trailing)
                context.stroke(horizontal(tick, left, right), with: .color(Paint.line), lineWidth: 0.75)
            }
            var labels = [(text: String, point: CGPoint)]()
            for b in blocks {
                let x0 = x(b.from), x1 = x(b.to)
                let target = b.watts ?? ftp
                let color = b.watts == nil ? Paint.dim : Paint.zones[Paint.zone(Double(target) / Double(ftp))]
                let width = max(0.7, x1 - x0 - (x1 - x0 > 4 ? 1.5 : 0))
                let bar = CGRect(x: x0, y: y(target), width: width, height: base-y(target))
                let alpha = b.watts == nil ? 0.14 : (b.to <= now ? 0.36 : 0.75)
                context.fill(Path(roundedRect: bar, cornerRadius: min(2, width/2)),
                             with: .linearGradient(.init(colors: [color.opacity(alpha), color.opacity(alpha * 0.40)]),
                                                  startPoint: .init(x: x0, y: bar.minY), endPoint: .init(x: x0, y: base)))
                if b.watts != nil {
                    context.stroke(horizontal(target, x0, x0+width), with: .color(color), lineWidth: 1.6)
                    // Label only the unrecorded portion. Leave the measured
                    // trace and narrow sprint bars unobstructed.
                    if let label = b.label, width >= 50, bar.height >= 14 {
                        let text = width >= 103 || !label.contains("%") ? label : String(label.prefix(while: { $0 != " " }))
                        labels.append((text, CGPoint(x: bar.midX, y: bar.maxY - min(13, bar.height / 2))))
                    }
                } else if width > 45 {
                    context.draw(Text("OPEN").font(.system(size: 10, weight: .bold)).foregroundColor(Paint.dim),
                                 at: CGPoint(x: bar.midX, y: bar.midY))
                }
            }
            if ftp < ceiling - 15 {
                context.stroke(horizontal(ftp, left, right), with: .color(.white.opacity(0.32)),
                               style: .init(lineWidth: 1, dash: [4, 4]))
            }
            for label in labels {
                let text = Text(label.text).font(.system(size: 11, weight: .bold, design: .rounded)).foregroundColor(.white)
                var layer = context
                layer.addFilter(.shadow(color: .black.opacity(0.9), radius: 1.5, y: 1))
                layer.draw(text, at: label.point)
            }

            let here = x(now)
            context.fill(Path(CGRect(x: here-0.8, y: 1, width: 1.6, height: base)),
                         with: .color(.white.opacity(0.78)))
            var line = Path()
            for (i, point) in trace.enumerated() {
                let p = CGPoint(x: x(point.second), y: y(point.watts))
                if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
            }
            context.stroke(line, with: .color(Paint.ink.opacity(0.83)),
                           style: .init(lineWidth: 3.8, lineCap: .round, lineJoin: .round))
            context.stroke(line, with: .color(.white),
                           style: .init(lineWidth: 1.9, lineCap: .round, lineJoin: .round))
            let dot = CGRect(x: here-3.8, y: y(trace.last?.watts ?? 0)-3.8, width: 7.6, height: 7.6)
            context.fill(Path(ellipseIn: dot), with: .color(.white))
            context.stroke(Path(ellipseIn: dot), with: .color(Paint.ink), lineWidth: 1.5)
            let baseLine = CGRect(x: left, y: base+3, width: right-left, height: 2)
            context.fill(Path(baseLine), with: .color(Paint.line))
            context.fill(Path(CGRect(x: left, y: base+3, width: (right-left)*completion, height: 2)), with: .color(Paint.orange))
        }
    }
}

struct CompletedWorkoutPanel: View {
    let stats: WorkoutStats

    var body: some View {
        VStack(spacing: 7) {
            HStack {
                Label("Workout complete", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 15, weight: .bold)).foregroundStyle(Paint.mint)
                Spacer()
                Text("FREE RIDE").captionStyle()
            }
            HStack(spacing: 6) {
                metric("TIME", durationText(stats.duration))
                metric("DISTANCE", String(format: "%.2f km", stats.distance / 1000))
                metric("AVG POWER", "\(stats.average) W")
                metric("PEAK POWER", "\(stats.peak) W")
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(label).captionStyle()
            Text(value).digits(17)
        }
        .lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity)
    }
}
