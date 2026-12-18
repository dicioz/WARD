import Foundation

/// Capo finto dell’armadio di esempio. Non è un `Garment` e non passa mai dall’archivio:
/// per questo non può finire in conteggi, outfit salvati, diario, consigli o copie.
struct SampleGarment: Identifiable {
    enum Drawing { case tshirt, shirt, sweater, jeans, chinos, coat, sneakers, boots }

    let id: UUID
    let name: String
    let category: String
    let color: String
    let fabric: String
    let drawing: Drawing

    private init(_ number: Int, _ name: String, _ category: String, _ color: String, _ fabric: String, _ drawing: Drawing) {
        // Identificativi fissi: a parità di punteggio l’abbinamento proposto è sempre lo stesso.
        id = UUID(uuidString: "00000000-0000-4000-8000-00000000000\(number)")!
        self.name = name
        self.category = category
        self.color = color
        self.fabric = fabric
        self.drawing = drawing
    }

    static let all = [
        SampleGarment(1, "Trench impermeabile", "Capispalla", "Oliva", "Cotone", .coat),
        SampleGarment(2, "Maglione", "Maglieria", "Avorio", "Lana", .sweater),
        SampleGarment(3, "Camicia", "Camicie", "Blu", "Lino", .shirt),
        SampleGarment(4, "T-shirt", "Magliette", "Bianco", "Cotone", .tshirt),
        SampleGarment(5, "Jeans", "Pantaloni", "Indaco", "Denim", .jeans),
        SampleGarment(6, "Chino", "Pantaloni", "Sabbia", "Cotone leggero", .chinos),
        SampleGarment(7, "Sneakers", "Scarpe", "Bianco", "Pelle", .sneakers),
        SampleGarment(8, "Stivaletti di gomma", "Scarpe", "Marrone", "Gomma", .boots)
    ]

    var piece: OutfitPiece {
        OutfitPiece(id: id, category: category, description: name + " " + fabric, worn: nil, color: color, name: name)
    }
}

/// Tre giornate di prova: l’outfit lo sceglie lo stesso motore usato per i capi veri.
enum SampleDay: String, CaseIterable, Identifiable {
    case warm = "Sole, 26°", cool = "Fresco, 14°", rain = "Pioggia, 9°"

    var id: Self { self }
    var degrees: Double {
        switch self {
        case .warm: return 26
        case .cool: return 14
        case .rain: return 9
        }
    }
    var sky: Sky {
        switch self {
        case .warm: return .clear
        case .cool: return .cloudy
        case .rain: return .rain
        }
    }

    var outfit: [SampleGarment] {
        let query = OutfitQueryContext(requestedAt: .now, window: .now, occasion: .everyday, style: .casual,
                                       colors: [], excludedColors: [], practical: [], timeNote: nil)
        let weather = WeatherSlotSummary(first: .init(date: .now, degrees: degrees, rain: self == .rain, source: .manual, currentSky: sky))
        let ids = AskedOutfits.suggest(SampleGarment.all.map(\.piece), query: query, weather: weather).first?.outfit.pieces.map(\.id) ?? []
        return SampleGarment.all.filter { ids.contains($0.id) }
    }
}
