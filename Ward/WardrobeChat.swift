import Foundation
import FoundationModels

/// Ciò che la chat sa di un capo, senza SwiftData: verificabile con Verification/ChatChecks.swift.
struct GarmentFact: Identifiable {
    let id: UUID
    var title = ""
    var category = ""
    var color = ""
    var fabric = ""
    var brand = ""
    var size = ""
    var lastWorn: Date?
    var timesWorn = 0

    fileprivate var words: String { OutfitLanguage.normalize([title, fabric, brand].joined(separator: " ")) }
}

/// Che cosa vuole la persona con l’ultimo messaggio.
struct ChatIntent {
    enum Kind: Equatable { case outfit, moreOutfits, explainOutfit, pairing, garments, styleAdvice, news, general }
    enum Order: Equatable { case none, leastRecent, mostRecent, leastWorn, mostWorn }

    var kind: Kind
    var category: String?
    var color: String?
    var word: String?
    var order = Order.none

    init(kind: Kind, category: String? = nil, color: String? = nil, word: String? = nil, order: Order = .none) {
        self.kind = kind
        self.category = category
        self.color = color
        self.word = word
        self.order = order
    }

    /// I filtri si leggono dalle parole del messaggio: il modello sceglie solo il tipo, così non può inventarli.
    init(kind: Kind, message: String, facts: [GarmentFact]) {
        let text = OutfitLanguage.normalize(message)
        self.kind = kind
        category = Self.categoryWords.first { OutfitLanguage.has($0.1, in: text) }?.0
        color = Fields.colors.first { name in
            OutfitLanguage.has(OutfitLanguage.colorWords[OutfitLanguage.normalize(name)] ?? [], in: text)
        }
        let known = Set(Self.categoryWords.flatMap(\.1)).union(OutfitLanguage.colorWords.values.flatMap { $0 })
        let owned = Set(facts.flatMap { $0.words.split { !$0.isLetter }.map(String.init) })
        word = text.split { !$0.isLetter }.map(String.init).first { $0.count >= 4 && owned.contains($0) && !known.contains($0) && !Self.commonWords.contains($0) }
        order = Self.order(in: text)
        // Correzioni certe dove il modello a volte scambia i tipi.
        let filtered = category != nil || color != nil || word != nil
        if ["traduci", "scrivi", "scrivimi", "raccontami", "spiegami", "riassumi"].contains(where: { text.trimmed.hasPrefix($0) }) {
            self.kind = .general
        } else if kind == .garments, text.trimmed.hasPrefix("come ") {
            self.kind = .styleAdvice
        } else if kind == .garments, !filtered, !Self.mentionsGarments(message) {
            self.kind = message.contains("?") ? .styleAdvice : .general
        } else if kind == .pairing, category == nil, word == nil, OutfitLanguage.colors(in: text).count != 1 {
            self.kind = .styleAdvice
        }
    }

    /// Vero se il messaggio nomina capi, un filtro o un ordine: senza, un elenco del guardaroba non avrebbe senso.
    static func mentionsGarments(_ message: String) -> Bool {
        let text = OutfitLanguage.normalize(message)
        return order(in: text) != .none || !OutfitLanguage.colors(in: text).isEmpty
            || OutfitLanguage.has(categoryWords.flatMap(\.1) + ["capo", "capi", "vestiti", "guardaroba", "armadio", "indumenti", "ho", "possiedo"], in: text)
    }

    static func namesCategory(_ text: String) -> Bool { OutfitLanguage.has(categoryWords.flatMap(\.1), in: text) }

    private static func order(in text: String) -> Order {
        func has(_ terms: [String]) -> Bool { OutfitLanguage.has(terms, in: text) }
        if has(["da piu tempo", "da tanto", "da tanto tempo", "da molto", "da molto tempo", "da mesi", "da una vita", "mai indossato", "mai indossati",
                "mai messo", "mai messi", "mai usato", "mai usati"]) { return .leastRecent }
        if has(["di meno", "meno usato", "meno usati", "meno indossato", "meno indossati", "meno spesso"]) { return .leastWorn }
        if has(["di piu", "piu usato", "piu usati", "piu indossato", "piu indossati", "piu spesso"]) { return .mostWorn }
        if has(["per ultimo", "per ultima", "ultimo capo", "ultima volta", "di recente", "ultimamente", "ieri"]) { return .mostRecent }
        return .none
    }

