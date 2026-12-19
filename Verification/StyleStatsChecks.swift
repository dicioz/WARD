import Foundation

// Controlli delle regole di "Il tuo stile": swiftc Ward/WearHistory.swift Ward/StyleStats.swift Verification/StyleStatsChecks.swift
@main enum StyleStatsChecks {
    static var failures = 0

    static func expect(_ condition: Bool, _ message: String) {
        if !condition { failures += 1; print("ERRORE: \(message)") }
    }

    static func main() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 10))!
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: now))! }
        let shirt = UUID(), jeans = UUID(), coat = UUID(), fresh = UUID(), old = UUID()
        let records = [
            WearRecord(day: day(0), garments: [shirt, jeans]),
            WearRecord(day: day(0), garments: [shirt]),
            WearRecord(day: day(3), garments: [shirt, jeans, jeans]),
            WearRecord(day: day(40), garments: [coat, jeans]),
        ]

        let start = StyleStats.Period.month.start(now: now, calendar: calendar)
        expect(start == day(29), "30 giorni comprende oggi e i 29 precedenti")
        let recent = StyleStats.records(records, since: start)
        expect(recent.count == 3, "la voce di 40 giorni fa resta fuori dai 30 giorni")

        let shares = StyleStats.colorShares(recent, colors: [shirt: "Bianco", jeans: "Indaco", coat: "Nero"])
        expect(shares.map(\.name) == ["Bianco", "Indaco"], "colori ordinati dal più indossato: \(shares.map(\.name))")
        expect(abs(shares[0].share - 0.6) < 0.0001, "la camicia pesa 3 voci su 5")
        expect(StyleStats.colorShares(recent, colors: [shirt: "Non specificato"]).isEmpty, "senza colore non si conta")

        let top = StyleStats.mostWorn(records, calendar: calendar)
        expect(top.first?.id == jeans && top.first?.days == 3, "i jeans escono in 3 giorni distinti")
        expect(top.first { $0.id == shirt }?.days == 2, "due voci nello stesso giorno contano una volta")
        expect(StyleStats.mostWorn(records, limit: 1, calendar: calendar).count == 1, "limite rispettato")

        let wardrobe = [(id: shirt, created: day(100)), (id: coat, created: day(100)), (id: fresh, created: day(2)), (id: old, created: day(60))]
        let forgotten = StyleStats.forgotten(wardrobe, records: records, now: now, calendar: calendar)
        expect(forgotten == [old, coat], "mai messo da 60 giorni, poi il cappotto di 40 giorni fa: \(forgotten)")
        expect(!forgotten.contains(fresh), "un capo aggiunto due giorni fa non è dimenticato")

        let month = StyleStats.month(of: now, records: records, garments: [shirt, jeans, coat, fresh], calendar: calendar)
        expect(month.loggedDays == 2, "dicembre ha due giorni registrati")
        expect(month.favorite == jeans || month.favorite == shirt, "il preferito del mese è tra i capi indossati")
        expect(month.favoriteDays == 2, "il preferito esce due giorni")
        expect(month.unworn == 2, "cappotto e capo nuovo non sono usciti a dicembre")

        expect(StyleStats.swatches["Nero"] != nil && StyleStats.swatches["Altro"] != nil, "ogni colore ha una tinta")

        if failures == 0 { print("OK · Il tuo stile") } else { exit(1) }
    }
}
