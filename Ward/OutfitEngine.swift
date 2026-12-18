import Foundation

enum Sky: String, CaseIterable {
    case clear = "Sereno", cloudy = "Nuvoloso", rain = "Pioggia", wind = "Freddo o vento"

    var symbol: String {
        switch self {
        case .clear: return "sun.max"
        case .cloudy: return "cloud"
        case .rain: return "cloud.rain"
        case .wind: return "wind"
        }
    }
}

struct DailyWeather: Equatable {
    let degrees: Int
    let sky: Sky

    // A seasonal approximation. Latitude is optional and never leaves memory.
    static func seasonal(on date: Date, latitude: Double?, calendar: Calendar = .current) -> Self {
        let month = calendar.component(.month, from: date)
        let latitude = latitude ?? 44
        let peak = latitude < 0 ? 1 : 7
        let distance = min(abs(month - peak), 12 - abs(month - peak))
        let summer = max(6, 32 - abs(latitude) * 0.17)
        let swing = min(40, abs(latitude) * 0.47)
        let temperature = Int((summer - Double(distance) / 6 * swing).rounded())
        return Self(degrees: temperature, sky: temperature < 10 ? .wind : temperature > 22 ? .clear : .cloudy)
    }

    var needsLayer: Bool { degrees < 16 || sky == .wind || sky == .rain }
}
