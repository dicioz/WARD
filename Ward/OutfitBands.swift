import Foundation

/// Regole del costruttore a fasce, senza SwiftData: verificabili con Verification/OutfitBandsChecks.swift.
enum OutfitBand: String, CaseIterable, Identifiable {
    /// Dall’esterno verso l’interno: capospalla, strato sopra la maglia (felpe, maglioni…), maglia, poi gambe e scarpe.
    case outer, layer, top, legs, shoes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .outer: "Capispalla"
        case .layer: "Felpe e maglioni"
        case .top: "Busto"
        case .legs: "Gambe"
        case .shoes: "Scarpe"
        }
    }

    /// Le categorie del guardaroba che finiscono in questa fascia.
    var categories: [String] {
        switch self {
        case .outer: ["Capispalla"]
        case .layer: ["Maglieria"]
        case .top: ["Magliette", "Camicie"]
        case .legs: ["Pantaloni", "Gonne"]
        case .shoes: ["Scarpe"]
        }
    }

    /// Tipi di capo per il filtro, dal più specifico: vince il primo che compare all’inizio di una parola del nome.
    private var kinds: [(name: String, stems: [String])] {
        switch self {
        case .outer: [("Giubbotti", ["giubbott", "giubbin", "bomber", "piumin", "giaccon", "parka", "k-way"]),
                      ("Cappotti", ["cappott"]), ("Blazer", ["blazer"]), ("Gilet", ["gilet"]), ("Giacche", ["giacc"])]
        case .layer: [("Felpe", ["felp", "hoodie", "zip-up"]), ("Maglioni", ["maglion", "pullover", "dolcevit"]),
                      ("Cardigan", ["cardigan"]), ("Overshirt", ["overshirt", "camicion"])]
        case .top: [("Polo", ["polo"]), ("Canotte", ["canott"]), ("Camicie", ["camici", "blus"]),
                    ("Magliette", ["magliett", "t-shirt", "tshirt"])]
        case .legs: [("Tute", ["tuta", "tute", "jogger"]), ("Jeans", ["jeans"]), ("Pantaloncini", ["pantaloncin", "bermuda", "short"]),
                     ("Leggings", ["legging"]), ("Gonne", ["gonn"])]
        case .shoes: [("Sneakers", ["sneaker"]), ("Stivali", ["stival", "anfib"]), ("Sandali", ["sandal"])]
        }
    }

    /// Il tipo con cui il capo compare nel filtro della fascia.
    func kind(name: String, category: String) -> String {
        let words = OutfitBand.words(name)
        if let match = kinds.first(where: { kind in kind.stems.contains { stem in words.contains { $0.hasPrefix(stem) } } }) {
            return match.name
        }
        switch self {
        case .outer: return "Altri"
        case .layer: return "Maglieria"
        case .top: return category == "Camicie" ? "Camicie" : "Magliette"
        case .legs: return category == "Gonne" ? "Gonne" : "Pantaloni"
        case .shoes: return "Scarpe"
        }
    }

    /// Tipi presenti tra i capi, nell’ordine del più numeroso.
    static func kinds(in band: OutfitBand, of garments: [(name: String, category: String)]) -> [String] {
        let counts = Dictionary(grouping: garments.map { band.kind(name: $0.name, category: $0.category) }) { $0 }.mapValues(\.count)
        return counts.keys.sorted { counts[$0]! == counts[$1]! ? $0 < $1 : counts[$0]! > counts[$1]! }
    }

    /// La fascia di un capo, oppure nessuna: abiti, accessori e capi non riconosciuti restano fuori.
    static func band(name: String, category: String) -> OutfitBand? {
        let words = words(name)
        let jumpsuit = words.contains("intera") || words.contains("intero")
        // La tuta va con le gambe anche se è stata messa tra gli abiti, purché non sia una tuta intera.
        if words.contains(where: { $0.hasPrefix("tuta") || $0.hasPrefix("tute") }), !jumpsuit,
           ["Pantaloni", "Abiti", "Altro", ""].contains(category.trimmingCharacters(in: .whitespaces)) {
            return .legs
        }
        if let band = allCases.first(where: { $0.categories.contains(category) }) {
            // Maglie e strati sopra si distinguono dal nome: una felpa tra le magliette resta uno strato,
            // una polo tra la maglieria resta una maglia. Senza indizi decide la categoria.
            guard band == .layer || band == .top else { return band }
            if OutfitBand.layer.matches(words) { return .layer }
            if OutfitBand.top.matches(words) { return .top }
            return band
        }
        // Capi senza categoria: si riconoscono dal nome, se è chiaro.
        guard ["Altro", ""].contains(category.trimmingCharacters(in: .whitespaces)), !jumpsuit else { return nil }
        return allCases.first { $0.matches(words) }
    }

    private func matches(_ words: [String]) -> Bool {
        kinds.contains { $0.stems.contains { stem in words.contains { $0.hasPrefix(stem) } } }
    }

    private static func words(_ name: String) -> [String] {
        name.lowercased().components(separatedBy: CharacterSet.letters.union(CharacterSet(charactersIn: "-")).inverted).filter { !$0.isEmpty }
    }
}
