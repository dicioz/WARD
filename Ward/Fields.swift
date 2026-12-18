import Foundation

struct Fields {
    var name = ""
    var brand = ""
    var size = ""
    var fabric = ""
    var category = ""
    var color = "Non specificato"

    static let categories = ["Capispalla", "Maglieria", "Camicie", "Magliette", "Pantaloni", "Gonne", "Abiti", "Scarpe", "Accessori", "Altro"]
    static let colors = ["Non specificato", "Avorio", "Sabbia", "Oliva", "Indaco", "Nero", "Bianco", "Grigio", "Marrone", "Blu", "Rosso", "Rosa", "Verde", "Giallo", "Viola", "Arancione", "Beige", "Bordeaux", "Altro"]

    var valid: Bool { !name.trimmed.isEmpty }
    var hasDetails: Bool {
        [name, brand, size, fabric, category].contains { !$0.trimmed.isEmpty } || color != "Non specificato"
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
