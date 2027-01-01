import Core
import Foundation
import Observation

struct WeatherPlace: Codable, Equatable, Sendable, Identifiable {
    let name: String
    let region: String
    let latitude: Double
    let longitude: Double
    var id: String { "\(latitude),\(longitude)" }
}

public struct Forecast: Equatable, Sendable {
    public struct Now: Equatable, Sendable { let temperature: Double, feels: Double, humidity: Double, wind: Double, sky: Sky, isDay: Bool }
    public struct Hour: Equatable, Sendable, Identifiable {
        let date: Date, temperature: Double, sky: Sky, isDay: Bool, rain: Double
        public var id: Date { date }
    }
    public struct Day: Equatable, Sendable, Identifiable {
        let date: Date, low: Double, high: Double, sky: Sky, rain: Double
        public var id: Date { date }
    }

    let now: Now
    let hours: [Hour]
    let days: [Day]
    let sunrise: Date?
    let sunset: Date?
    /// Of the place, so "15" means three o'clock there.
    let zone: TimeZone
}

/// The weather codes of the World Meteorological Organization that Open-Meteo uses.
public enum Sky: Equatable, Sendable {
    case clear, fewClouds, cloudy, fog, drizzle, rain, sleet, snow, showers, storm

    init(code: Int) {
        self = switch code {
        case 0: .clear
        case 1, 2: .fewClouds
        case 45, 48: .fog
        case 51...55: .drizzle
        case 56, 57, 66, 67: .sleet
        case 61...65: .rain
        case 71...77, 85, 86: .snow
        case 80...82: .showers
        case 95...99: .storm
        default: .cloudy
        }
    }

    func symbol(isDay: Bool) -> String {
        switch self {
        case .clear: isDay ? "sun.max.fill" : "moon.stars.fill"
        case .fewClouds: isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case .cloudy: "cloud.fill"
        case .fog: "cloud.fog.fill"
        case .drizzle: "cloud.drizzle.fill"
        case .rain: "cloud.rain.fill"
        case .sleet: "cloud.sleet.fill"
        case .snow: "cloud.snow.fill"
        case .showers: isDay ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill"
        case .storm: "cloud.bolt.rain.fill"
        }
    }

    var title: String {
        switch self {
        case .clear: "Clear"
        case .fewClouds: "Partly cloudy"
        case .cloudy: "Cloudy"
        case .fog: "Fog"
        case .drizzle: "Drizzle"
        case .rain: "Rain"
        case .sleet: "Freezing rain"
        case .snow: "Snow"
        case .showers: "Showers"
        case .storm: "Thunderstorm"
        }
    }
}

protocol WeatherSource: Sendable {
    func forecast(for place: WeatherPlace) async throws -> Forecast
    func find(_ name: String) async throws -> [WeatherPlace]
}

