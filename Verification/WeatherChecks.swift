import Foundation

@main
enum WeatherChecks {
    static func main() async throws {
        let payload = Data("""
        {
          "current": {"time":900,"temperature_2m":13.6,"weather_code":61,"rain":0.2,"showers":0},
          "hourly": {
            "time":[0,3600,7200,10800], "temperature_2m":[14,12,8,7],
            "weather_code":[0,2,61,80], "rain":[0,0,1.4,0], "showers":[0,0,0,0.2],
            "precipitation_probability":[0,10,80,40]
          }
        }
        """.utf8)
        func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let forecast = try JSONDecoder().decode(OpenMeteoForecast.self, from: payload)
        let current = forecast.current(at: date(900))
        precondition(current?.source == .openMeteo && current?.currentSky == .rain && current?.average == 13.6)
        precondition(forecast.current(at: date(4_000)) == nil)

        let interval = DateInterval(start: date(1800), end: date(9000))
        let hourly = forecast.hourly(in: interval) { _ in nil }
        precondition(hourly?.source == .openMeteo && hourly?.rain == true)
        precondition(hourly?.minimum == 8 && hourly?.maximum == 14 && hourly?.average == 11.5)
        precondition(hourly?.firstRain == date(3600) && hourly?.maximumHourlyPrecipitationChance == 80)
        let description = hourly?.description(for: .future(interval), calendar: utc) ?? ""
        precondition(description.contains("01:00") && description.contains("80%"))
        let dry = DateInterval(start: date(1800), end: date(3600))
        precondition(forecast.hourly(in: dry) { _ in nil }?.rain == false)
        let unsupported = DateInterval(start: date(1800), end: date(11000))
        precondition(forecast.hourly(in: unsupported) { _ in nil } == nil)

        let local = LocalWeatherSlotProvider(manual: .init(day: date(1800), weather: .init(degrees: 20, sky: .clear)),
                                             calendar: utc)
        let combined = forecast.hourly(in: interval) { instant in
            instant < date(3600) ? local.manualSample(at: instant) : nil
        }
        precondition(combined?.source == .manualAndForecast && combined?.maximum == 20)
        let offline = OpenMeteoWeatherSlotProvider(coordinates: nil, local: local)
        let manual = await offline.current(at: date(900))
        let seasonal = await offline.current(at: date(86_400))
        precondition(manual.source == .manual && manual.average == 20)
        precondition(seasonal.source == .seasonal && seasonal.rain == nil)

        let rome = ForecastCoordinates(latitude: 41.9028, longitude: 12.4964)
        precondition(rome.latitude == 41.9 && rome.longitude == 12.5)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [UnavailableWeather.self]
        let unavailable = OpenMeteoWeatherSlotProvider(coordinates: rome, local: .init(calendar: utc),
                                                      client: OpenMeteoClient(session: URLSession(configuration: configuration)))
        let offlineRange = await unavailable.hourly(in: interval)
        precondition(offlineRange.source == .seasonal)
        print("OK · condizioni attuali, statistiche orarie, fascia di pioggia, coordinata approssimata e fallback")

        if CommandLine.arguments.contains("--live") {
            let provider = OpenMeteoWeatherSlotProvider(coordinates: rome, local: .init(calendar: utc))
            let now = Date.now
            let current = await provider.current(at: now)
            let range = DateInterval(start: now.addingTimeInterval(3600), duration: 7200)
            let forecast = await provider.hourly(in: range)
            precondition(current.source == .openMeteo && forecast.source == .openMeteo)
            precondition(forecast.minimum <= forecast.average && forecast.average <= forecast.maximum)
            print("OK · risposta HTTPS Open-Meteo per Roma con meteo attuale e previsione oraria")
        }
    }
}

private final class UnavailableWeather: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}
