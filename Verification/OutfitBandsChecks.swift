import Foundation

@main enum OutfitBandsChecks {
    static func main() {
        func band(_ name: String, _ category: String) -> OutfitBand? { OutfitBand.band(name: name, category: category) }
        precondition(band("Maglietta bianca", "Magliette") == .top)
        precondition(band("Camicia di lino", "Camicie") == .top)
        // Felpe, maglioni e simili sono uno strato a parte, sopra la maglia.
        precondition(band("Felpa con cappuccio", "Maglieria") == .layer)
        precondition(band("Maglione a trecce", "Maglieria") == .layer)
        precondition(band("Maglia girocollo", "Maglieria") == .layer)
        precondition(band("Felpa grigia", "Magliette") == .layer)
        precondition(band("Cardigan", "") == .layer)
        precondition(band("Overshirt di velluto", "Camicie") == .layer)
        precondition(band("Polo in maglia", "Maglieria") == .top)
        precondition(band("Maglietta bianca", "") == .top)
        precondition(band("Jeans indaco", "Pantaloni") == .legs)
        precondition(band("Gonna a pieghe", "Gonne") == .legs)
        precondition(band("Giubbotto di pelle", "Capispalla") == .outer)
        precondition(band("Sneakers bianche", "Scarpe") == .shoes)
        // La tuta va con le gambe.
        precondition(band("Pantaloni della tuta", "Pantaloni") == .legs)
        precondition(band("Tuta grigia", "Abiti") == .legs)
        precondition(band("Tuta Nike", "") == .legs)
        precondition(band("Felpa della tuta", "Maglieria") == .layer)
        // Fuori dalle fasce.
        precondition(band("Tuta intera", "Abiti") == nil)
        precondition(band("Abito nero", "Abiti") == nil)
        precondition(band("Cintura", "Accessori") == nil)
        precondition(band("Regalo della nonna", "Altro") == nil)
        // Capi senza categoria riconosciuti dal nome.
        precondition(band("Jeans", "") == .legs)
        precondition(band("Cappotto cammello", "Altro") == .outer)

        precondition(OutfitBand.legs.kind(name: "Pantaloni della tuta", category: "Pantaloni") == "Tute")
        precondition(OutfitBand.legs.kind(name: "Jeans slim", category: "Pantaloni") == "Jeans")
        precondition(OutfitBand.legs.kind(name: "Chino beige", category: "Pantaloni") == "Pantaloni")
        precondition(OutfitBand.legs.kind(name: "Midi", category: "Gonne") == "Gonne")
        precondition(OutfitBand.outer.kind(name: "Giaccone", category: "Capispalla") == "Giubbotti")
        precondition(OutfitBand.outer.kind(name: "Giacca blu", category: "Capispalla") == "Giacche")
        precondition(OutfitBand.top.kind(name: "T-shirt nera", category: "Magliette") == "Magliette")
        precondition(OutfitBand.top.kind(name: "Polo blu", category: "Magliette") == "Polo")
        precondition(OutfitBand.layer.kind(name: "Senza nome", category: "Maglieria") == "Maglieria")
        precondition(OutfitBand.layer.kind(name: "Felpa con zip", category: "Maglieria") == "Felpe")
        precondition(OutfitBand.layer.kind(name: "Dolcevita nero", category: "Maglieria") == "Maglioni")
        precondition(OutfitBand.top.kind(name: "Camicia di lino", category: "Camicie") == "Camicie")
        precondition(OutfitBand.shoes.kind(name: "Stivaletti", category: "Scarpe") == "Stivali")

        let garments = [("Jeans a", "Pantaloni"), ("Jeans b", "Pantaloni"), ("Chino", "Pantaloni"), ("Tuta", "Abiti")]
        precondition(OutfitBand.kinds(in: .legs, of: garments.map { (name: $0.0, category: $0.1) }) == ["Jeans", "Pantaloni", "Tute"])
        print("Fasce dell’outfit: tutte le verifiche superate.")
    }
}
