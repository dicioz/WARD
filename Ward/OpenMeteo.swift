import Foundation

struct ForecastCoordinates: Hashable, Sendable {
    let latitude: Double
    let longitude: Double

    init(latitude: Double, longitude: Double) {
        // Share a grid of about 5 km, including when iOS grants precise location.
        self.latitude = (latitude * 20).rounded() / 20
        self.longitude = (longitude * 20).rounded() / 20
    }
}

struct OpenMeteoWeatherSlotProvider: WeatherSlotProvider {
    let coordinates: ForecastCoordinates?
    let local: LocalWeatherSlotProvider
    var client: OpenMeteoClient = .shared

    func current(at date: Date) async -> WeatherSlotSummary {
        if let manual = local.manualSample(at: date) { return .init(first: manual) }
        if let coordinates, let forecast = await client.forecast(for: coordinates),
           let summary = forecast.current(at: date) { return summary }
        return await local.current(at: date)
    }

    func hourly(in interval: DateInterval) async -> WeatherSlotSummary {
        let coveredByManual = local.manualSample(at: interval.start) != nil
            && local.manualSample(at: interval.end.addingTimeInterval(-1)) != nil
        if !coveredByManual, let coordinates, let forecast = await client.forecast(for: coordinates),
           let summary = forecast.hourly(in: interval, manual: local.manualSample(at:)) { return summary }
        return await local.hourly(in: interval)
    }
}

actor OpenMeteoClient {
    static let shared = OpenMeteoClient()

    private struct Cached {
        let coordinates: ForecastCoordinates
        let fetchedAt: Date
        let forecast: OpenMeteoForecast
    }

    private let session: URLSession
    private var cached: Cached?
    private var requests: [ForecastCoordinates: Task<OpenMeteoForecast?, Never>] = [:]

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 4
            configuration.timeoutIntervalForResource = 6
            configuration.waitsForConnectivity = false
            self.session = URLSession(configuration: configuration)
        }
    }

    func forecast(for coordinates: ForecastCoordinates) async -> OpenMeteoForecast? {
        guard !Task.isCancelled else { return nil }
        if let cached, cached.coordinates == coordinates, abs(cached.fetchedAt.timeIntervalSinceNow) < 600 {
            return cached.forecast
        }
        if let existing = requests[coordinates] { return await existing.value }
        let request = Task { [session] in await Self.fetch(coordinates, session: session) }
        requests[coordinates] = request
        defer { requests[coordinates] = nil }
        let forecast = await request.value
        if let forecast { cached = Cached(coordinates: coordinates, fetchedAt: .now, forecast: forecast) }
        return forecast
    }

    private static func fetch(_ coordinates: ForecastCoordinates, session: URLSession) async -> OpenMeteoForecast? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.open-meteo.com"
        components.path = "/v1/forecast"
        let decimal = Locale(identifier: "en_US_POSIX")
        components.queryItems = [
            .init(name: "latitude", value: String(format: "%.2f", locale: decimal, coordinates.latitude)),
            .init(name: "longitude", value: String(format: "%.2f", locale: decimal, coordinates.longitude)),
            .init(name: "current", value: "temperature_2m,weather_code,rain,showers"),
            .init(name: "hourly", value: "temperature_2m,precipitation_probability,rain,showers,weather_code"),
            .init(name: "timezone", value: "GMT"),
            .init(name: "timeformat", value: "unixtime"),
            .init(name: "forecast_days", value: "10")
        ]
        guard let url = components.url else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            return try JSONDecoder().decode(OpenMeteoForecast.self, from: data)
        } catch {
            return nil
        }
    }
}

struct OpenMeteoForecast: Decodable, Sendable {
    private struct Current: Decodable, Sendable {
        let time: Int
        let temperature: Double?
        let code: Int?
        let rain: Double?
        let showers: Double?

        enum CodingKeys: String, CodingKey {
            case time, rain, showers
            case temperature = "temperature_2m"
            case code = "weather_code"
        }
    }

    private struct Hourly: Decodable, Sendable {
        let time: [Int]
        let temperatures: [Double?]
        let codes: [Int?]?
        let rain: [Double?]?
        let showers: [Double?]?
        let chance: [Int?]?

        enum CodingKeys: String, CodingKey {
            case time, rain, showers
            case temperatures = "temperature_2m"
            case codes = "weather_code"
            case chance = "precipitation_probability"
        }
    }

    private let current: Current?
    private let hourly: Hourly?

    func current(at date: Date) -> WeatherSlotSummary? {
        guard let data = current, let temperature = data.temperature, temperature.isFinite,
              abs(date.timeIntervalSince1970 - Double(data.time)) <= 30 * 60 else { return nil }
        let rain = Self.rain(rainfall: data.rain, showers: data.showers, code: data.code)
        let sky: Sky = rain == true ? .rain : (data.code.map { $0 <= 1 } == true ? .clear : .cloudy)
        return WeatherSlotSummary(first: .init(date: date, degrees: temperature, rain: rain,
                                                source: .openMeteo, currentSky: sky))
    }

    func hourly(in interval: DateInterval,
                manual: (Date) -> WeatherSlotSummary.Sample?) -> WeatherSlotSummary? {
        guard let data = hourly, interval.duration > 0 else { return nil }
        let start = interval.start.timeIntervalSince1970
        let end = interval.end.timeIntervalSince1970
        guard let firstIndex = data.time.lastIndex(where: { Double($0) <= start }) else { return nil }
        var samples: [WeatherSlotSummary.Sample] = []
        for index in firstIndex..<data.time.count {
            let seconds = Double(data.time[index])
            if seconds >= end { break }
            let nextHour = index + 1
            guard start < seconds + 3600, data.time.indices.contains(nextHour),
                  data.time[nextHour] - data.time[index] == 3600 else { return nil }
            let date = Date(timeIntervalSince1970: max(start, seconds))
            if let manual = manual(date) {
                samples.append(manual)
                continue
            }
            guard let temperature = value(data.temperatures, at: index), temperature.isFinite else { return nil }
            // The API timestamps hourly rain and probabilities at the end of the accumulation period.
            let rain = Self.rain(rainfall: value(data.rain, at: nextHour), showers: value(data.showers, at: nextHour),
                                 code: value(data.codes, at: nextHour))
            samples.append(.init(date: date, degrees: temperature, rain: rain, source: .openMeteo,
                                 precipitationChance: value(data.chance, at: nextHour)))
        }
        guard let first = samples.first, let last = samples.last else { return nil }
        let lastHourStart = floor(last.date.timeIntervalSince1970 / 3600) * 3600
        guard lastHourStart + 3600 >= end else { return nil }
        return WeatherSlotSummary(first: first, remaining: Array(samples.dropFirst()), until: interval.end)
    }

    private func value<T>(_ values: [T?]?, at index: Int) -> T? {
        guard let values, values.indices.contains(index) else { return nil }
        return values[index]
    }

    private static func rain(rainfall: Double?, showers: Double?, code: Int?) -> Bool? {
        if (rainfall ?? 0) > 0 || (showers ?? 0) > 0 { return true }
        if let code {
            return (51...67).contains(code) || (80...82).contains(code) || (95...99).contains(code)
        }
        return rainfall != nil && showers != nil ? false : nil
    }
}
