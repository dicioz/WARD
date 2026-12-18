import Foundation

@main
enum DialogueChecks {
    static func main() async {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
        }
        func missing(_ outcome: OutfitDialogue.Outcome, _ expected: [OutfitDialogue.Detail]) {
            guard case .clarify(let question) = outcome else { preconditionFailure("La chat deve chiedere un chiarimento") }
            precondition(question.missing == expected, question.text)
        }
        func query(_ outcome: OutfitDialogue.Outcome) -> OutfitQueryContext {
            guard case .recommend(let query) = outcome else { preconditionFailure("La richiesta è completa") }
            return query
        }

        let now = date(4, 10)
        var vague = OutfitDialogue()
        missing(vague.receive("Cosa mi metto? Preferisco il blu", now: now, calendar: calendar), [.occasion, .when, .whereTo])
        missing(vague.receive("Per un caffè", now: now, calendar: calendar), [.when, .whereTo])
        missing(vague.receive("Domani", now: now, calendar: calendar), [.whereTo])
        let outdoor = query(vague.receive("In terrazza", now: now, calendar: calendar))
        precondition(outdoor.occasion == .coffee && outdoor.colors == ["blu"] && outdoor.setting == .outdoors)
        precondition(outdoor.start == date(5, 8))
        let moved = query(vague.receive("Facciamo alle 18:30", now: now, calendar: calendar))
        precondition(moved.start == date(5, 18, 30) && moved.occasion == .coffee)

        var local = OutfitDialogue()
        let office = query(local.receive("Domani mattina in ufficio, qualcosa di comodo", now: now, calendar: calendar))
        precondition(office.occasion == .office && office.setting == .indoors && office.practical.contains(.comfortable))
        missing(local.receive("Invece ho un matrimonio", now: now, calendar: calendar), [.when, .whereTo])
        let wedding = query(local.receive("Il 18 dicembre alle 21 al ristorante", now: now, calendar: calendar))
        precondition(wedding.occasion == .ceremony && wedding.style == .elegant && wedding.start == date(18, 21))

        var immediate = OutfitDialogue()
        missing(immediate.receive("Esco adesso per un caffè", now: now, calendar: calendar), [.whereTo])
        let cafe = query(immediate.receive("Al ristorante", now: now, calendar: calendar))
        precondition(cafe.occasion == .coffee && cafe.setting == .indoors && cafe.window == .now)
        var shortTime = OutfitDialogue()
        missing(shortTime.receive("Caffè a casa", now: now, calendar: calendar), [.when])
        precondition(query(shortTime.receive("21", now: now, calendar: calendar)).start == date(4, 21))

        var broadTime = OutfitDialogue()
        let forcedHour = OutfitInterpretation(timeQuote: "Domattina", normalizedTime: "domani alle 10:00")
        let morning = query(broadTime.receive("Domattina per un caffè a casa", interpreted: forcedHour, now: now, calendar: calendar))
        precondition(morning.window == .future(DateInterval(start: date(5, 6), end: date(5, 12))))

        var relative = OutfitDialogue()
        missing(relative.receive("Tra un’ora esco per un caffè", now: now, calendar: calendar), [.whereTo])
        precondition(query(relative.receive("Al parco", now: date(4, 10, 4), calendar: calendar)).start == date(4, 11))

        let message = "Sul fare della sera presentano le mie foto, in una galleria a Bologna"
        let interpretation = OutfitInterpretation(timeQuote: "Sul fare della sera", normalizedTime: "stasera",
                                                  occasion: "presentano le mie foto", category: .dinner, venue: "una galleria",
                                                  destination: "Bologna", setting: .indoors, style: .smart)
        var semantic = OutfitDialogue()
        let opening = query(semantic.receive(message, interpreted: interpretation, now: now, calendar: calendar))
        precondition(opening.occasionName == "presentano le mie foto" && opening.venue == "una galleria")
        precondition(opening.destination == "Bologna" && opening.setting == .indoors && opening.start == date(4, 18))
        let forecast = await LocalWeatherSlotProvider(calendar: calendar).current(at: opening.start)
        let piece = OutfitPiece(id: UUID(), category: "Camicie", description: "Camicia in cotone", worn: nil)
        let options = AskedOutfits.suggest([piece], query: opening, weather: forecast, calendar: calendar)
        precondition(options.first?.id == [piece.id] && options.first?.reason.contains("una galleria") == true)

        var grounded = OutfitDialogue()
        let invented = OutfitInterpretation(timeQuote: "domani", normalizedTime: "domani", occasion: "gala", category: .ceremony,
                                             venue: "teatro", destination: "Parigi", setting: .indoors)
        missing(grounded.receive("Aiutami a scegliere", interpreted: invented, now: now, calendar: calendar), [.occasion, .when, .whereTo])
        let delegated = query(grounded.receive("Fai tu", now: now, calendar: calendar))
        precondition(delegated.window == .now && delegated.occasion == .everyday)
        precondition(query(grounded.receive("Senza tacchi", now: now, calendar: calendar)).practical.contains(.noHeels))
        var falseTime = OutfitDialogue()
        let mistaken = OutfitInterpretation(timeQuote: "presentare un prototipo", normalizedTime: "domani alle 20",
                                            occasion: "presentare un prototipo", category: .office, preferences: ["comodo"])
        missing(falseTime.receive("Devo presentare un prototipo", interpreted: mistaken, now: now, calendar: calendar), [.when, .whereTo])
        print("OK · chiarimenti mirati, memoria, frasi nuove, preferenze, orari e capi reali")
    }
}
