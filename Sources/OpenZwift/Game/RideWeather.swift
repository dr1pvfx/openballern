import Foundation
import Combine

/// Open-Meteo current conditions. Speeds are m/s and direction is the
/// compass bearing the wind blows FROM, clockwise from geographic north.
struct RideWeather: Equatable, Sendable {
    let time: Date
    let temperature, pressure, precipitation, clouds, wind, from: Double
    let code: Int
    let daylight: Bool
    var interval: Double = 900
    var manualHour: Int?

    var snow: Bool { (71...77).contains(code) || (85...86).contains(code) }
    /// Open-Meteo reports an accumulation over the sample interval.
    var millimetersPerHour: Double { precipitation * 3600 / interval }

    /// Keep a trace visible when the weather code precedes the first
    /// measurable accumulation. Saturate the game response at 12 mm/h.
    var precipitationIntensity: Double {
        let trace = 0.08
        if precipitation > 0 {
            return max(trace, min(1, sqrt(millimetersPerHour / 12)))
        }
        switch code {
        case 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 80, 81, 82: return trace
        default: return snow ? trace : 0
        }
    }

    /// Extra Crr for water displacement. This is a simulation tuning
    /// curve, applied once by RoadLoad on top of the selected tyre. Keep
    /// rain below the snow threshold used for cornering grip in RoadBends.
    var wetRollingResistance: Double {
        let intensity = precipitationIntensity
        guard intensity > 0 else { return 0 }
        return snow ? 0.003 : 0.00055 + 0.00155 * intensity
    }

    // Only the original, small offset for measured precipitation reaches
    // the trainer. The virtual speed curve never changes the hardware load.
    fileprivate var trainerWetOffset: Double {
        precipitation > 0 ? (snow ? 0.003 : 0.0007) : 0
    }
    var density: Double { min(1.55,max(0.55,pressure * 100 / (287.05 * (temperature + 273.15)))) }
    var symbol: String {
        if code >= 95 { return "cloud.bolt.rain.fill" }
        if snow { return "cloud.snow.fill" }
        if code == 45 || code == 48 { return "cloud.fog.fill" }
        if precipitationIntensity > 0 { return "cloud.rain.fill" }
        if clouds >= 70 { return "cloud.fill" }
        if clouds >= 25 { return daylight ? "cloud.sun.fill" : "cloud.moon.fill" }
        return daylight ? "sun.max.fill" : "moon.stars.fill"
    }
    var compass: String { ["N","NE","E","SE","S","SW","W","NW"][Int((from/45).rounded()) % 8] }

    func components(heading: Double) -> (head: Double, cross: Double) {
        let angle = from * .pi / 180 - heading
        return (wind*cos(angle),wind*sin(angle))
    }

    /// The component of relative air velocity along the bike determines the
    /// direction of the force. A sufficiently strong tailwind can assist.
    func resistance(speed: Double, heading: Double) -> Double {
        let vector = components(heading:heading)
        let axial = speed + vector.head
        return 0.5 * density * 0.32 * axial * hypot(axial,vector.cross)
    }

    private struct Response: Decodable {
        struct Sample: Decodable {
            let time, temperature_2m, surface_pressure, precipitation, cloud_cover: Double
            let wind_speed_10m, wind_direction_10m: Double
            let weather_code, is_day: Int
            let interval: Double?
        }
        let current: Sample
    }

    static func decode(_ data: Data, now: Date = Date()) throws -> Self {
        let d = try JSONDecoder().decode(Response.self,from:data).current
        let date = Date(timeIntervalSince1970:d.time)
        let interval = d.interval ?? 900
        guard (1...3600).contains(interval), (-900...3600).contains(now.timeIntervalSince(date)),
              (-95...65).contains(d.temperature_2m), (250...1100).contains(d.surface_pressure),
              (0...100).contains(d.cloud_cover), (0...360).contains(d.wind_direction_10m),
              (0...80).contains(d.wind_speed_10m), (0...500).contains(d.precipitation),
              (0...99).contains(d.weather_code), (0...1).contains(d.is_day) else { throw URLError(.cannotParseResponse) }
        return .init(time:date,temperature:d.temperature_2m,pressure:d.surface_pressure,precipitation:d.precipitation,
                     clouds:d.cloud_cover,wind:d.wind_speed_10m,from:d.wind_direction_10m,code:d.weather_code,daylight:d.is_day == 1,
                     interval:interval)
    }

