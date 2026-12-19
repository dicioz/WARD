import Foundation

@main
enum AssistantChecks {
    static func main() async {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
        }
        func future(_ query: OutfitQueryContext, _ start: Date, _ end: Date) {
            precondition(query.window == .future(DateInterval(start: start, end: end)), query.timeLabel(calendar: calendar))
        }

        let now = date(4, 10)
        let parser = OutfitQueryParser(calendar: calendar)
        let coffee = parser.parse("Esco adesso per un caffè", now: now)
        precondition(coffee.window == .now && coffee.occasion == .coffee && coffee.style == .casual)
        let dinner = parser.parse("Stasera cena fuori alle 20:30, elegante senza tacchi, preferisco il blu", now: now)
        future(dinner, date(4, 20, 30), date(4, 23, 30))
        precondition(dinner.occasion == .dinner && dinner.style == .elegant && dinner.colors == ["blu"])
        precondition(dinner.practical.contains(.noHeels))
        let office = parser.parse("Domani mattina vado in ufficio", now: now)
        future(office, date(5, 6), date(5, 12))
        precondition(office.occasion == .office && office.style == .smart)
        future(parser.parse("Oggi pomeriggio", now: date(4, 13)), date(4, 13), date(4, 18))
        future(parser.parse("Dalle 22 alle 2", now: now), date(4, 22), date(5, 2))
        future(parser.parse("Stanotte alle 00:30", now: now), date(5, 0, 30), date(5, 3, 30))
        future(parser.parse("Tra un’ora per un caffè", now: now), date(4, 11), date(4, 14))
        future(parser.parse("Domenica sera", now: now), date(6, 18), date(7, 0))
        future(parser.parse("Domani alle 02:30", now: date(28, 8, month: 3)),
               date(29, 3, 30, month: 3), date(29, 6, 30, month: 3))
        let past = parser.parse("Oggi mattina", now: date(4, 19))
        precondition(past.window == .now && past.timeNote != nil)
        let followUp = parser.parse("Evita il blu e il verde, preferisco il nero e scarpe chiuse", now: now, previous: dinner)
        precondition(followUp.occasion == .dinner && followUp.window == dinner.window)
        precondition(followUp.colors == ["nero"] && followUp.excludedColors == ["blu", "verde"])
        precondition(followUp.practical.isSuperset(of: [.closedShoes, .noHeels]))

        let provider = LocalWeatherSlotProvider(manual: .init(day: now, weather: .init(degrees: 13, sky: .rain)),
                                               calendar: calendar)
        let manual = await provider.weather(for: coffee)
        precondition(manual.source == .manual && manual.average == 13 && manual.rain == true)
        let evening = await provider.weather(for: dinner)
        precondition(evening.minimum == 13 && evening.maximum == 13 && evening.average == 13 && evening.rain == true)
        let seasonal = await provider.weather(for: office)
        precondition(seasonal.source == .seasonal && seasonal.rain == nil)
        precondition(seasonal.minimum < seasonal.average && seasonal.average < seasonal.maximum)
        let overnight = await provider.weather(for: parser.parse("Dalle 22 alle 2", now: now))
        precondition(overnight.source == .mixed && overnight.rain == true)
        let sample = WeatherSlotSummary(
            first: .init(date: date(4, 20, 30), degrees: 12, rain: nil, source: .seasonal),
            remaining: [.init(date: date(4, 21), degrees: 9, rain: nil, source: .seasonal)],
            until: date(4, 22)
        )
        precondition(sample.minimum == 9 && sample.maximum == 12 && sample.average == 10)

        func piece(_ category: String, _ description: String, _ color: String = "") -> OutfitPiece {
            OutfitPiece(id: UUID(), category: category, description: description, worn: nil, color: color)
        }
        let shirt = piece("Camicie", "Camicia di seta", "Nero")
        let knit = piece("Maglieria", "Maglione di lana", "Grigio")
        let trousers = piece("Pantaloni", "Pantaloni sartoriali", "Nero")
        let jeans = piece("Pantaloni", "Jeans", "Blu")
        let shoes = piece("Scarpe", "Mocassini", "Marrone")
        let heels = piece("Scarpe", "Sandali col tacco", "Nero")
        let coat = piece("Capispalla", "Trench impermeabile", "Beige")
        let bag = piece("Accessori", "Borsa", "Bordeaux")
        let items = [shirt, knit, trousers, jeans, shoes, heels, coat, bag]
        let planned = AskedOutfits.suggest(items, query: followUp, weather: manual, calendar: calendar)
        // La terza variante cambierebbe solo la borsa: resta fuori, le proposte sono due e davvero diverse.
        precondition(planned.count == 2 && Set(planned.map { Set($0.id) }).count == 2)
        precondition(planned.allSatisfy { $0.outfit.missing.isEmpty && $0.id.contains(coat.id) && $0.id.contains(shoes.id) })
        precondition(planned.allSatisfy { !$0.id.contains(jeans.id) && !$0.id.contains(heels.id) })
        precondition(planned.first?.id.contains(shirt.id) == true)

        let sparse = AskedOutfits.suggest([shirt, knit], query: coffee, weather: manual, calendar: calendar)
        precondition(sparse.count == 2 && sparse.allSatisfy { $0.outfit.missing.contains("pantaloni o gonna") })
        let lone = AskedOutfits.suggest([piece("Altro", "Capo da classificare")], query: coffee, weather: manual)
        precondition(lone.count == 1 && !lone[0].outfit.missing.isEmpty)
        precondition(AskedOutfits.suggest([], query: coffee, weather: manual).isEmpty)
        print("Verifiche assistente outfit superate")
    }
}
