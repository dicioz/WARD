import Foundation

@main enum WearHistoryChecks {
    static func main() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ day: Int, hour: Int = 9) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
        }
        let shirt = UUID(), trousers = UUID(), coat = UUID()
        precondition(WearHistory.unique([shirt, trousers, shirt, coat, trousers]) == [shirt, trousers, coat])
        precondition(WearHistory.day(date(10, hour: 23), calendar: calendar) == date(10, hour: 0))
        precondition(WearHistory.uniqueDays([date(3), date(1), date(3)]) == [date(3), date(1)])

        let outfit = UUID()
        let records = [
            WearRecord(day: date(1, hour: 0), garments: [shirt, trousers], outfit: outfit),
            WearRecord(day: date(8, hour: 0), garments: [shirt]),
            WearRecord(day: date(8, hour: 0), garments: [shirt, coat], outfit: outfit),
            WearRecord(day: date(12, hour: 0), garments: [trousers])
        ]
        precondition(WearHistory.lastWorn(shirt, in: records) == date(8, hour: 0))
        precondition(WearHistory.lastWorn(trousers, in: records) == date(12, hour: 0))
        precondition(WearHistory.lastWorn(UUID(), in: records) == nil)
        precondition(WearHistory.count(shirt, in: records, calendar: calendar) == 2)
        precondition(WearHistory.count(outfit: outfit, in: records, calendar: calendar) == 2)
        precondition(WearHistory.covers([shirt, coat], on: date(8, hour: 18), in: records, calendar: calendar))
        precondition(!WearHistory.covers([shirt, trousers], on: date(8), in: records, calendar: calendar))
        precondition(!WearHistory.covers([], on: date(8), in: records, calendar: calendar))
        precondition(!WearHistory.covers([trousers], on: date(13), in: records, calendar: calendar))

        precondition(WearHistory.sameOutfit([shirt, trousers], [trousers, shirt]))
        precondition(!WearHistory.sameOutfit([shirt], [shirt, coat]))
        precondition(!WearHistory.sameOutfit([], []))

        precondition(WearHistory.suggestedName([]) == "Outfit")
        precondition(WearHistory.suggestedName([" ", "Camicia"]) == "Camicia")
        precondition(WearHistory.suggestedName(["Camicia", "Jeans"]) == "Camicia + Jeans")
        precondition(WearHistory.suggestedName(["Camicia bianca", "Jeans dritti", "Piumino lungo"]) == "Camicia bianca + Jeans dritti + 1 altro")
        precondition(WearHistory.suggestedName(["Camicia bianca di lino", "Jeans dritti", "Piumino", "Stivali"]) == "Camicia bianca di lino + Jeans dritti + altri 2")
        print("OK · giorni, ultimo utilizzo, conteggi, duplicati, outfit uguali e nomi proposti")
    }
}