    static func fetch(_ point: GeoPoint) async throws -> Self {
        // Round to the weather grid's approximate resolution. Do not send a
        // filename, rider identifier, full path or device location.
        let fields = "temperature_2m,precipitation,weather_code,cloud_cover,surface_pressure,wind_speed_10m,wind_direction_10m,is_day"
        let coords = String(format:"latitude=%.2f&longitude=%.2f",locale:Locale(identifier:"en_US_POSIX"),point.latitude,point.longitude)
        let url = URL(string:"https://api.open-meteo.com/v1/forecast?"+coords+"&current="+fields+"&wind_speed_unit=ms&timeformat=unixtime")!
        let request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:12)
        let (data,response) = try await URLSession.shared.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 65536 else { throw URLError(.badServerResponse) }
        return try decode(data)
    }
}

@MainActor
final class LocalWeather: ObservableObject {
    @Published var settings = RideWeatherSettings() {
        didSet { if settings != oldValue { stop() } }
    }
    @Published private(set) var current: RideWeather?
    @Published private(set) var status = "Weather off"
    private var trackID: String?
    private var stamp = Date.distantPast
    private var at = 0.0
    private var failed = false
    private var request: Task<Void,Never>?

    func stop() {
        request?.cancel()
        request = nil
        trackID = nil
        current = nil
        status = "Weather off"
        stamp = .distantPast
        failed = false
    }

    func update(track: RealTrack, distance: Double, location: GeoPoint? = nil) {
        if track.id != trackID { stop(); trackID = track.id }
        let now = Date()
        if let sample = current, now.timeIntervalSince(sample.time) > 3600 || abs(distance-at) > 15000 { current = nil }
        let age = now.timeIntervalSince(stamp)
        guard request == nil, age >= (failed ? 120 : 900) || (!failed && age >= 60 && abs(distance-at) >= 5000) else { return }
        stamp = now
        let coordinate = location ?? track.coordinate(at:distance)
        status = "Updating weather…"
        request = Task { [weak self] in
            do {
                let live = try await RideWeather.fetch(coordinate)
                guard !Task.isCancelled, let self else { return }
                self.current = live
                self.at = distance
                self.failed = false
                self.status = "Open-Meteo"
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.failed = true
                self.status = self.current == nil ? "Weather unavailable · calm" : "Last weather update"
            }
            self?.request = nil
        }
    }
}

extension Ride {
    var heading: Double { heading(at:routeDistance) }

    func heading(at distance: Double) -> Double {
        if let roam { return roam.pose.bearing }
        let f = world.sample(Float(distance)).forward
        return atan2(Double(f.x),-Double(f.z))
    }

    // Keep the existing FTMS weather mapping independent of speed calibration.
    // These reference values only determine a bounded trainer control offset.
    private func trainerAirResistance(at velocity: Double) -> Double {
        guard let weather, world.track != nil else { return 0.5 * 1.225 * 0.32 * velocity * velocity }
        let force = weather.resistance(speed:velocity,heading:heading)
        // No wind-powered launches or automatic progress while resting.
        return force < 0 && watts == 0 ? 0 : force
    }

    var simulationGrade: Double {
        let slope = world.track == nil ? grade : min(18,max(-18,roam?.pose.grade ?? world.grade(at:routeDistance)))
        guard gear > 1, target == nil, !mode.isTest else { return slope }
        var offset = 0.0
        if let weather, world.track != nil {
            let still = 0.5 * 1.225 * 0.32 * speed * speed
            let delta = (trainerAirResistance(at:speed)-still) / ((rider.weight+9)*9.80665)
            offset = 100 * (delta + weather.trainerWetOffset)
        }
        if speed > 0, let lost = windbreakWatts {
            // Convert extra wheel force to an equivalent grade for FTMS.
            offset += 100 * lost / (speed * physics.mass * 9.80665)
        }
        // Only a limited equivalent change enters the gear and load ramp.
        // The route profile and recorded grade stay geographic.
        return slope + min(2.5, max(-2.5, offset))
    }
}

/// Session choices only. Live requests are opt-in, independent of map streaming.
struct RideWeatherSettings: Equatable {
    enum Mode: String, CaseIterable { case off = "Off", live = "Live", manual = "Manual" }
    var mode: Mode = .off
    var windKPH = 10.0
    var fromDegrees = 0.0
    var rainMM = 0.0
    var hour = 12.0

    var manual: RideWeather? {
        guard mode == .manual else { return nil }
        let hour = min(23, max(0, hour))
        let rain = min(12, max(0, rainMM))
        return RideWeather(time: .distantPast, temperature: 15, pressure: 1013.25,
                           precipitation: rain, clouds: min(100, rain * 20),
                           wind: min(60, max(0, windKPH)) / 3.6,
                           from: min(360, max(0, fromDegrees)),
                           code: rain > 0 ? 61 : 0, daylight: (6..<19).contains(hour),
                           interval: 3600, manualHour: Int(hour))
    }
}