    private static let categoryWords: [(String, [String])] = [
        ("Capispalla", ["capospalla", "capispalla", "giacca", "giacche", "cappotto", "cappotti", "giubbotto", "giubbotti", "piumino", "piumini", "blazer"]),
        ("Maglieria", ["maglieria", "maglione", "maglioni", "cardigan", "felpa", "felpe"]),
        ("Camicie", ["camicia", "camicie"]),
        ("Magliette", ["maglietta", "magliette", "t-shirt"]),
        ("Pantaloni", ["pantalone", "pantaloni"]),
        ("Gonne", ["gonna", "gonne"]),
        ("Abiti", ["abito", "abiti", "vestito"]),
        ("Scarpe", ["scarpa", "scarpe"]),
        ("Accessori", ["accessorio", "accessori"])
    ]
    private static let commonWords: Set<String> = ["capo", "capi", "cosa", "come", "quale", "quali", "della", "delle", "dello", "degli", "con", "senza", "nuovo", "nuova"]
}

/// Risposte sui capi posseduti: numeri ed elenchi li calcola l’app, non il modello.
enum GarmentAnswers {
    static func matches(_ intent: ChatIntent, in facts: [GarmentFact]) -> [GarmentFact] {
        let word = intent.word.map { OutfitLanguage.normalize($0).trimmed } ?? ""
        let found = facts.filter { fact in
            (intent.category == nil || fact.category == intent.category)
                && (intent.color == nil || fact.color == intent.color)
                && (word.isEmpty || fact.words.contains(word))
        }
        func sorted(_ before: (GarmentFact, GarmentFact) -> Bool?) -> [GarmentFact] {
            found.sorted { a, b in before(a, b) ?? (a.title.localizedStandardCompare(b.title) == .orderedAscending) }
        }
        let never = Date.distantPast
        switch intent.order {
        case .none: return found
        case .leastRecent: return sorted { a, b in a.lastWorn == b.lastWorn ? nil : (a.lastWorn ?? never) < (b.lastWorn ?? never) }
        case .mostRecent: return sorted { a, b in a.lastWorn == b.lastWorn ? nil : (a.lastWorn ?? never) > (b.lastWorn ?? never) }
        case .leastWorn: return sorted { a, b in a.timesWorn == b.timesWorn ? nil : a.timesWorn < b.timesWorn }
        case .mostWorn: return sorted { a, b in a.timesWorn == b.timesWorn ? nil : a.timesWorn > b.timesWorn }
        }
    }

    static func text(_ intent: ChatIntent, found: [GarmentFact], calendar: Calendar = .current) -> String {
        let scope = [intent.category, intent.color.map { "colore \($0.lowercased())" }, intent.word.map { "«\($0)»" }]
            .compactMap { $0 }.joined(separator: ", ")
        let detail = scope.isEmpty ? "" : " (\(scope))"
        guard let first = found.first else {
            return scope.isEmpty ? "Non ho trovato capi nel tuo guardaroba." : "Non ho trovato capi che corrispondono\(detail)."
        }
        func day(_ date: Date) -> String {
            let format = Date.FormatStyle(locale: Locale(identifier: "it_IT"), calendar: calendar, timeZone: calendar.timeZone)
            return date.formatted(format.day().month(.wide).year())
        }
        let times = first.timesWorn == 1 ? "1 volta" : "\(first.timesWorn) volte"
        switch intent.order {
        case .none:
            return found.count == 1 ? "Ho trovato 1 capo\(detail)." : "Ho trovato \(found.count) capi\(detail)."
        case .leastRecent:
            let never = found.filter { $0.lastWorn == nil }.count
            if never == 1 { return "\(first.title) non risulta mai indossato nel diario." }
            if never > 1 { return "\(never) capi non risultano mai indossati nel diario. Li trovi per primi." }
            return "Il capo fermo da più tempo è \(first.title): l’ultima volta è stata il \(day(first.lastWorn!))."
        case .mostRecent:
            guard let worn = first.lastWorn else { return "Nel diario non risultano ancora giorni in cui li hai indossati." }
            return "L’ultimo che hai indossato è \(first.title), il \(day(worn))."
        case .leastWorn:
            return first.timesWorn == 0 ? "Il diario non segna ancora nessun uso per \(first.title)."
                : "Il meno indossato è \(first.title): \(times)."
        case .mostWorn:
            return first.timesWorn == 0 ? "Nel diario non risultano ancora capi indossati."
                : "Il più indossato è \(first.title): \(times)."
        }
    }

    /// Lascia passare, nella categoria citata, solo i capi di cui la persona ha chiesto l’abbinamento.
    static func pairingPool(_ found: [GarmentFact], in facts: [GarmentFact]) -> Set<UUID> {
        let ids = Set(found.map(\.id))
        let categories = Set(found.map(\.category))
        return Set(facts.filter { ids.contains($0.id) || !categories.contains($0.category) }.map(\.id))
    }
}

