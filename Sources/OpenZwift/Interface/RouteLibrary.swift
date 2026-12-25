import SwiftUI
import simd

/// Both directions and an out-and-back course share one row. Keep the
/// directional files intact for invitations, ride history and multiplayer.
struct RouteCatalog {
    var cities = [RealTrack]()
    var rsve = [RealTrack]()
    var saved = [RealTrack]()
    var classics = [AtlasStream.Route]()

    enum Entry: Identifiable {
        case local(RealTrack, country: String? = nil)
        case download(AtlasStream.Route)

        var id: String {
            switch self {
            case .local(let track, _): return RouteCatalog.key(track)
            case .download(let route): return "atlas/" + route.id
            }
        }
    }

    struct Section: Identifiable {
        let id: String
        let entries: [Entry]
    }

    static func key(_ track: RealTrack) -> String {
        min(track.sourceRoute.id, track.sourceRoute.reverseID)
    }

    var first: RealTrack? { cities.first ?? rsve.first ?? saved.first }

    func bundled(_ track: RealTrack) -> Bool {
        cities.contains { $0.covers(track) } || rsve.contains { $0.covers(track) }
    }

    /// Prefer the original geometry and full title over rebuilding or
    /// overwriting a file when the rider switches back.
    func storedDirection(_ reversed: Bool, of course: RealTrack) -> RealTrack? {
        let track = course.sourceRoute
        if track.isReversed == reversed { return track }
        return (cities + rsve + saved).first { $0.id == track.reverseID && $0.isReversed == reversed }
    }

    var sections: [Section] {
        var seen = Set<String>()
        func unique(_ tracks: [RealTrack]) -> [RealTrack] {
            tracks.filter { !$0.isRoaming && seen.insert(Self.key($0)).inserted }
        }
        let city = unique(cities)
        let club = unique(rsve)
        let imports = unique(saved)
        var featured = city.map { Entry.local($0, country: "Germany") }
        var matched = Set<String>()
        var remote = Set<String>()
        for route in classics {
            if let id = route.trackID, !remote.insert(id).inserted { continue }
            if city.contains(where: route.matches) { continue }
            // An advertised club course is already playable offline. Show it
            // once under Classics while featured, otherwise in its club list.
            if let track = club.first(where: route.matches) ?? imports.first(where: route.matches) {
                if matched.insert(Self.key(track)).inserted {
                    featured.append(.local(track, country: route.country))
                }
            } else {
                featured.append(.download(route))
            }
        }
        func remaining(_ tracks: [RealTrack]) -> [Entry] {
            tracks.filter { !matched.contains(Self.key($0)) }.map { .local($0) }
        }
        return [
            Section(id: "Atlas classics", entries: featured),
            Section(id: "RSVE", entries: remaining(club)),
            Section(id: "Saved", entries: remaining(imports))
        ].filter { !$0.entries.isEmpty }
    }
}

private extension AtlasStream.Route {
    func matches(_ track: RealTrack) -> Bool {
        if let trackID { return track.id == trackID || track.reverseID == trackID }
        // Older servers only advertise a footprint. Group previous downloads
        // for display when title, distance and both ends of the road agree.
        guard track.name == name || track.name == name + " · Reverse",
              abs(track.length - Double(metres)) < Double(metres) * 0.03,
              let cells else { return false }
        return [0, track.length].allSatisfy { distance in
            let point = RealTileID.position(track.coordinate(at: distance), zoom: 14)
            return cells.contains([Int(floor(point.x)) & 16383, Int(floor(point.y))])
        }
    }
}

struct RouteLibrary: View {
    let catalog: RouteCatalog
    let selected: RealTrack?
    let cursor: String?
    let select: (RouteCatalog.Entry) -> Void

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(catalog.sections) { section in
                        Text(section.id.uppercased()).captionStyle().padding(.vertical, 3)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(section.entries) { entry in
                            row(entry).rideCursor(entry.id == cursor).id(entry.id)
                        }
                    }
                }.padding(5)
            }
            .onChange(of: cursor ?? selected.map(RouteCatalog.key), initial: true) { _, key in
                if let key { reader.scrollTo(key) }
            }
            .onChange(of: catalog.classics.count) { _, _ in
                // The online catalog can arrive after the local selection.
                if let key = cursor ?? selected.map(RouteCatalog.key) { reader.scrollTo(key) }
            }
        }
    }

    @ViewBuilder private func row(_ entry: RouteCatalog.Entry) -> some View {
        switch entry {
        case .local(let track, let country):
            let active = selected.map(track.covers) ?? false
            let route = active ? selected ?? track : track
            let distance = RideWorld.real(route).distanceLabel
            let detail = [country, distance, "↑ \(route.ascent) m"].compactMap { $0 }.joined(separator: "  ·  ")
            Button { select(.local(route, country: country)) } label: {
                label(route.routeTitle, detail, active: active) {
                    RouteTrace(track: route, color: active ? Paint.orange : Paint.mint)
                }
            }.buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
                .help(route.name + "  ·  " + detail)
        case .download(let route):
            let distance = String(format: "%.1f km", Double(route.metres) / 1000)
            Button { select(entry) } label: {
                label(route.name, route.country + "  ·  " + distance, active: false) {
                    Image(systemName: "mountain.2.fill").font(.title3).foregroundStyle(Paint.mint)
                }
            }.buttonStyle(.plain).help("Download \(route.name) from Atlas and save it on this device.")
                .accessibilityHint("Downloads the route from Atlas.")
        }
    }

    private func label(_ name: String, _ detail: String, active: Bool,
                       @ViewBuilder icon: () -> some View) -> some View {
        HStack(spacing: 10) {
            icon().frame(width: 38, height: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.system(size: 14, weight: .bold)).lineLimit(1).minimumScaleFactor(0.85)
                Text(detail).digits(12).foregroundStyle(Paint.dim).lineLimit(1).minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
            if active {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Paint.orange)
            }
        }.padding(.horizontal, 10).frame(height: 52).tile(active)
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
