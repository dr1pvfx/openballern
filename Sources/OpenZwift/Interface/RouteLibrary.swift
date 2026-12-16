import SwiftUI
import simd

/// Keep the bundled collection reachable even with a long list of imports.
struct RouteLibrary: View {
    let premade: [RealTrack]
    let saved: [RealTrack]
    let busy: Bool
    @Binding var browsingPremade: Bool
    @Binding var selected: RealTrack?
    @Binding var message: String?

    private var routes: [RealTrack] { browsingPremade ? premade : saved }

    var body: some View {
        VStack(spacing: 7) {
            Picker("Routes", selection: Binding(get: { browsingPremade }, set: { value in
                browsingPremade = value
                selected = (value ? premade : saved).first
                message = nil
            })) {
                Text("Premade · \(premade.count)").tag(true)
                Text("Saved · \(saved.count)").tag(false)
            }.labelsHidden().pickerStyle(.segmented).disabled(busy)

            if busy {
                ProgressView("Loading route…").controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if routes.isEmpty {
                Text(browsingPremade ? "No bundled routes found." : "Choose Strava rides or drop a GPX here, including exports from Garmin Connect.")
                    .multilineTextAlignment(.center).foregroundStyle(Paint.dim)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: browsingPremade ? 3 : 5) {
                            ForEach(routes) { route in
                                row(route).id(route.id)
                            }
                        }
                    }
                    .onChange(of: selected?.id, initial: true) { _, _ in
                        if let selected {
                            let active = browsingPremade ? premade.first { $0.covers(selected) } : selected
                            if let active { reader.scrollTo(active.id) }
                        }
                    }
                }
            }
        }
    }

    private func row(_ track: RealTrack) -> some View {
        let active = selected.map { browsingPremade ? track.covers($0) : track == $0 } ?? false
        let route = active ? selected ?? track : track
        return Button {
            selected = route
            message = nil
        } label: {
            HStack(spacing: 7) {
                RouteTrace(track: route, color: active ? Paint.orange : Paint.mint)
                    .frame(width: browsingPremade ? 30 : 42, height: browsingPremade ? 19 : 34)
                    .accessibilityHidden(true)
                if browsingPremade {
                    // The two Sunday rides include the nominal length in the
                    // title. Keep actual GPX distances in one aligned column.
                    let name = track.name.hasSuffix(" km") ? track.name.components(separatedBy: " · ")[0] : track.name
                    Text(name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(RideWorld.real(route).distanceLabel).digits(12)
                        .foregroundStyle(active ? Paint.orange : Paint.dim).fixedSize()
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(RideWorld.real(route).distanceLabel + "  ·  ↑ \(route.ascent) m")
                            .digits(12).foregroundStyle(Paint.dim)
                    }
                    Spacer(minLength: 0)
                }
                if active && !browsingPremade { Image(systemName: "checkmark.circle.fill").foregroundStyle(Paint.orange) }
            }.padding(.horizontal, 8).padding(.vertical, browsingPremade ? 2.5 : 5).tile(active)
        }.buttonStyle(.plain)
            .accessibilityAddTraits(active ? .isSelected : [])
            .help(route.name + "  ·  " + RideWorld.real(route).distanceLabel + "  ·  ↑ \(route.ascent) m")
    }
}

/// A tiny north-up silhouette of the actual course, with a start marker.
private struct RouteTrace: View {
    let track: RealTrack
    let color: Color

    var body: some View {
        Canvas { context, size in
            guard track.samples.count > 1 else { return }
            let count = max(1, min(360, track.samples.count - 1))
            var points = [SIMD2<Double>]()
            var low = SIMD2<Double>(repeating: .infinity), high = -low
            for i in 0...count {
                let point = track.samples[i * (track.samples.count - 1) / count]
                let xy = SIMD2(point.x, point.z)
                points.append(xy)
                low = simd_min(low, xy)
                high = simd_max(high, xy)
            }
            let scale = min((size.width - 6) / max(1, high.x - low.x),
                            (size.height - 6) / max(1, high.y - low.y))
            func project(_ p: SIMD2<Double>) -> CGPoint {
                let relative = (p - (low + high) * 0.5) * scale
                return CGPoint(x: size.width * 0.5 + relative.x, y: size.height * 0.5 + relative.y)
            }
            var trace = Path()
            trace.addLines(points.map(project))
            context.stroke(trace, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            let start = project(points[0])
            context.fill(Path(ellipseIn: CGRect(x: start.x - 2, y: start.y - 2, width: 4, height: 4)), with: .color(.white))
        }
    }
}