/// Il modello Apple sul dispositivo: prima capisce il tipo di messaggio, poi scrive le risposte libere.
enum WardrobeChat {
    struct Exchange {
        let message: String
        let reply: String
    }

    @Generable
    fileprivate enum Kind {
        case general, news, styleAdvice, garments, pairing, outfit, moreOutfits, explainOutfit
    }

    @Generable(description: "Analisi dell’ultimo messaggio")
    fileprivate struct Sorted {
        // Descrivere prima la richiesta rende più affidabile la scelta del tipo.
        @Guide(description: "Che cosa chiede l’utente, in massimo otto parole")
        var request: String
        @Guide(description: "Il tipo che corrisponde a request")
        var kind: Kind
    }

    /// `nil` se il modello non è disponibile o non risponde: la chat prosegue con le regole per gli outfit.
    static func classify(_ message: String, openQuestion: String?, hasOutfits: Bool, history: [Exchange]) async -> ChatIntent.Kind? {
        if asksAboutGarments(message) { return .garments }
        if asksAboutCare(message) { return .styleAdvice }
        if hasOutfits, asksWhy(message) { return .explainOutfit }
        guard !Task.isCancelled else { return nil }
        guard LocalOutfitModel.isAvailable else {
            return basicKind(message, answering: openQuestion != nil, hasOutfits: hasOutfits)
        }
        let session = LanguageModelSession(model: .default) {
            """
            Sei il centralino di un assistente che parla di tutto e che conosce anche il guardaroba dell’utente. Scegli il tipo dell’ultimo messaggio.
            general: saluti, chiacchiere, cultura, calcoli, ricette, luoghi, clima, testi da scrivere e ogni argomento diverso dai vestiti.
            news: risultati sportivi, notizie, prezzi, previsioni o cariche di oggi, che richiedono internet.
            styleAdvice: moda in generale, tessuti, lavaggio, macchie, taglie, regole di stile.
            garments: quali o quanti capi possiede l’utente, quali usa di più o di meno.
            pairing: con che cosa abbinare un certo capo o colore.
            outfit: che cosa mettersi o mettere in valigia; oppure un impegno, un luogo, un orario o una preferenza per un’uscita.
            moreOutfits: altre proposte, diverse da quelle già ricevute.
            explainOutfit: il motivo di una proposta già ricevuta.

            Esempi:
            «Buongiorno!» general
            «Quanto è alto l’Everest?» general
            «Quanto fa 7 per 6?» general
            «Che tempo fa di solito a Oslo?» general
            «Mi sento giù» general
            «Come si dice gatto in francese?» general
            «Domani piove a Roma?» news
            «Chi ha vinto la partita di ieri?» news
            «Quanto costa oggi il petrolio?» news
            «Come si stira la seta?» styleAdvice
            «Il nero sta bene a tutti?» styleAdvice
            «La seta va in lavatrice?» styleAdvice
            «Quante giacche ho?» garments
            «Ho qualcosa di rosso?» garments
            «Cosa abbino alla gonna rossa?» pairing
            «Sabato vado a teatro» outfit
            «Alle otto» outfit
            «Fammene vedere altri» moreOutfits
            «Non mi piacciono, cos’altro c’è?» moreOutfits
            «Perché proprio la gonna?» explainOutfit
            """
        }
        var prompt = continues(message) ? transcript(history) : ""
        if let openQuestion { prompt += "L’assistente aspetta ancora la risposta a: \(openQuestion.replacingOccurrences(of: "\n", with: " "))\n" }
        prompt += hasOutfits ? "L’assistente ha già proposto degli outfit.\n" : "L’assistente non ha ancora proposto outfit.\n"
        prompt += "Ultimo messaggio: \(message.prefix(1_200))"
        guard let result = try? await session.respond(to: prompt, generating: Sorted.self, includeSchemaInPrompt: true,
                                                      options: .init(samplingMode: .greedy, maximumResponseTokens: 80)).content
        else { return message.contains("?") ? .general : nil }
        return switch result.kind {
        case .outfit: .outfit
        case .moreOutfits: .moreOutfits
        case .explainOutfit: .explainOutfit
        case .pairing: .pairing
        case .garments: .garments
        case .styleAdvice: .styleAdvice
        case .general where asksForNews(message, now: .now), .news: .news
        case .general: .general
        }
    }