/// Forecasts of Open-Meteo: no key, free for use that earns no money, and its name has to be shown.
struct OpenMeteo: WeatherSource {
    func forecast(for place: WeatherPlace) async throws -> Forecast {
        var parts = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        // Two digits are about one kilometre. No more is needed, and no more is told.
        let fields = ["latitude": String(format: "%.2f", place.latitude), "longitude": String(format: "%.2f", place.longitude),
                      "current": "temperature_2m,apparent_temperature,relative_humidity_2m,is_day,weather_code,wind_speed_10m",
                      "hourly": "temperature_2m,weather_code,precipitation_probability,is_day",
                      "daily": "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset",
                      "timezone": "auto", "timeformat": "unixtime", "forecast_days": "7", "forecast_hours": "25"]
        parts?.queryItems = fields.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0, value: $1) }
        guard let url = parts?.url else { throw URLError(.badURL) }
        return try Self.forecast(from: await WebData.get(url))
    }

    func find(_ name: String) async throws -> [WeatherPlace] {
        var parts = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        parts?.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "6"), .init(name: "language", value: "en"), .init(name: "format", value: "json")]
        guard let url = parts?.url else { throw URLError(.badURL) }
        return try Self.places(from: await WebData.get(url))
    }

    static func places(from data: Data) throws -> [WeatherPlace] {
        struct Answer: Decodable {
            struct Place: Decodable { let name: String, latitude: Double, longitude: Double, country: String?, admin1: String? }
            let results: [Place]?
        }
        return try JSONDecoder().decode(Answer.self, from: data).results?.map { place in
            WeatherPlace(name: place.name, region: [place.admin1 == place.name ? nil : place.admin1, place.country].compactMap(\.self).joined(separator: ", "), latitude: place.latitude, longitude: place.longitude)
        } ?? []
    }

    static func forecast(from data: Data) throws -> Forecast {
        struct Answer: Decodable {
            struct Current: Decodable { let temperature_2m: Double, apparent_temperature: Double, relative_humidity_2m: Double, is_day: Int, weather_code: Int, wind_speed_10m: Double }
            struct Hourly: Decodable { let time: [Double], temperature_2m: [Double?], weather_code: [Int?], precipitation_probability: [Double?], is_day: [Int?] }
            struct Daily: Decodable { let time: [Double], weather_code: [Int?], temperature_2m_max: [Double?], temperature_2m_min: [Double?], precipitation_probability_max: [Double?], sunrise: [Double?], sunset: [Double?] }
            let timezone: String, current: Current, hourly: Hourly, daily: Daily
        }
        let all = try JSONDecoder().decode(Answer.self, from: data), now = all.current, hourly = all.hourly, daily = all.daily
        func at<Value>(_ list: [Value?], _ index: Int) -> Value? { list.indices.contains(index) ? list[index] : nil }
        func day(_ time: Double??) -> Date? { time.flatMap(\.self).map(Date.init(timeIntervalSince1970:)) }
        return Forecast(
            now: .init(temperature: now.temperature_2m, feels: now.apparent_temperature, humidity: now.relative_humidity_2m / 100, wind: now.wind_speed_10m, sky: Sky(code: now.weather_code), isDay: now.is_day == 1),
            hours: hourly.time.indices.compactMap { index in
                guard let temperature = at(hourly.temperature_2m, index), let code = at(hourly.weather_code, index) else { return nil }
                return .init(date: Date(timeIntervalSince1970: hourly.time[index]), temperature: temperature, sky: Sky(code: code), isDay: at(hourly.is_day, index) != 0, rain: (at(hourly.precipitation_probability, index) ?? 0) / 100)
            },
            days: daily.time.indices.compactMap { index in
                guard let high = at(daily.temperature_2m_max, index), let low = at(daily.temperature_2m_min, index), let code = at(daily.weather_code, index) else { return nil }
                return .init(date: Date(timeIntervalSince1970: daily.time[index]), low: low, high: high, sky: Sky(code: code), rain: (at(daily.precipitation_probability_max, index) ?? 0) / 100)
            },
            sunrise: day(daily.sunrise.first), sunset: day(daily.sunset.first), zone: TimeZone(identifier: all.timezone) ?? .current)
    }
}

enum WeatherText {
    /// In the unit that the user has set in macOS.
    static func temperature(_ celsius: Double, locale: Locale = .current) -> String {
        Measurement(value: celsius, unit: UnitTemperature.celsius).formatted(.measurement(width: .narrow, usage: .weather, hidesScaleName: true, numberFormatStyle: .number.precision(.fractionLength(0))).locale(locale))
    }

    static func wind(_ speed: Double, locale: Locale = .current) -> String {
        Measurement(value: speed, unit: UnitSpeed.kilometersPerHour).formatted(.measurement(width: .abbreviated, usage: .general, numberFormatStyle: .number.precision(.fractionLength(0))).locale(locale))
    }

    static func hour(_ date: Date, zone: TimeZone) -> String {
        var style = Date.FormatStyle.dateTime.hour()
        style.timeZone = zone
        return date.formatted(style)
    }

