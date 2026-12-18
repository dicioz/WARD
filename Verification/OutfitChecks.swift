import Foundation

@main enum OutfitChecks {
    static func main() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = calendar.date(from: DateComponents(year: 2026, month: 7, day: 15))!
        var sequence = 0
        func piece(_ category: String, _ name: String, worn: Date? = nil) -> OutfitPiece {
            sequence += 1
            return OutfitPiece(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", sequence))!,
                               category: category, description: name, worn: worn)
        }
        let tee = piece("Magliette", "Maglietta in cotone")
        let knit = piece("Maglieria", "Pullover di lana")
        let pants = piece("Pantaloni", "Jeans")
        let coat = piece("Capispalla", "Piumino")
        let shell = piece("Capispalla", "Giacca impermeabile")
        let sandals = piece("Scarpe", "Sandali")
        let boots = piece("Scarpe", "Stivali in gomma")
        let inventory = [tee, knit, pants, coat, shell, sandals, boots]
        func suggest(_ inventory: [OutfitPiece], _ degrees: Int, _ sky: Sky) -> [OutfitSuggestion] {
            let query = OutfitQueryParser(calendar: calendar).parse("Esco adesso", now: today)
            let weather = WeatherSlotSummary(first: .init(date: today, degrees: Double(degrees), rain: sky == .rain, source: .manual, currentSky: sky))
            return AskedOutfits.suggest(inventory, query: query, weather: weather, calendar: calendar).map(\.outfit)
        }
        let cold = suggest(inventory, 13, .cloudy)[0]
        precondition(Set([knit.id, coat.id, pants.id]).isSubset(of: cold.id))
        let hot = suggest(inventory, 27, .clear)[0]
        precondition(hot.id.contains(tee.id) && !hot.id.contains(coat.id) && !hot.id.contains(shell.id))
        let wet = suggest(inventory, 18, .rain)[0]
        precondition(wet.id.contains(shell.id) && wet.id.contains(boots.id) && !wet.id.contains(sandals.id))
        let recent = piece("Magliette", "Cotone", worn: today)
        let old = piece("Magliette", "Cotone", worn: today.addingTimeInterval(-15 * 86400))
        let rotated = suggest([recent, old, pants], 25, .clear)
        precondition(rotated[0].id.contains(old.id) && !rotated[0].id.contains(recent.id))
        precondition(suggest([pants, old, recent], 25, .clear).map(\.id) == rotated.map(\.id))
        precondition(suggest([recent, pants], 25, .clear)[0].id.contains(recent.id))
        let partial = suggest([pants], 13, .cloudy)
        precondition(partial.count == 1 && partial[0].missing.contains("un capo sopra"))
        precondition(suggest([], 20, .clear).isEmpty)
        let dress = piece("Abiti", "Abito estivo")
        let dresses = suggest([dress, pants], 25, .clear)
        precondition(dresses[0].id == [dress.id] && dresses[0].missing == ["un paio di scarpe"])
        let choices = suggest(inventory, 20, .clear)
        precondition((1...3).contains(choices.count) && Set(choices.map(\.id)).count == choices.count)
        let north = DailyWeather.seasonal(on: today, latitude: nil, calendar: calendar)
        let south = DailyWeather.seasonal(on: today, latitude: -44, calendar: calendar)
        precondition(north.degrees > south.degrees && north == DailyWeather.seasonal(on: today, latitude: 44, calendar: calendar))
        print("OK · temperatura, pioggia, rotazione, disponibilità, outfit parziali, varianti e stima stagionale")
    }
}