    /// Senza Apple Intelligence il tipo si ricava dalle parole. Ciò che non riguarda il guardaroba resta `general`.
    static func basicKind(_ message: String, answering: Bool, hasOutfits: Bool, now: Date = .now) -> ChatIntent.Kind {
        let text = OutfitLanguage.normalize(message).trimmed
        func says(_ terms: [String]) -> Bool { OutfitLanguage.has(terms, in: text) }
        if hasOutfits, text.split(separator: " ").count <= 6,
           says(["altro", "altri", "altre", "altra", "diverso", "diversi", "diverse", "ancora"]) { return .moreOutfits }
        if text.contains("abbin") || says(["con cosa metto", "con cosa sta", "sta bene con", "stanno bene con"]) { return .pairing }
        if text.range(of: #"^(?:non\s+)?(?:ho|possiedo)\b"#, options: .regularExpression) != nil, message.contains("?"),
           ChatIntent.namesCategory(text) || !OutfitLanguage.colors(in: text).isEmpty || says(["qualcosa", "capi", "vestiti"]) { return .garments }
        if answering { return .outfit }
        let parser = OutfitQueryParser()
        let query = parser.parse(message, now: now)
        let dressing = ["outfit", "vestirmi", "vestire", "mettermi", "mettere", "mi metto", "indossare", "indosso", "esco", "vado", "uscire", "viaggio", "valigia"]
        // Giorni e orari da soli non bastano: compaiono anche in domande che non riguardano i vestiti.
        let planned = query.occasion != .everyday || parser.statedStyle(in: message) != nil
            || parser.statedTime(in: message, now: now) != nil && !message.contains("?")
        return says(dressing) || planned ? .outfit : .general
    }

    static let withoutModel = "Senza Apple Intelligence posso aiutarti solo con il guardaroba: dimmi dove vai e quando per avere un outfit, oppure chiedimi quali capi hai o indossi di più."

    /// Domande inequivocabili sui propri capi: non serve il modello per riconoscerle.
    private static func asksAboutGarments(_ message: String) -> Bool {
        let text = OutfitLanguage.normalize(message)
        let pattern = #"\bquant[ie]\s+(?:\S+\s+){1,4}(?:ho|possiedo)\b|\b(?:non\s+)?(?:indosso|metto|uso)\s+(?:di\s+(?:piu|meno)|da\s+(?:piu\s+tempo|tanto|molto|mesi))\b"#
        let named = #"\b(?:che|quali|quale)\s+(?:\S+\s+){1,3}(?:ho|possiedo)\b"#
        return text.range(of: pattern, options: .regularExpression) != nil && ChatIntent.mentionsGarments(message)
            || text.range(of: named, options: .regularExpression) != nil && ChatIntent.namesCategory(text)
    }

    private static func asksAboutCare(_ message: String) -> Bool {
        OutfitLanguage.normalize(message).range(of: #"^come\s+(?:si\s+|posso\s+|devo\s+)?(?:lav|stir|smacchi|asciug|sbianc)"#, options: .regularExpression) != nil
    }

    private static func asksWhy(_ message: String) -> Bool {
        let text = OutfitLanguage.normalize(message).trimmed
        return (text.hasPrefix("perche") || text.hasPrefix("come mai"))
            && (text.split(separator: " ").count <= 3 || OutfitLanguage.has(["hai scelto", "hai proposto", "hai messo", "mi consigli", "questo outfit", "questi outfit", "questi capi"], in: text))
    }

    /// Il modello non conosce i fatti recenti e tende a inventarli.
    private static func asksForNews(_ message: String, now: Date) -> Bool {
        let text = OutfitLanguage.normalize(message)
        if OutfitLanguage.has(["che tempo fa", "che tempo fara", "previsioni", "piovera", "nevichera"], in: text),
           OutfitLanguage.has(["oggi", "domani", "dopodomani", "stasera", "ora", "adesso", "lunedi", "martedi", "mercoledi", "giovedi",
                               "venerdi", "sabato", "domenica", "weekend"], in: text) { return true }
        let current = Calendar(identifier: .gregorian).component(.year, from: now)
        return message.matches(of: #/\b20\d{2}\b/#).contains { (Int($0.output) ?? 0) >= current - 1 }
    }

    static let needsInternet = "Questa risposta richiede informazioni aggiornate e io lavoro senza internet, quindi preferisco non tirare a indovinare. Puoi cercarla online."

    /// I conti semplici li fa l’app: il modello sul dispositivo li sbaglia.
    static func arithmetic(_ message: String) -> String? {
        let text = OutfitLanguage.normalize(message).trimmed
        guard let match = text.wholeMatch(of: #/(?:quanto\s+(?:fa|fanno)\s+)?(\d{1,9}(?:[.,]\d{1,4})?)\s*(per|x|\*|×|diviso|:|\/|piu|\+|meno|-)\s*(\d{1,9}(?:[.,]\d{1,4})?)\s*[?=]*/#),
              text.hasPrefix("quanto") || text.hasSuffix("=") || text.hasSuffix("?"),
              let a = Double(match.1.replacingOccurrences(of: ",", with: ".")),
              let b = Double(match.3.replacingOccurrences(of: ",", with: ".")) else { return nil }
        let result: Double
        switch match.2 {
        case "per", "x", "*", "×": result = a * b
        case "piu", "+": result = a + b
        case "meno", "-": result = a - b
        default:
            guard b != 0 else { return "Non si può dividere per zero." }
            result = a / b
        }
        return "Fa \(result.formatted(.number.precision(.fractionLength(0...4)).locale(Locale(identifier: "it_IT"))))."
    }

    private static func continues(_ message: String) -> Bool {
        let text = OutfitLanguage.normalize(message).trimmed
        return message.count <= 60 && (["e ", "ma ", "allora ", "invece ", "quindi "].contains { text.hasPrefix($0) }
            || OutfitLanguage.has(["questo", "questa", "quello", "quella", "perche"], in: text))
    }

    static func reply(to message: String, about kind: ChatIntent.Kind, garments: [GarmentFact], outfits: String?,
                      history: [Exchange], now: Date) async -> String {
        guard LocalOutfitModel.isAvailable else {
            return kind == .explainOutfit
                ? "Ho guardato meteo, occasione e colori, dando la precedenza ai capi che non indossi da più tempo." : withoutModel
        }
        let format = Date.FormatStyle(date: .complete, time: .shortened, locale: Locale(identifier: "it_IT"))
        // Nessun accenno a internet o ai limiti: il modello piccolo lo ripeterebbe anche alle domande facili.
        var instructions = """
        The person's locale is it_IT.
        Sei un assistente cordiale e competente, esperto di ogni argomento: cultura, cucina, scrittura, viaggi, moda.
        Rispondi sempre in italiano corretto, dando del tu, e vai dritto alla risposta. Bastano da una a quattro frasi, di più solo se l’utente chiede un testo lungo.
        Se l’utente chiede di scrivere, tradurre, consigliare o raccontare qualcosa, fallo subito.
        Data e ora: \(now.formatted(format)).
        """
        switch kind {
        case .explainOutfit:
            instructions += """
            \nSpiega le proposte di outfit già mostrate usando soltanto questi dati. Le hai scelte tu: parla in prima persona, per esempio «Ho scelto…». Parla di occasione, meteo, colori e tessuti, senza aggiungere capi.
            \(outfits ?? "")
            """
        case .styleAdvice:
            instructions += "\nSei esperto di moda e cura dei tessuti: dai indicazioni pratiche e precise, solo su ciò che viene chiesto."
            let text = OutfitLanguage.normalize(message)
            instructions += ["lav", "macchi", "asciug", "stir", "candegg", "sbianc"].contains(where: text.contains)
                ? " Lana, cashmere e seta: acqua fredda, niente asciugatrice, asciugatura in piano. Ricorda di seguire l’etichetta." : " Parla dell’effetto dei capi su chi li indossa: linee, proporzioni, colori."
            let owned = garments.prefix(5).map { [$0.title, $0.fabric].filter { !$0.isEmpty }.joined(separator: ", ") }
            if !owned.isEmpty { instructions += "\nL’utente possiede: \(owned.joined(separator: "; ")). Citali solo se servono alla risposta." }
        default:
            break
        }
        if OutfitLanguage.normalize(message).trimmed.hasPrefix("traduci") {
            instructions = "Sei un traduttore. Scrivi soltanto la traduzione, nella lingua indicata dall’utente. Esempio: «Traduci in francese: buona notte» dà «Bonne nuit»."
        }
        let session = LanguageModelSession(model: .default, instructions: instructions)
        do {
            let text = try await session.respond(to: transcript(history) + (history.isEmpty ? "" : "Nuovo messaggio: ") + message.prefix(1_200),
                                                 options: .init(temperature: 0.3, maximumResponseTokens: 500)).content.trimmed
            return text.isEmpty ? unanswered : text
        } catch {
            return unanswered
        }
    }

    static let unanswered = "Non riesco a rispondere a questo messaggio. Prova a scriverlo in un altro modo."

    private static func transcript(_ history: [Exchange]) -> String {
        guard !history.isEmpty else { return "" }
        return "Conversazione precedente:\n" + history.suffix(2).map {
            "Utente: \($0.message.prefix(300))\nAssistente: \($0.reply.prefix(500))"
        }.joined(separator: "\n") + "\n\n"
    }
}
