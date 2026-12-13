import Foundation
import simd

struct TrackFix: Sendable {
    let latitude, longitude: Double
    var height: Double?

    func distance(to next: TrackFix) -> Double {
        let scale = Double.pi / 180
        let a = sin((next.latitude - latitude) * 0.5 * scale)
        let b = sin((next.longitude - longitude) * 0.5 * scale)
        let term = a*a + cos(latitude*scale) * cos(next.latitude*scale) * b*b
        return 12_742_017.6 * asin(sqrt(max(0, min(1, term))))
    }
}

/// Read only geographic fixes and their optional elevations. Restrict paths
/// to the GPX schema so extension data cannot masquerade as route geometry.
final class GPXReader: NSObject, XMLParserDelegate {
    private struct Segment {
        var points = [TrackFix]()
        var length = 0.0
        mutating func add(_ point: TrackFix) {
            if let last = points.last {
                let step = last.distance(to: point)
                if step < 0.25 {
                    if last.height == nil { points[points.count-1].height = point.height }
                    return
                }
                length += step
            }
            points.append(point)
        }
    }

    private var stack = [String]()
    private var current = Segment(), track = Segment(), route = Segment()
    private var trackCount = 0, routeCount = 0, total = 0
    private var point: TrackFix?
    private var elevation: String?
    private var fault: RealTrackError?
    private var validRoot = false
    private var namespace: String?

    static func read(_ data: Data) throws -> (points: [TrackFix], partial: Bool) {
        guard data.count <= 32 * 1_024 * 1_024 else { throw RealTrackError.limits }
        guard !data.isEmpty, !data.contains(0), String(data: data, encoding: .utf8) != nil,
              data.range(of: Data("<!DOCTYPE".utf8)) == nil,
              data.range(of: Data("<!ENTITY".utf8)) == nil else { throw RealTrackError.format }
        let reader = GPXReader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        let ok = parser.parse()
        try Task.checkCancellation()
        if let fault = reader.fault { throw fault }
        guard ok, parser.parserError == nil, reader.validRoot, reader.stack.isEmpty else { throw RealTrackError.format }
        if reader.track.length >= 20 || reader.route.length == 0 {
            guard reader.track.length > 0 else { throw RealTrackError.missing }
            return (reader.track.points, reader.trackCount > 1)
        }
        return (reader.route.points, reader.routeCount > 1)
    }

    private func finish(track isTrack: Bool) {
        if current.length > 0 {
            if isTrack {
                if current.length > track.length { track = current }
                trackCount += 1
            } else {
                if current.length > route.length { route = current }
                routeCount += 1
            }
        }
        current = Segment()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        guard stack.count < 48, attributes.count <= 128, !Task.isCancelled else {
            fault = .limits
            parser.abortParsing()
            return
        }
        if stack.isEmpty {
            guard elementName == "gpx" else { fault = .format; parser.abortParsing(); return }
            namespace = namespaceURI
            validRoot = true
        }
        stack.append(namespace == namespaceURI ? elementName : "")
        if stack == ["gpx","trk","trkseg","trkpt"] || stack == ["gpx","rte","rtept"] {
            total += 1
            guard total <= 250_000 else { fault = .limits; parser.abortParsing(); return }
            guard let lat = Double(attributes["lat"] ?? ""), let lon = Double(attributes["lon"] ?? ""),
                  (-90...90).contains(lat), (-180...180).contains(lon) else {
                fault = .coordinates
                parser.abortParsing()
                return
            }
            point = TrackFix(latitude: lat, longitude: lon)
        } else if stack == ["gpx","trk","trkseg","trkpt","ele"] || stack == ["gpx","rte","rtept","ele"] {
            elevation = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard let value = elevation else { return }
        guard value.utf8.count + string.utf8.count <= 80 else {
            fault = .format
            parser.abortParsing()
            return
        }
        elevation = value + string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if elevation != nil { self.parser(parser, foundCharacters: String(decoding: CDATABlock, as: UTF8.self)) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard !stack.isEmpty else { return }
        defer { stack.removeLast() }
        if let value = elevation, elementName == "ele" {
            if let h = Double(value.trimmingCharacters(in: .whitespacesAndNewlines)), (-500...9000).contains(h) {
                point?.height = h
            }
            elevation = nil
        } else if let fix = point, stack == ["gpx","trk","trkseg","trkpt"] || stack == ["gpx","rte","rtept"] {
            // A GPX track segment explicitly identifies contiguous points.
            // Retain a close recording restart, never bridge a remote gap.
            if let previous = current.points.last, stack[1] == "trk" {
                let gap = previous.distance(to: fix)
                // Sparse planning exports may have only two fixes several
                // kilometres apart. A jump inside a dense track is different.
                let implausible = current.points.count > 2 && gap > 5_000 &&
                    gap > 40 * current.length / Double(current.points.count - 1)
                if implausible || (newSegment && gap > 15) { finish(track: true) }
            }
            newSegment = false
            current.add(fix)
            point = nil
        } else if stack == ["gpx","trk","trkseg"] {
            newSegment = true
        } else if stack == ["gpx","trk"] || stack == ["gpx","rte"] {
            finish(track: elementName == "trk")
            newSegment = false
        }
    }

    private var newSegment = false
}
