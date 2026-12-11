import SwiftUI
import AppKit
import CoreLocation

// Weather from Open-Meteo (free, no account). Location comes from the Mac (rounded to about
// 1 km before it's sent) or from a city typed in Settings.

struct HourWeather: Identifiable {
    let id = UUID()
    let time: Date
    let temp: Double
    let code: Int
}

struct DayWeather: Identifiable {
    let id = UUID()
    let date: Date
    let high: Double
    let low: Double
    let code: Int
}

final class WeatherService: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = WeatherService()

    @Published var temp: Double? = nil
    @Published var feelsLike: Double? = nil
    @Published var code = 0
    @Published var isDay = true
    @Published var high: Double? = nil
    @Published var low: Double? = nil
    @Published var place = ""
    @Published var hours: [HourWeather] = []
    @Published var days: [DayWeather] = []
    @Published var problem: String? = nil
    private var updated: Date? = nil
    private var loading = false
    private let location = CLLocationManager()

    override init() {
        super.init()
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func refresh(force: Bool = false) {
        if !force, let u = updated, Date().timeIntervalSince(u) < 10 * 60 { return }
        if loading && !force { return }
        loading = true
        let city = Prefs.shared.weatherCity.trimmingCharacters(in: .whitespaces)
        if !city.isEmpty {
            searchCity(city)
            return
        }
        switch location.authorizationStatus {
        case .authorized, .authorizedAlways:
            location.requestLocation()
        case .notDetermined:
            location.requestWhenInUseAuthorization()
        default:
            fail("Allow Location, or type a city in Settings")
        }
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        guard loading else { return }
        switch m.authorizationStatus {
        case .authorized, .authorizedAlways: m.requestLocation()
        case .denied, .restricted: fail("Allow Location, or type a city in Settings")
        default: break
        }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        guard let loc = locs.last else { return }
        CLGeocoder().reverseGeocodeLocation(loc) { [weak self] marks, _ in
            let name = marks?.first.map { $0.locality ?? $0.name ?? "" } ?? ""
            DispatchQueue.main.async { self?.place = name }
        }
        fetch(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude)
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        fail("Couldn't find your location")
    }

    private func fail(_ msg: String) {
        DispatchQueue.main.async {
            self.problem = msg
            self.loading = false
        }
    }

    private func searchCity(_ city: String) {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [URLQueryItem(name: "name", value: city), URLQueryItem(name: "count", value: "1")]
        URLSession.shared.dataTask(with: c.url!) { [weak self] data, _, _ in
            guard let self else { return }
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let first = (json["results"] as? [[String: Any]])?.first,
                  let lat = first["latitude"] as? Double, let lon = first["longitude"] as? Double
            else { return self.fail("Couldn't find “\(city)”") }
            DispatchQueue.main.async { self.place = first["name"] as? String ?? city }
            self.fetch(lat: lat, lon: lon)
        }.resume()
    }

    private func fetch(lat: Double, lon: Double) {
        // Round to 2 decimal places (about 1 km) so an exact location never leaves the Mac.
        let r = { (v: Double) in String(format: "%.2f", v) }
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            URLQueryItem(name: "latitude", value: r(lat)),
            URLQueryItem(name: "longitude", value: r(lon)),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,weather_code,is_day"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code"),
            URLQueryItem(name: "daily", value: "temperature_2m_max,temperature_2m_min,weather_code"),
            URLQueryItem(name: "forecast_hours", value: "6"),
            URLQueryItem(name: "forecast_days", value: "5"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "temperature_unit", value: Prefs.shared.fahrenheit ? "fahrenheit" : "celsius"),
        ]
        URLSession.shared.dataTask(with: c.url!) { [weak self] data, _, _ in
            guard let self else { return }
            guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cur = json["current"] as? [String: Any]
            else { return self.fail("Weather isn't available right now") }

            let tz = TimeZone(identifier: json["timezone"] as? String ?? "") ?? .current
            let hourFmt = DateFormatter()
            hourFmt.dateFormat = "yyyy-MM-dd'T'HH:mm"
            hourFmt.timeZone = tz
            let dayFmt = DateFormatter()
            dayFmt.dateFormat = "yyyy-MM-dd"
            dayFmt.timeZone = tz

            var hours: [HourWeather] = []
            if let h = json["hourly"] as? [String: Any],
               let times = h["time"] as? [String], let temps = h["temperature_2m"] as? [Double],
               let codes = h["weather_code"] as? [Int] {
                for i in 0..<min(times.count, temps.count, codes.count) {
                    if let d = hourFmt.date(from: times[i]) { hours.append(HourWeather(time: d, temp: temps[i], code: codes[i])) }
                }
            }
            var days: [DayWeather] = []
            if let dd = json["daily"] as? [String: Any],
               let times = dd["time"] as? [String], let hi = dd["temperature_2m_max"] as? [Double],
               let lo = dd["temperature_2m_min"] as? [Double], let codes = dd["weather_code"] as? [Int] {
                for i in 0..<min(times.count, hi.count, lo.count, codes.count) {
                    if let d = dayFmt.date(from: times[i]) {
                        days.append(DayWeather(date: d, high: hi[i], low: lo[i], code: codes[i]))
                    }
                }
            }

            DispatchQueue.main.async {
                self.temp = cur["temperature_2m"] as? Double
                self.feelsLike = cur["apparent_temperature"] as? Double
                self.code = cur["weather_code"] as? Int ?? 0
                self.isDay = (cur["is_day"] as? Int ?? 1) == 1
                self.hours = hours
                self.days = days
                self.high = days.first?.high
                self.low = days.first?.low
                self.problem = nil
                self.updated = Date()
                self.loading = false
            }
        }.resume()
    }

    // WMO weather codes → SF Symbols + words
    static func symbol(_ code: Int, day: Bool = true) -> String {
        switch code {
        case 0: return day ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return day ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...57: return "cloud.drizzle.fill"
        case 61...67: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 80...82: return "cloud.heavyrain.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    static func words(_ code: Int) -> String {
        switch code {
        case 0: return "Clear"
        case 1: return "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Cloudy"
        case 45, 48: return "Fog"
        case 51...57: return "Drizzle"
        case 61...67: return "Rain"
        case 71...77: return "Snow"
        case 80...82: return "Showers"
        case 85, 86: return "Snow showers"
        case 95...99: return "Thunderstorms"
        default: return "—"
        }
    }

    static func deg(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))°" } ?? "--" }
}

