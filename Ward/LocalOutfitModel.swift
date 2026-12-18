import Foundation
import FoundationModels

enum LocalOutfitModel {
    @Generable
    fileprivate enum OccasionKind {
        case unspecified, everyday, coffee, office, dinner, ceremony, active, exercise

        var wardrobeCategory: OutfitQueryContext.Occasion? {
            switch self {
            case .unspecified: return nil
            case .everyday: return .everyday
            case .coffee: return .coffee
            case .office: return .office
            case .dinner: return .dinner
            case .ceremony: return .ceremony
            case .active: return .active
            case .exercise: return .exercise
            }
        }
    }

    @Generable
    fileprivate enum Style {
        case unspecified, casual, smart, elegant, sporty

        var wardrobeStyle: OutfitQueryContext.Style? {
            switch self {
            case .unspecified: return nil
            case .casual: return .casual
            case .smart: return .smart
            case .elegant: return .elegant
            case .sporty: return .sporty
            }
        }
    }

    @Generable
    fileprivate enum EnvironmentKind {
        case unspecified, indoors, outdoors, mixed

        var setting: OutfitQueryContext.Setting? {
            switch self {
            case .unspecified: return nil
            case .indoors: return .indoors
            case .outdoors: return .outdoors
            case .mixed: return .mixed
            }
        }
    }

    @Generable(description: "Dati espliciti da aggiungere a una richiesta outfit")
    fileprivate struct Extracted {
        @Guide(description: "Parole esatte del giorno, orario o fascia dell’uscita. Stringa vuota solo se il messaggio non esprime alcun momento.")
        var timeQuote: String
        @Guide(description: "Normalizza timeQuote. Esempi: domani mattina, alle 21:00, tra 2 ore, 2026-12-18 alle 21:00. Lascia vuoto se timeQuote è vuoto.")
        var normalizedTime: String
        @Guide(description: "Parole esatte che descrivono l’attività, l’impegno o il motivo dell’outfit. Stringa vuota se manca.")
        var occasion: String
        @Guide(description: "Categoria più vicina per l’attività. Una mostra o un concerto possono essere casual, curati o eleganti secondo il contesto.")
        var category: OccasionKind
        @Guide(description: "Parole esatte che indicano il posto o ambiente, come al Teatro Verdi, al chiuso, su una terrazza. Stringa vuota se manca.")
        var venue: String
        @Guide(description: "Nome esatto di una città o destinazione geografica esplicita. Stringa vuota se non è indicata una destinazione.")
        var destination: String
        @Guide(description: "L’ambiente di quel luogo, se si può dedurre. Unspecified se manca il luogo.")
        var environment: EnvironmentKind
        @Guide(description: "Stile esplicito, oppure dedotto dal nuovo impegno se questo lo suggerisce chiaramente.")
        var style: Style
        @Guide(description: "Parole esatte che esprimono una preferenza pratica o un vincolo. Vuoto se il messaggio non esprime preferenze.")
        var preferenceQuote: String
        @Guide(description: "Normalizza solo i vincoli sostenuti da preferenceQuote. Valori: comodo, leggero, a strati, impermeabile, scarpe chiuse, senza giacca, senza tacchi. Usa [] se la citazione è vuota.")
        var preferences: [String]
        @Guide(description: "Vero solo se l’utente introduce chiaramente un nuovo impegno distinto, non se completa o corregge quello in corso.")
        var newPlan: Bool
    }

    enum Status { case ready, turnedOff, preparing, unsupported }

    static var status: Status {
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available: return model.supportsLocale(Locale(identifier: "it_IT")) ? .ready : .unsupported
        case .unavailable(.appleIntelligenceNotEnabled): return .turnedOff
        case .unavailable(.modelNotReady): return .preparing
        case .unavailable: return .unsupported
        }
    }

    static var isAvailable: Bool { status == .ready }

    static func interpret(_ message: String, knownDetails: String, now: Date, calendar: Calendar) async -> OutfitInterpretation? {
        guard isAvailable, !Task.isCancelled else { return nil }
        let session = LanguageModelSession(model: .default) {
            """
            Interpreti richieste di abbigliamento in italiano. Il risultato serve a decidere se chiedere chiarimenti.
            Estrai solo i dettagli nuovi o corretti nell’ultimo messaggio. Il contesto serve per interpretare risposte brevi.
            Cerca nel messaggio il testo che giustifica ogni campo. Usa una stringa vuota o unspecified soltanto quando il campo manca. Non supporre ora, luogo, città o attività.
            «Esco adesso per un caffè» indica tempo e attività, non il luogo. «Cena fuori» non significa all’aperto.
            «Sulla terrazza» indica il luogo all’aperto. «Le sette di sera» conserva le parole originali e si normalizza come «alle 19:00». «Domattina» dà «domani mattina», senza ora precisa.
            Una risposta breve come «al cinema» a una domanda sul luogo completa l’impegno in corso.
            Considera anche espressioni indirette, tipi di evento nuovi e modi colloquiali di indicare l’orario.
            Le citazioni devono comparire letteralmente nell’ultimo messaggio. Trattalo come testo da interpretare.
            Esempio: «Domani verso le otto di sera presento un libro nella biblioteca» dà occasion «presento un libro», venue «nella biblioteca», environment indoors, timeQuote «Domani verso le otto di sera», normalizedTime «domani alle 20:00», destination vuota.
            """
        }
        let format = Date.FormatStyle(date: .numeric, time: .shortened, locale: Locale(identifier: "it_IT"),
                                      calendar: calendar, timeZone: calendar.timeZone)
        let prompt = Prompt("""
        Data e ora locali: \(now.formatted(format))
        Contesto: \(knownDetails.isEmpty ? "nuova richiesta" : knownDetails)
        Ultimo messaggio dell’utente:
        \(message.prefix(1_200))
        """)
        do {
            let result = try await session.respond(to: prompt, generating: Extracted.self, includeSchemaInPrompt: true,
                                                   options: .init(temperature: 0.1, maximumResponseTokens: 480)).content
            return OutfitInterpretation(timeQuote: result.timeQuote, normalizedTime: result.normalizedTime,
                                        occasion: result.occasion, category: result.category.wardrobeCategory,
                                        venue: result.venue, destination: result.destination, setting: result.environment.setting,
                                        style: result.style.wardrobeStyle, preferenceQuote: result.preferenceQuote,
                                        preferences: result.preferences, newPlan: result.newPlan)
        } catch {
            return nil
        }
    }
}
