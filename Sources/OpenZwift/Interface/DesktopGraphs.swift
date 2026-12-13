import SwiftUI

/// Separate vertical scales share a single three-minute clock. Missing
/// measurements leave gaps. Zero watts and zero cadence remain real samples.
struct DesktopTraces: View {
    let ride: Ride
    let power: Bool
    let heart: Bool
    let cadence: Bool

    private enum Metric: CaseIterable {
        case power, heart, cadence
        var style: (icon: String, name: String, unit: String, color: Color) {
            switch self {
            case .power: return ("bolt.fill","Power","W",Paint.orange)
            case .heart: return ("heart.fill","Heart rate","bpm",Paint.pink)
            case .cadence: return ("metronome.fill","Cadence","rpm",Paint.mint)
            }
        }

        func value(_ point: RidePoint) -> Int? {
            switch self {
            case .power: return point.watts
            case .heart: return point.heart.flatMap { $0 > 0 ? $0 : nil }
            case .cadence: return point.cadence
            }
        }

        func current(_ ride: Ride) -> Int? {
            switch self {
            case .power: return ride.watts
            case .heart: return ride.heart.flatMap { $0 > 0 ? $0 : nil }
            case .cadence: return ride.rpm
            }
        }
    }

    private var selected: [Metric] {
        Metric.allCases.filter {
            switch $0 {
            case .power: return power
            case .heart: return heart
            case .cadence: return cadence
            }
        }
    }

    var body: some View {
        let lanes = selected
        GeometryReader { proxy in
            let row = (proxy.size.height - 15) / CGFloat(max(1, lanes.count))
            let size = min(25, row * 0.73)
            HStack(spacing: 8) {
                VStack(spacing: 0) {
                    ForEach(lanes, id: \.self) { metric in
                        let style = metric.style
                        let readings = ride.points.suffix(180).compactMap(metric.value)
                        let value = readings.isEmpty ? "–" :
                            String(Int((Double(readings.reduce(0, +)) / Double(readings.count)).rounded()))
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Image(systemName: style.icon).font(.system(size: 14, weight: .bold))
                                .frame(width: 17)
                            Text(value).digits(size).foregroundStyle(.white)
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Text(style.unit).digits(12)
                        }.frame(maxWidth: .infinity, minHeight: row, maxHeight: row, alignment: .leading)
                            .foregroundStyle(style.color)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Average \(style.name) \(value) \(style.unit)")
                    }
                    Text(ride.points.count < 180 ? "AVG SO FAR" : "3 MIN AVG")
                        .font(.system(size: 10, weight: .heavy)).tracking(0.7)
                        .foregroundStyle(Paint.dim).frame(height: 15)
                }.frame(width: size > 22 ? 110 : 98)
                Canvas { context, bounds in
                    guard !lanes.isEmpty else { return }
                    let left = 2.0, right = bounds.width - 4.0, base = bounds.height - 15
                    for i in 0...3 {
                        let x = left + (right-left)*Double(i)/3
                        let mark = Path { p in
                            p.move(to: .init(x: x, y: 1))
                            p.addLine(to: .init(x: x, y: base-2))
                        }
                        context.stroke(mark, with: .color(Paint.line), style: .init(lineWidth: 0.8, dash: [2,3]))
                        let label = Text(i == 3 ? "Now" : "−\(3-i)m")
                            .font(.system(size: 10, weight: .semibold)).foregroundColor(Paint.dim)
                        context.draw(label, at: .init(x: x, y: base+8),
                                     anchor: i == 0 ? .leading : (i == 3 ? .trailing : .center))
                    }
                    for (i,metric) in lanes.enumerated() {
                        let lane = CGRect(x: left, y: CGFloat(i)*row, width: right-left, height: row)
                        if i > 0 {
                            context.fill(Path(CGRect(x: left, y: lane.minY, width: lane.width, height: 0.6)),
                                         with: .color(Paint.line))
                        }
                        draw(metric, in: &context, rect: lane.insetBy(dx: 0, dy: 5))
                    }
                }
            }
        }.allowsHitTesting(false)
    }

    private func draw(_ metric: Metric, in context: inout GraphicsContext, rect: CGRect) {
        let end = ride.elapsed, start = end - 180
        let live = metric.current(ride)
        var values = ride.points.suffix(181).compactMap { point -> (Double, Double)? in
            let t = Double(point.second)
            guard t >= start, t < end, let value = metric.value(point) else { return nil }
            return (t, Double(value))
        }
        if let live { values.append((end,Double(live))) }
        guard !values.isEmpty else { return }

        let minimum = values.map(\.1).min() ?? 0
        let maximum = values.map(\.1).max() ?? 0
        let span = max(maximum-minimum, metric == .power ? 80 : 24)
        let lower = max(0, (minimum+maximum-span)*0.5)
        let color = metric.style.color
        var trace = Path()
        var last: (time: Double, point: CGPoint)?
        for (t, value) in values {
            let p = CGPoint(x: rect.minX + (t-start)*rect.width/180,
                            y: rect.maxY - (value-lower)*rect.height/span)
            if let last, t-last.time <= 1.00001 {
                trace.addLine(to: p)
            } else {
                trace.move(to: p)
                context.fill(Path(ellipseIn: .init(x: p.x-1, y: p.y-1, width: 2, height: 2)), with: .color(color))
            }
            last = (t,p)
        }
        context.stroke(trace, with: .color(color), style: .init(lineWidth: 2, lineCap: .round, lineJoin: .round))
        if let point = last?.point, live != nil {
            let dot = CGRect(x: point.x-3, y: point.y-3, width: 6, height: 6)
            context.fill(Path(ellipseIn: dot), with: .color(color))
            context.stroke(Path(ellipseIn: dot), with: .color(.white.opacity(0.8)), lineWidth: 1)
        }
    }
}

struct DesktopWorkoutGraph: View {
    let ride: Ride

    var body: some View {
        if let block = ride.current {
            let seconds = max(0, block.seconds - Int(floor(ride.blockElapsed + 1e-7)))
            let future = ride.blocks.dropFirst(ride.index+1)
            let left = future.reduce(seconds) { $0 + $1.seconds }
            VStack(spacing: 4) {
                HStack(spacing: 7) {
                    Text("\(ride.index + 1)/\(ride.blocks.count)").digits(12).foregroundStyle(Paint.dim)
                    Text(block.name).font(.system(size: 14, weight: .bold)).layoutPriority(-1)
                    Spacer(minLength: 0)
                    if ride.target != nil {
                        Text(ride.intervalPowerLabel(block)).digits(16).foregroundStyle(Paint.orange)
                    } else { Text("OPEN").captionStyle(Paint.orange) }
                    Text(durationText(seconds)).digits(17)
                }.frame(height: 21)
                WorkoutGraph(ride: ride, scale: .all)
                    .padding(.leading, max(ride.peak, ride.watts) > 950 ? 11 : 0)
                HStack(spacing: 5) {
                    if let next = future.first {
                        Text("NEXT").captionStyle()
                        Text(next.name).font(.system(size: 12, weight: .semibold)).layoutPriority(-1)
                        if next.percent > 0 {
                            Text(ride.intervalPowerLabel(next)).digits(12)
                                .foregroundStyle(Paint.orange)
                        } else { Text("Open").digits(12) }
                    } else { Text("FINAL INTERVAL").captionStyle() }
                    Spacer(minLength: 0)
                    Text("\(durationText(left)) left").digits(12).foregroundStyle(Paint.dim)
                }.frame(height: 15)
            }.foregroundStyle(.white).lineLimit(1).allowsHitTesting(false)
        }
    }
}
