import SwiftUI

/// The ride already records once per second. Use its clock so pauses, menu
/// visits and recovered rides all preserve the same history.
struct RideTrendData: Equatable {
    struct Sample: Equatable {
        let second, watts: Int
        let heart: Int?

        init(second: Int, watts: Int, heart: Int?) {
            self.second = second
            self.watts = max(0, watts)
            self.heart = heart.flatMap { $0 > 0 ? $0 : nil }
        }
    }

    let samples: [Sample]
    let ftp, span, powerCeiling, heartCeiling: Int
    let meanWatts: Int
    let meanHeart: Int?
    var end: Int { samples.last?.second ?? 0 }

    init(ride: Ride) {
        ftp = max(1, ride.rider.ftp)
        let second = ride.points.last?.second ?? 0
        // Start zoomed in so the first few efforts are legible.
        span = second <= 30 ? 30 : second <= 60 ? 60 : 180
        let start = second - span
        var recent = [Sample]()
        for point in ride.points.suffix(span) where point.second > start {
            recent.append(Sample(second: point.second, watts: point.watts, heart: point.heart))
        }
        if recent.isEmpty {
            recent.append(Sample(second: 0, watts: ride.watts, heart: ride.heart))
        }
        samples = recent
        let hearts = recent.compactMap(\.heart)
        meanHeart = hearts.isEmpty ? nil : (hearts.reduce(0,+) + hearts.count / 2) / hearts.count
        meanWatts = (recent.reduce(0) { $0 + $1.watts } + recent.count / 2) / recent.count
        let peak = max(ftp * 3 / 2, recent.map(\.watts).max() ?? 0)
        powerCeiling = ((peak + 49) / 50) * 50
        heartCeiling = max(200, hearts.max() ?? 0)
    }
}

struct RideTrends: View, Equatable {
    let data: RideTrendData

    init(ride: Ride) { data = RideTrendData(ride: ride) }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(data.end < 180 ? "AVG SO FAR" : "3 MIN AVG").captionStyle()
                reading("bolt.fill", String(data.meanWatts), "W", Paint.orange)
                reading("heart.fill", data.meanHeart.map(String.init) ?? "–", "bpm", Paint.pink)
            }.frame(width: 92, alignment: .leading)
            Rectangle().fill(Paint.line).frame(width: 1)
            Canvas { context, size in
                let plot = CGRect(x: 0, y: 3, width: size.width - 4, height: size.height - 20)
                guard plot.width > 0, plot.height > 0 else { return }
                let step = plot.width / CGFloat(data.span)
                let ftpY = plot.maxY - plot.height * CGFloat(data.ftp) / CGFloat(data.powerCeiling)
                for i in 0...3 {
                    let x = plot.width * CGFloat(i) / 3
                    let seconds = (3-i) * data.span / 3
                    let time = seconds == 0 ? "Now" : seconds % 60 == 0 ? "−\(seconds/60)m" : "−\(seconds)s"
                    context.fill(Path(CGRect(x:x, y:plot.minY, width:1, height:plot.height)), with:.color(Paint.line))
                    let label = Text(time).font(.system(size:10,weight:.semibold)).foregroundColor(Paint.dim)
                    context.draw(label, at:CGPoint(x:x,y:plot.maxY+11),
                                 anchor:i == 0 ? .leading : i == 3 ? .trailing : .center)
                }
                var bands = Array(repeating: Path(), count: Paint.zones.count)
                var pulse = Path()
                var previous: Int?
                var dots = Path()
                for sample in data.samples {
                    let right = plot.maxX - CGFloat(data.end - sample.second) * step
                    let height = max(1, plot.height * CGFloat(sample.watts) / CGFloat(data.powerCeiling))
                    let zone = Paint.zone(Double(sample.watts) / Double(data.ftp))
                    bands[zone].addRect(CGRect(x:right-step, y:plot.maxY-height, width:step, height:height))
                    guard let heart = sample.heart else { previous = nil; continue }
                    let y = plot.maxY - plot.height * CGFloat(heart) / CGFloat(data.heartCeiling)
                    let p = CGPoint(x:right-step/2, y:y)
                    if previous == sample.second - 1 {
                        pulse.addLine(to:p)
                    } else {
                        pulse.move(to:p)
                        dots.addEllipse(in:CGRect(x:p.x-1.5,y:y-1.5,width:3,height:3))
                    }
                    previous = sample.second
                    if sample.second == data.end {
                        dots.addEllipse(in:CGRect(x:p.x-3,y:y-3,width:6,height:6))
                    }
                }
                for (i,path) in bands.enumerated() {
                    context.fill(path, with:.color(Paint.zones[i].opacity(0.82)))
                }
                var line = Path()
                line.move(to:CGPoint(x:0,y:ftpY))
                line.addLine(to:CGPoint(x:plot.maxX,y:ftpY))
                context.stroke(line,with:.color(.white.opacity(0.65)),style:.init(lineWidth:1,dash:[4,4]))
                context.stroke(pulse,with:.color(Paint.ink.opacity(0.9)),style:.init(lineWidth:4,lineCap:.round,lineJoin:.round))
                context.stroke(pulse,with:.color(Paint.pink),style:.init(lineWidth:2,lineCap:.round,lineJoin:.round))
                context.fill(dots,with:.color(Paint.pink))
            }
        }
        .padding(.horizontal,15).padding(.vertical,10).frame(height:98).glass(16)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("Power and heart rate history")
        .accessibilityValue("Average \(data.meanWatts) watts, \(data.meanHeart.map { "\($0) beats per minute" } ?? "no heart rate")")
        .help("Power by training zone · dashed line at FTP (\(data.ftp) W) · pink line for heart rate")
    }

    private func reading(_ icon: String, _ value: String, _ unit: String, _ tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName:icon).font(.system(size:13,weight:.bold)).foregroundStyle(tint).frame(width:16)
            Text(value).digits(19)
            Text(unit).digits(12).foregroundStyle(Paint.dim)
        }
    }
}
