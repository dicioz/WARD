import CoreLocation
import SwiftData
import SwiftUI

final class SeasonLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var coordinates: ForecastCoordinates?
    @Published private(set) var note: String?
    @Published private(set) var locating = false
    @Published private(set) var accessDenied = false
    private var manager: CLLocationManager?
    private var awaitingAuthorization = false
    private var updatedAt: Date?

    var latitude: Double? { coordinates?.latitude }

    func request(prompt: Bool = true, refresh: Bool = false) {
        let service = manager ?? CLLocationManager()
        manager = service
        service.delegate = self
        service.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        switch service.authorizationStatus {
        case .notDetermined:
            guard prompt, !locating else { return }
            awaitingAuthorization = true
            locating = true
            service.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            guard !locating, refresh || updatedAt.map({ abs($0.timeIntervalSinceNow) >= 900 }) != false else { return }
            accessDenied = false
            locating = true
            note = nil
            service.requestLocation()
        default:
            fallback(denied: true)
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {
            awaitingAuthorization = false
            fallback(denied: true)
        } else if manager.authorizationStatus == .notDetermined {
            if !awaitingAuthorization { fallback() }
        } else if awaitingAuthorization {
            awaitingAuthorization = false
            manager.requestLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last, last.horizontalAccuracy >= 0,
              abs(last.timestamp.timeIntervalSinceNow) <= 900,
              CLLocationCoordinate2DIsValid(last.coordinate) else { fallback(); return }
        coordinates = ForecastCoordinates(latitude: last.coordinate.latitude, longitude: last.coordinate.longitude)
        updatedAt = .now
        locating = false
        accessDenied = false
        note = nil
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { fallback() }

    private func fallback(denied: Bool = false) {
        coordinates = nil
        updatedAt = nil
        locating = false
        accessDenied = denied
        note = denied ? "Posizione non autorizzata. WARD usa la stima offline." : "Posizione non disponibile. WARD usa la stima offline."
    }
}

struct LiveWeatherSettings: View {
    @Binding var enabled: Bool
    @ObservedObject var location: SeasonLocation

    var body: some View {
        Toggle("Meteo in tempo reale", isOn: $enabled)
            .onChange(of: enabled) { _, enabled in
                if enabled { location.request() }
            }
        Text("WARD condivide la posizione approssimativa con Open-Meteo per ottenere il meteo. Messaggi, foto e capi restano sul tuo iPhone.")
            .font(.footnote).foregroundStyle(Color.inkSecondary)
        if enabled, location.coordinates == nil {
            if location.locating {
                ProgressView("Ricerca della posizione")
            } else {
                if let note = location.note { Notice(text: Text(note)) }
                if location.accessDenied, let settings = URL(string: UIApplication.openSettingsURLString) {
                    Link("Apri Impostazioni", destination: settings)
                } else {
                    Button("Usa la mia posizione", systemImage: "location") { location.request(refresh: true) }
                }
            }
        }
    }
}

struct LiveWeatherCredit: View {
    var body: some View {
        Text("Dati [Open-Meteo](https://open-meteo.com/) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) · riepilogo WARD")
            .font(.footnote).foregroundStyle(Color.inkSecondary)
    }
}

extension Profile {
    var manualWeather: LocalWeatherSlotProvider.ManualWeather? {
        guard let day = weatherDay, let degrees = weatherDegrees, let raw = weatherSky, let sky = Sky(rawValue: raw) else { return nil }
        return .init(day: day, weather: .init(degrees: degrees, sky: sky))
    }
}

extension Garment {
    var outfitPiece: OutfitPiece {
        OutfitPiece(id: uuid, category: category, description: name + " " + fabric, worn: lastWorn,
                    color: color, name: title)
    }
}

struct WeatherEditor: View {
    let profile: Profile?
    @ObservedObject var location: SeasonLocation
    @Binding var liveWeatherEnabled: Bool
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var degrees: Int
    @State private var sky: Sky
    @State private var manual: Bool
    @State private var failed = false

    init(profile: Profile?, location: SeasonLocation, liveWeatherEnabled: Binding<Bool>, initial: DailyWeather? = nil) {
        self.profile = profile
        self.location = location
        _liveWeatherEnabled = liveWeatherEnabled
        let manual = profile?.manualWeather.flatMap { Calendar.current.isDateInToday($0.day) ? $0.weather : nil }
        let weather = initial ?? manual ?? DailyWeather.seasonal(on: .now, latitude: location.latitude)
        _degrees = State(initialValue: weather.degrees)
        _sky = State(initialValue: weather.sky)
        _manual = State(initialValue: manual != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LiveWeatherSettings(enabled: $liveWeatherEnabled, location: location)
                } header: {
                    Text("Aggiornamento automatico")
                }
                if profile != nil {
                    Toggle("Imposta il meteo per oggi", isOn: $manual)
                }
                if manual {
                    Stepper("Temperatura: \(degrees) °C", value: $degrees, in: -50...55)
                    Picker("Condizione", selection: $sky) {
                        ForEach(Sky.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Text("Vale solo per oggi e ha la precedenza sul meteo automatico.")
                        .font(.footnote).foregroundStyle(Color.inkSecondary)
                } else if !liveWeatherEnabled {
                    let estimate = DailyWeather.seasonal(on: .now, latitude: location.latitude)
                    LabeledContent {
                        Text("\(estimate.degrees) °C · \(estimate.sky.rawValue)").foregroundStyle(Color.ink)
                    } label: {
                        Text("Stima stagionale")
                    }
                    Text("Stima offline basata sul mese. Senza posizione usa un clima temperato dell’emisfero nord.")
                        .font(.footnote).foregroundStyle(Color.inkSecondary)
                    Button("Adatta alla mia posizione", systemImage: "location") { location.request() }
                    if let note = location.note { Notice(text: Text(note)) }
                }
            }
                .navigationTitle("Meteo").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } }
                    if let profile {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Salva") {
                                profile.weatherDay = manual ? .now : nil
                                profile.weatherDegrees = manual ? degrees : nil
                                profile.weatherSky = manual ? sky.rawValue : nil
                                do { try context.save(); dismiss() } catch { context.rollback(); failed = true }
                            }
                        }
                    }
                }.alert("Meteo non salvato", isPresented: $failed) { Button("OK") {} }
        }
    }
}
