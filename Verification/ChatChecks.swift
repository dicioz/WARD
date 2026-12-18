import Foundation

@main
enum ChatChecks {
    static func main() async {
        func garment(_ title: String, _ category: String, _ color: String, fabric: String = "", brand: String = "",
                     worn: Double? = nil, times: Int = 0) -> GarmentFact {
            GarmentFact(id: UUID(), title: title, category: category, color: color, fabric: fabric, brand: brand,
                        lastWorn: worn.map { Date(timeIntervalSince1970: $0 * 86_400) }, timesWorn: times)
        }
        let oxford = garment("Oxford", "Camicie", "Blu", fabric: "cotone", worn: 20_000, times: 9)
        let lino = garment("Estiva", "Camicie", "Blu", fabric: "lino", worn: 19_000, times: 4)
        let bianca = garment("Classica", "Camicie", "Bianco", fabric: "cotone", worn: 20_010, times: 12)
        let chino = garment("Chino", "Pantaloni", "Verde", brand: "Levi's")
        let scarpe = garment("Mocassini", "Scarpe", "Marrone", worn: 18_000, times: 2)
        let facts = [oxford, lino, bianca, chino, scarpe]
        func found(_ message: String) -> (ChatIntent, [String]) {
            let intent = ChatIntent(kind: .garments, message: message, facts: facts)
            return (intent, GarmentAnswers.matches(intent, in: facts).map(\.title))
        }

        precondition(found("Quante camicie blu ho?").1 == ["Oxford", "Estiva"])
        precondition(found("Ho qualcosa di lino?").1 == ["Estiva"])
        precondition(found("Ho qualcosa di Levi's?").1 == ["Chino"])
        precondition(found("Ho gonne rosse?").1.isEmpty)
        precondition(found("Cosa non indosso da più tempo?").1.prefix(2) == ["Chino", "Mocassini"])
        precondition(found("Quale camicia uso di più?").1.first == "Classica")
        precondition(found("Quali camicie metto di meno?").1.first == "Estiva")
        let empty = found("Ho gonne rosse?").0
        precondition(GarmentAnswers.text(empty, found: []).hasPrefix("Non ho trovato capi"))
        let least = found("Quali camicie non metto da tanto?")
        precondition(GarmentAnswers.text(least.0, found: GarmentAnswers.matches(least.0, in: facts)).contains("Estiva"))

        let pool = GarmentAnswers.pairingPool([lino], in: facts)
        precondition(pool == [lino.id, chino.id, scarpe.id])
        precondition(ChatIntent.mentionsGarments("Che scarpe ho?") && !ChatIntent.mentionsGarments("Sono triste oggi"))

        precondition(WardrobeChat.arithmetic("Quanto fa 12 per 8?") == "Fa 96." && WardrobeChat.arithmetic("Quanto fa 7 diviso 2?") == "Fa 3,5.")
        precondition(WardrobeChat.arithmetic("20:30") == nil && WardrobeChat.arithmetic("Alle 20:30?") == nil)

        // Senza Apple Intelligence il guardaroba resta utilizzabile e il resto viene dichiarato fuori portata.
        func basic(_ message: String, answering: Bool = false, outfits: Bool = false) -> ChatIntent.Kind {
            WardrobeChat.basicKind(message, answering: answering, hasOutfits: outfits)
        }
        for message in ["Domani mattina in ufficio, qualcosa di comodo", "Stasera cena fuori alle 20:30", "Cosa mi metto oggi?", "Sabato vado a teatro"] {
            precondition(basic(message) == .outfit, message)
        }
        for message in ["Quanto è alto l’Everest?", "Come si lava un maglione di lana?", "Domani piove a Roma?", "Ho fame, che cucino?", "Ciao"] {
            precondition(basic(message) == .general, message)
        }
        precondition(basic("Ho qualcosa di rosso?") == .garments && basic("Cosa abbino alla gonna rossa?") == .pairing)
        precondition(basic("Fammene vedere altri", outfits: true) == .moreOutfits && basic("A teatro", answering: true) == .outfit)

        // «Altre proposte» non ripete combinazioni già viste e si ferma quando finiscono.
        let pieces = facts.map { OutfitPiece(id: $0.id, category: $0.category, description: $0.title, worn: nil, color: $0.color) }
        let query = OutfitQueryParser().parse("Esco adesso per un caffè", now: .now)
        let weather = await LocalWeatherSlotProvider().weather(for: query)
        var shown = Set<Set<UUID>>()
        for _ in 0..<40 {
            let next = AskedOutfits.suggest(pieces, query: query, weather: weather, excluding: shown).map { Set($0.id) }
            precondition(shown.isDisjoint(with: next))
            if next.isEmpty { break }
            shown.formUnion(next)
        }
        precondition(!shown.isEmpty && AskedOutfits.suggest(pieces, query: query, weather: weather, excluding: shown).isEmpty)
        print("Verifiche chat superate")
    }
}