    static func day(_ date: Date, zone: TimeZone, now: Date) -> String {
        var calendar = Calendar.current
        calendar.timeZone = zone
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated)
        style.timeZone = zone
        return date.formatted(style)
    }
}

/// The weather at one place that the user has named. macOS is never asked where the Mac is.
@MainActor
@Observable
public final class WeatherStore {
    let settings: AppSettings
    private(set) var place: WeatherPlace?
    private(set) var forecast: Forecast?
    private(set) var isStale = false
    /// The user is choosing a place, for the first time or another one.
    private(set) var isChoosing: Bool
    var query = "" { didSet { if query != oldValue { search() } } }
    private(set) var results: [WeatherPlace] = []
    private(set) var isSearching = false

    /// For the closed notch.
    var onNotch: Forecast? { settings.weatherOnNotch ? forecast : nil }

    @ObservationIgnored private let source: any WeatherSource
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var searching: Task<Void, Never>?
    @ObservationIgnored private var isInView = false
    @ObservationIgnored private var loadedAt: ContinuousClock.Instant?
    private static let life = Duration.seconds(900)

    public convenience init(settings: AppSettings) { self.init(settings: settings, source: OpenMeteo()) }

    init(settings: AppSettings, source: any WeatherSource) {
        (self.settings, self.source) = (settings, source)
        let place = settings.weatherPlace.flatMap { try? JSONDecoder().decode(WeatherPlace.self, from: $0) }
        (self.place, isChoosing) = (place, place == nil)
    }

    func setInView(_ inView: Bool) {
        isInView = inView
        if !inView, place != nil, isChoosing { (isChoosing, query) = (false, "") }
        follow()
    }

    private func follow() {
        guard place != nil, isInView || settings.weatherOnNotch else {
            following?.cancel()
            following = nil
            return
        }
        guard following == nil else { return }
        following = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let age = loadedAt.map { ContinuousClock.now - $0 }
                if age.map({ $0 >= Self.life }) ?? true { await load() }
                // After an error sooner.
                let wait = isStale ? .seconds(60) : Self.life - (loadedAt.map { ContinuousClock.now - $0 } ?? .zero)
                try? await Task.sleep(for: max(wait, .seconds(5)), tolerance: .seconds(20))
            }
        }
    }

    func load() async {
        guard let place else { return }
        do {
            let new = try await source.forecast(for: place)
            guard place == self.place else { return }
            (forecast, isStale, loadedAt) = (new, false, .now)
        } catch { if !Task.isCancelled { isStale = true } }
    }

    private func search() {
        searching?.cancel()
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count > 1 else {
            (results, isSearching) = ([], false)
            return
        }
        isSearching = true
        searching = Task {
            do {
                try await Task.sleep(for: .milliseconds(350))
                let found = try await source.find(text)
                try Task.checkCancellation()
                (results, isSearching, isStale) = (found, false, false)
            } catch { if !Task.isCancelled { (results, isSearching, isStale) = ([], false, true) } }
        }
    }

    func perform(_ command: WeatherCommand) {
        switch command {
        case .change: isChoosing = true
        case .choose(let index):
            guard results.indices.contains(index) else { return }
            place = results[index]
            settings.weatherPlace = try? JSONEncoder().encode(results[index])
            (forecast, loadedAt, isChoosing, query) = (nil, nil, false, "")
            following?.cancel()
            following = nil
            follow()
        case .forget:
            (place, forecast, loadedAt, isChoosing, isStale) = (nil, nil, nil, true, false)
            (settings.weatherPlace, settings.weatherOnNotch) = (nil, false)
            follow()
        case .onNotch(let isOn):
            settings.weatherOnNotch = isOn
            follow()
        case .open: AppLink.open("com.apple.weather")
        case .openSource: AppLink.open(page: "https://open-meteo.com/")
        }
    }

    /// Leaves the search without choosing.
    func stay() { if place != nil { (isChoosing, query) = (false, "") } }
}