// MARK: - Views

struct WeatherIcon: View {
    let code: Int
    var day = true
    var size: CGFloat = 16

    var body: some View {
        Image(systemName: WeatherService.symbol(code, day: day))
            .symbolRenderingMode(.multicolor)
            .font(.system(size: size))
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, value: code)
    }
}

struct WeatherPage: View {
    @ObservedObject var w = WeatherService.shared

    var body: some View {
        if let p = w.problem, w.temp == nil {
            VStack(spacing: 6) {
                Image(systemName: "location.slash").font(.system(size: 22)).foregroundStyle(.white.opacity(0.5))
                Text(p).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if w.temp == nil {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(w.place).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        WeatherIcon(code: w.code, day: w.isDay, size: 26)
                        Text(WeatherService.deg(w.temp)).font(.system(size: 34, weight: .medium, design: .rounded))
                            .rolling(w.temp)
                    }
                    Text(WeatherService.words(w.code)).font(.system(size: 11, weight: .medium))
                    Text("H \(WeatherService.deg(w.high))  L \(WeatherService.deg(w.low))")
                        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
                }
                .frame(width: 110, alignment: .leading)

                let rows = TB.on ? AnyLayout(HStackLayout(spacing: 28)) : AnyLayout(VStackLayout(spacing: 10))
                rows {
                    HStack(spacing: 0) {
                        ForEach(Array(w.hours.prefix(TB.on ? 10 : 5).enumerated()), id: \.element.id) { i, h in
                            VStack(spacing: 4) {
                                Text(h.time, format: .dateTime.hour()).font(.system(size: 9))
                                    .foregroundStyle(.white.opacity(0.55))
                                WeatherIcon(code: h.code, size: 13)
                                Text(WeatherService.deg(h.temp)).font(.system(size: 11, weight: .medium))
                            }
                            .frame(maxWidth: .infinity)
                            .popIn(i, after: 0.15)
                        }
                    }
                    if TB.on { Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1, height: 60) }
                    HStack(spacing: 0) {
                        ForEach(Array(w.days.dropFirst().prefix(TB.on ? 6 : 4).enumerated()), id: \.element.id) { i, d in
                            VStack(spacing: 2) {
                                Text(d.date, format: .dateTime.weekday(.abbreviated)).font(.system(size: 9))
                                    .foregroundStyle(.white.opacity(0.55))
                                WeatherIcon(code: d.code, size: 11)
                                Text("\(WeatherService.deg(d.high)) \(WeatherService.deg(d.low))")
                                    .font(.system(size: 9)).foregroundStyle(.white.opacity(0.8))
                            }
                            .frame(maxWidth: .infinity)
                            .popIn(i, after: 0.35)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

struct WeatherWidget: View {
    @ObservedObject var w = WeatherService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(w.place.isEmpty ? "Weather" : w.place).font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.cyan).lineLimit(1)
                Spacer()
                Image(systemName: "location.fill").font(.system(size: 8)).foregroundStyle(.white.opacity(0.4))
            }
            if w.temp == nil {
                Spacer()
                Text(w.problem ?? "Loading…").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                Text(WeatherService.deg(w.temp)).font(.system(size: 34, weight: .light, design: .rounded))
                    .rolling(w.temp)
                Spacer(minLength: 0)
                WeatherIcon(code: w.code, day: w.isDay, size: 16)
                Text(WeatherService.words(w.code)).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                Text("H \(WeatherService.deg(w.high))  L \(WeatherService.deg(w.low))")
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
            }
        }
    }
}
