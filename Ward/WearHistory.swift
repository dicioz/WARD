import Foundation

/// Regole dello storico, senza SwiftData: verificabili con Verification/WearHistoryChecks.swift.
struct WearRecord: Equatable {
    let day: Date
    let garments: [UUID]
    var outfit: UUID?
}

enum WearHistory {
    /// Ogni voce del diario vale per un giorno di calendario.
    static func day(_ date: Date, calendar: Calendar = .current) -> Date { calendar.startOfDay(for: date) }

    /// Elimina i duplicati mantenendo l'ordine.
    static func unique(_ ids: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }

    static func uniqueDays(_ days: [Date]) -> [Date] {
        var seen = Set<Date>()
        return days.filter { seen.insert($0).inserted }
    }

    static func lastWorn(_ id: UUID, in records: [WearRecord]) -> Date? {
        records.lazy.filter { $0.garments.contains(id) }.map(\.day).max()
    }

    /// Numero di giorni distinti in cui il capo è stato indossato.
    static func count(_ id: UUID, in records: [WearRecord], calendar: Calendar = .current) -> Int {
        Set(records.filter { $0.garments.contains(id) }.map { day($0.day, calendar: calendar) }).count
    }

    static func count(outfit: UUID, in records: [WearRecord], calendar: Calendar = .current) -> Int {
        Set(records.filter { $0.outfit == outfit }.map { day($0.day, calendar: calendar) }).count
    }

    /// Vero se in quel giorno sono già stati segnati tutti i capi indicati.
    static func covers(_ ids: [UUID], on date: Date, in records: [WearRecord], calendar: Calendar = .current) -> Bool {
        guard !ids.isEmpty else { return false }
        let target = day(date, calendar: calendar)
        let worn = Set(records.filter { day($0.day, calendar: calendar) == target }.flatMap(\.garments))
        return Set(ids).isSubset(of: worn)
    }

    /// Stessa combinazione di capi, a prescindere dall'ordine.
    static func sameOutfit(_ a: [UUID], _ b: [UUID]) -> Bool { !a.isEmpty && Set(a) == Set(b) }

    /// Nome proposto per un outfit nuovo, a partire dai nomi dei capi.
    static func suggestedName(_ titles: [String], limit: Int = 40) -> String {
        let names = titles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard let first = names.first else { return "Outfit" }
        var result = first
        for (index, name) in names.enumerated().dropFirst() {
            let next = result + " + " + name
            if next.count > limit {
                let rest = names.count - index
                return result + (rest == 1 ? " + 1 altro" : " + altri \(rest)")
            }
            result = next
        }
        return result
    }
}
