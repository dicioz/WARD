import Foundation

/// Regole della schermata "Il tuo stile", senza SwiftData né SwiftUI: verificabili con Verification/StyleStatsChecks.swift.
enum StyleStats {
    enum Period: String, CaseIterable, Identifiable {
        case month = "30 giorni"
        case year = "Anno"
        var id: Self { self }
        var days: Int { self == .month ? 30 : 365 }

        /// Il primo giorno compreso nel periodo che finisce oggi.
        func start(now: Date, calendar: Calendar = .current) -> Date {
            let today = calendar.startOfDay(for: now)
            return calendar.date(byAdding: .day, value: -(days - 1), to: today) ?? today
        }
    }

    /// Le voci del diario dal giorno indicato in poi.
    static func records(_ records: [WearRecord], since start: Date) -> [WearRecord] {
        records.filter { $0.day >= start }
    }

    /// Quota di ogni colore tra i capi indossati: ogni capo conta una volta per voce del diario.
    /// I capi senza colore non entrano nel conto. Dal colore più indossato, a parità in ordine alfabetico.
    static func colorShares(_ records: [WearRecord], colors: [UUID: String]) -> [(name: String, share: Double)] {
        var votes: [String: Int] = [:]
        for record in records {
            for id in WearHistory.unique(record.garments) {
                guard let color = colors[id], !color.isEmpty, color != "Non specificato" else { continue }
                votes[color, default: 0] += 1
            }
        }
        let total = Double(votes.values.reduce(0, +))
        guard total > 0 else { return [] }
        return votes.map { (name: $0.key, share: Double($0.value) / total) }
            .sorted { $0.share == $1.share ? $0.name < $1.name : $0.share > $1.share }
    }

    /// I capi indossati nel maggior numero di giorni distinti, con il conteggio.
    static func mostWorn(_ records: [WearRecord], limit: Int = 4, calendar: Calendar = .current) -> [(id: UUID, days: Int)] {
        var days: [UUID: Set<Date>] = [:]
        for record in records {
            let day = WearHistory.day(record.day, calendar: calendar)
            for id in record.garments { days[id, default: []].insert(day) }
        }
        let counted: [(id: UUID, days: Int)] = days.map { entry in (id: entry.key, days: entry.value.count) }
        let sorted = counted.sorted { a, b in a.days == b.days ? a.id.uuidString < b.id.uuidString : a.days > b.days }
        return Array(sorted.prefix(limit))
    }

    /// Capi che non escono da almeno `days` giorni. Un capo mai indossato conta dal giorno in cui è entrato nel guardaroba,
    /// così un acquisto di ieri non risulta dimenticato. Dal più trascurato.
    static func forgotten(_ garments: [(id: UUID, created: Date)], records: [WearRecord], now: Date,
                          days: Int = 30, calendar: Calendar = .current) -> [UUID] {
        let today = calendar.startOfDay(for: now)
        guard let limit = calendar.date(byAdding: .day, value: -days, to: today) else { return [] }
        let idle: [(id: UUID, since: Date)] = garments.compactMap { garment in
            let since = WearHistory.lastWorn(garment.id, in: records) ?? garment.created
            return calendar.startOfDay(for: since) <= limit ? (id: garment.id, since: since) : nil
        }
        return idle.sorted { a, b in a.since == b.since ? a.id.uuidString < b.id.uuidString : a.since < b.since }.map(\.id)
    }

    /// I numeri del riepilogo mensile del diario.
    struct Month: Equatable {
        /// Giorni del mese con almeno una voce.
        var loggedDays: Int
        /// Il capo indossato in più giorni del mese.
        var favorite: UUID?
        var favoriteDays: Int
        /// Capi del guardaroba mai indossati nel mese.
        var unworn: Int
    }

    static func month(of date: Date, records: [WearRecord], garments: [UUID], calendar: Calendar = .current) -> Month {
        let inMonth = records.filter { calendar.isDate($0.day, equalTo: date, toGranularity: .month) }
        let logged = Set(inMonth.map { WearHistory.day($0.day, calendar: calendar) }).count
        let top = mostWorn(inMonth, limit: 1, calendar: calendar).first
        let worn = Set(inMonth.flatMap(\.garments))
        return Month(loggedDays: logged, favorite: top?.id, favoriteDays: top?.days ?? 0,
                     unworn: garments.filter { !worn.contains($0) }.count)
    }

    /// Tinta indicativa di ogni colore di WARD., per barre e legende.
    static let swatches: [String: UInt32] = [
        "Avorio": 0xF2EAD8, "Sabbia": 0xC4A77A, "Oliva": 0x6A6B3B, "Indaco": 0x3B3484, "Nero": 0x1E1E20,
        "Bianco": 0xFAFAFA, "Grigio": 0x8B8B8D, "Marrone": 0x6A4428, "Blu": 0x1F45A0, "Rosso": 0xC21F2A,
        "Rosa": 0xEBB3C2, "Verde": 0x2C7D48, "Giallo": 0xF1CB38, "Viola": 0x6E3C92, "Arancione": 0xE5742A,
        "Beige": 0xDCC9AC, "Bordeaux": 0x7C2236, "Altro": 0xA8A29A
    ]
}
