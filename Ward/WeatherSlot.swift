import Foundation

struct WeatherSlotSummary {
    enum Source: String {
        case manual = "Meteo inserito da te"
        case seasonal = "Stima stagionale offline"
        case mixed = "Meteo inserito e stima offline"
        case openMeteo = "Dati Open-Meteo"
        case manualAndForecast = "Meteo inserito e dati Open-Meteo"

        var usesLiveWeather: Bool { self == .openMeteo || self == .manualAndForecast }
    }

    struct Sample {
        let date: Date
        let degrees: Double
        let rain: Bool?
        let source: Source
        var precipitationChance: Int? = nil
        var currentSky: Sky? = nil
    }

    let minimum: Double
    let maximum: Double
    let average: Double
    let source: Source
    let rain: Bool?
    let firstRain: Date?
    let maximumHourlyPrecipitationChance: Int?
    let currentSky: Sky?
    private let firstRainSource: Source?
    private let startDegrees: Double
    private let endDegrees: Double

    init(first: Sample, remaining: [Sample] = [], until end: Date? = nil) {
        let samples = [first] + remaining
        let temperatures = samples.map(\.degrees)
        minimum = temperatures.min() ?? first.degrees
        maximum = temperatures.max() ?? first.degrees
        if samples.allSatisfy({ $0.source == first.source }) {
            source = first.source
        } else {
            source = samples.contains(where: { $0.source.usesLiveWeather }) ? .manualAndForecast : .mixed
        }
        let wet = samples.first { $0.rain == true }
        firstRain = wet?.date
        firstRainSource = wet?.source
        maximumHourlyPrecipitationChance = samples.compactMap(\.precipitationChance).max()
        currentSky = first.currentSky
        rain = wet != nil ? true : samples.allSatisfy { $0.rain == false } ? false : nil
        startDegrees = first.degrees
        endDegrees = samples.last?.degrees ?? first.degrees
        if let end, end > first.date {
            let ends = remaining.map(\.date) + [end]
            let degreeSeconds = zip(samples, ends).reduce(0.0) { total, entry in
                total + entry.0.degrees * entry.1.timeIntervalSince(entry.0.date)
            }
            average = degreeSeconds / end.timeIntervalSince(first.date)
        } else {
            average = first.degrees
        }
    }

    func description(for window: OutfitQueryContext.Window, calendar: Calendar) -> String {
        let temperature: String
        switch window {
        case .now:
            temperature = "\(degrees(average)) °C"
        case .future:
            temperature = "\(degrees(startDegrees))° → \(degrees(endDegrees)) °C · min \(degrees(minimum))°, max \(degrees(maximum))°, media \(degrees(average))°"
        }
        var precipitation: String
        switch rain {
        case true?:
            if case .future = window, let firstRain {
                if firstRainSource?.usesLiveWeather == true {
                    precipitation = "possibile pioggia verso le \(OutfitLanguage.hour(firstRain, calendar: calendar))"
                } else if source == .mixed || source == .manualAndForecast {
                    precipitation = "pioggia indicata dalle \(OutfitLanguage.hour(firstRain, calendar: calendar)) · dati parziali"
                } else {
                    precipitation = "pioggia indicata per la fascia"
                }
            } else {
                precipitation = "pioggia"
            }
        case false?:
            precipitation = source.usesLiveWeather && window != .now ? "pioggia non prevista" : "pioggia assente"
        case nil:
            // La stima stagionale non dice nulla sulla pioggia: meglio tacere.
            if source == .seasonal { return temperature }
            precipitation = "pioggia non indicata"
        }
        if let chance = maximumHourlyPrecipitationChance {
            precipitation += " · probabilità oraria max. di precipitazioni \(chance)%"
        }
        return temperature + " · " + precipitation
    }

    private func degrees(_ value: Double) -> Int { Int(value.rounded()) }
}

protocol WeatherSlotProvider: Sendable {
    func current(at date: Date) async -> WeatherSlotSummary
    func hourly(in interval: DateInterval) async -> WeatherSlotSummary
}

extension WeatherSlotProvider {
    func weather(for query: OutfitQueryContext) async -> WeatherSlotSummary {
        switch query.window {
        case .now: return await current(at: query.requestedAt)
        case .future(let interval): return await hourly(in: interval)
        }
    }
}

struct LocalWeatherSlotProvider: WeatherSlotProvider {
    struct ManualWeather {
        let day: Date
        let weather: DailyWeather
    }

    var manual: ManualWeather? = nil
    var latitude: Double? = nil
    var calendar = Calendar.current

    func current(at date: Date) async -> WeatherSlotSummary {
        WeatherSlotSummary(first: sample(at: date))
    }

    func hourly(in interval: DateInterval) async -> WeatherSlotSummary {
        var dates: [Date] = []
        var cursor = calendar.dateInterval(of: .hour, for: interval.start)?.end ?? interval.start.addingTimeInterval(3600)
        while cursor < interval.end {
            dates.append(cursor)
            cursor = calendar.dateInterval(of: .hour, for: cursor)?.end ?? cursor.addingTimeInterval(3600)
        }
        return WeatherSlotSummary(first: sample(at: interval.start), remaining: dates.map(sample(at:)), until: interval.end)
    }

    private func sample(at date: Date) -> WeatherSlotSummary.Sample {
        if let manual = manualSample(at: date) { return manual }
        let baseline = DailyWeather.seasonal(on: date, latitude: latitude, calendar: calendar)
        let hour = calendar.component(.hour, from: date)
        // A daily cycle peaking at 15:00, based on the same baseline as Today's outfits.
        let variation = 4 * cos((Double(hour) - 15) * .pi / 12)
        return .init(date: date, degrees: Double(baseline.degrees) + variation, rain: nil, source: .seasonal)
    }

    func manualSample(at date: Date) -> WeatherSlotSummary.Sample? {
        guard let manual, calendar.isDate(manual.day, inSameDayAs: date) else { return nil }
        let rain: Bool? = switch manual.weather.sky {
        case .rain: true
        case .clear, .cloudy: false
        case .wind: nil
        }
        return .init(date: date, degrees: Double(manual.weather.degrees), rain: rain,
                     source: .manual, currentSky: manual.weather.sky)
    }
}
