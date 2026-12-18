import Foundation

@main struct EsempioChecks {
    static func main() {
        let all = SampleGarment.all
        precondition(Set(all.map(\.id)).count == all.count, "Identificativi ripetuti")
        precondition(all.allSatisfy { Fields.categories.contains($0.category) && Fields.colors.contains($0.color) }, "Categoria o colore sconosciuti")
        for day in SampleDay.allCases {
            let outfit = day.outfit
            print(day.rawValue, "→", outfit.map(\.name).joined(separator: ", "))
            let categories = outfit.map(\.category)
            precondition(categories.contains("Pantaloni") && categories.contains("Scarpe"), "Outfit incompleto: \(day.rawValue)")
            precondition(categories.contains { ["Maglieria", "Camicie", "Magliette"].contains($0) }, "Manca la parte sopra: \(day.rawValue)")
        }
        let rain = SampleDay.rain.outfit.map(\.name)
        precondition(rain.contains("Trench impermeabile"), "Con la pioggia serve il trench")
        precondition(!SampleDay.warm.outfit.contains { $0.category == "Capispalla" || $0.category == "Maglieria" }, "Troppo pesante per il caldo")
        precondition(Set(SampleDay.allCases.map { Set($0.outfit.map(\.id)) }).count == 3, "Le tre giornate devono dare outfit diversi")
        print("OK · Armadio di esempio")
    }
}
