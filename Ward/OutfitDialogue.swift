import Foundation

struct OutfitInterpretation {
    var timeQuote: String?
    var normalizedTime: String?
    var occasion: String?
    var category: OutfitQueryContext.Occasion?
    var venue: String?
    var destination: String?
    var setting: OutfitQueryContext.Setting?
    var style: OutfitQueryContext.Style?
    var preferenceQuote: String?
    var preferences: [String] = []
    var newPlan = false
}

struct OutfitDialogue {
    enum Detail: CaseIterable {
        case occasion, when, whereTo

        var question: String {
            switch self {
            case .occasion: return "Per quale occasione ti serve l’outfit?"
            case .when: return "Quando ci vai? Mi basta il giorno e, se lo sai, la fascia oraria."
            case .whereTo: return "Dove vai? Va bene anche indicare solo se sarai al chiuso o all’aperto."
            }
        }
    }

    struct Question {
        let missing: [Detail]
        var text: String { missing.map(\.question).joined(separator: "\n") }
    }

    enum Outcome {
        case clarify(Question)
        case recommend(OutfitQueryContext)
    }

    private var time: (window: OutfitQueryContext.Window, note: String?)?
    private var occasion: String?
    private var category: OutfitQueryContext.Occasion?
    private var venue: String?
    private var destination: String?
    private var setting: OutfitQueryContext.Setting?
    private var requestedStyle: OutfitQueryContext.Style?
    private var latestQuery: OutfitQueryContext?
    private(set) var question: Question?

    var knownDetails: String {
        [
            occasion.map { "Occasione: \($0)" },
            venue.map { "Luogo: \($0)" },
            destination.map { "Destinazione: \($0)" },
            setting.map { "Ambiente: \($0.rawValue)" },
            time == nil ? nil : latestQuery.map { "Quando: \($0.timeLabel())" },
            question.map { "Ultime domande: \($0.text)" }
        ].compactMap { $0 }.joined(separator: "\n")
    }

    mutating func receive(_ message: String, interpreted: OutfitInterpretation? = nil, now: Date,
                          calendar: Calendar = .current) -> Outcome {
        let parser = OutfitQueryParser(calendar: calendar)
        let text = OutfitLanguage.normalize(message)
        let startOver = OutfitLanguage.has(["nuovo outfit", "nuova richiesta", "altra occasione", "cambio programma"], in: text)
        let explicitVenue = quote(interpreted?.venue, in: message)
        let explicitDestination = quote(interpreted?.destination, in: message)
        let occasionQuote = quote(interpreted?.occasion, in: message)
        let venueOnly = occasion != nil && question?.missing == [.whereTo]
            && (occasionQuote == explicitVenue || occasionQuote == explicitDestination)
        let evidence = venueOnly ? nil : occasionQuote
        let semanticCategory = evidence == nil ? nil : interpreted?.category
        let current = parser.parse(message, now: now, occasionHint: semanticCategory)
        let calledOutEveryday = OutfitLanguage.has(["tempo libero", "giornata normale", "commissioni", "tutti i giorni"], in: text)
        let knownOccasion = current.occasion != .everyday || calledOutEveryday
        let differentOccasion = knownOccasion && current.occasion != category
        if startOver || (question == nil && latestQuery != nil
                         && (interpreted?.newPlan == true && evidence != nil || differentOccasion)) {
            self = Self()
        }

        let previousQuestion = question
        let timeQuote = quote(interpreted?.timeQuote, in: message)
        let shorthand = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let timeAnswer = previousQuestion?.missing.contains(.when) == true
        let timeInput = timeAnswer && shorthand.wholeMatch(of: #/([01]?\d|2[0-3])(?:[:.]([0-5]\d))?/#) != nil
            ? "alle \(shorthand)" : message
        let contextualDay: Date? = if let time, case .future(let interval) = time.window { interval.start } else { nil }
        let exactTime = timeQuote.flatMap { parser.statedTime(in: $0, now: now, continuingOn: contextualDay) }
        let guidedTime = timeQuote.flatMap { source -> StatedTime? in
            let normalized = OutfitLanguage.normalize(source)
            let namedDate = OutfitLanguage.has(["natale", "capodanno", "pasqua", "ferragosto"], in: normalized)
            // A date or daypart alone doesn't justify an exact hour supplied by the model.
            guard namedDate || Self.hasClockEvidence(normalized) || (exactTime == nil && Self.hasRelativeEvidence(normalized)),
                  let hint = interpreted?.normalizedTime else { return nil }
            return parser.statedTime(in: hint, now: now, continuingOn: contextualDay)
        }
        let localTime = parser.statedTime(in: timeInput, now: now, continuingOn: contextualDay)
        let knownTime = mostSpecific(localTime, mostSpecific(exactTime, guidedTime))
        if let knownTime { time = knownTime.note == nil ? knownTime : nil }
        if let time, case .future(let interval) = time.window, interval.end <= now { self.time = nil }

        if let evidence {
            occasion = evidence
            category = current.occasion
        } else if knownOccasion && (occasion == nil || previousQuestion == nil) {
            if differentOccasion || occasion == nil { occasion = current.occasion.rawValue }
            category = current.occasion
        }

        let local = Self.localPlace(in: message)
        let describedSetting = explicitVenue != nil || explicitDestination != nil ? interpreted?.setting : nil
        if let place = explicitVenue ?? local.venue { venue = place }
        if let place = explicitDestination ?? local.destination { destination = place }
        if let value = local.setting ?? describedSetting { setting = value }
        if OutfitLanguage.has(["qui vicino", "nella mia zona", "dove sono ora", "qui in zona"], in: text) {
            destination = nil
            venue = venue ?? "In zona"
        }

        let acceptsDefaults = OutfitLanguage.has(["fai tu", "decidi tu", "scegli tu", "usa il tuo giudizio"], in: text)
        let explicitStyle = parser.statedStyle(in: message)
        requestedStyle = explicitStyle ?? requestedStyle
        let plainAnswer = !message.contains("?") && message.count <= 80 && evidence == nil && knownTime == nil
            && explicitVenue == nil && explicitDestination == nil && local.venue == nil && local.destination == nil && local.setting == nil
            && !knownOccasion && explicitStyle == nil && current.colors.isEmpty && current.excludedColors.isEmpty && current.practical.isEmpty
        if plainAnswer && !acceptsDefaults && !["ok", "si", "no", "forse", "boh", "va bene", "non so", "non lo so"].contains(shorthand),
           let previousQuestion, previousQuestion.missing.count == 1 {
            switch previousQuestion.missing[0] {
            case .occasion: occasion = message
            case .whereTo:
                // A short place name in reply to "Dove?" may be a destination. Avoid using the phone's forecast for it.
                destination = message
            case .when: break
            }
        }

        let preferenceQuote = quote(interpreted?.preferenceQuote, in: message)
        let preferences = preferenceQuote == nil ? [] : interpreted?.preferences.filter { Self.allowedHints.contains($0) } ?? []
        let preferenceInput = ([message] + preferences).joined(separator: ". ")
        let eventStyle = evidence != nil && category != .ceremony ? interpreted?.style : nil
        let parsed = parser.parse(preferenceInput, now: now, previous: latestQuery, continuing: true,
                                  occasionHint: category, styleHint: requestedStyle ?? eventStyle)
        let window: OutfitQueryContext.Window
        if let time, case .future(let interval) = time.window {
            window = .future(DateInterval(start: max(interval.start, now), end: interval.end))
        } else { window = .now }
        let query = OutfitQueryContext(requestedAt: now, window: window, occasion: category ?? .everyday,
                                       style: parsed.style, colors: parsed.colors, excludedColors: parsed.excludedColors,
                                       practical: parsed.practical, timeNote: time?.note,
                                       occasionName: occasion, venue: venue, destination: destination, setting: setting)
        latestQuery = query

        let missing = Detail.allCases.filter { detail in
            switch detail {
            case .occasion: return occasion == nil
            case .when: return time == nil
            case .whereTo: return venue == nil && destination == nil && setting == nil
            }
        }
        if !acceptsDefaults && !missing.isEmpty {
            let question = Question(missing: missing)
            self.question = question
            return .clarify(question)
        }
        if acceptsDefaults {
            time = time ?? (.now, nil)
            occasion = occasion ?? query.occasion.rawValue
            if venue == nil && destination == nil && setting == nil { venue = "In zona" }
        }
        question = nil
        return .recommend(query)
    }

    static let allowedHints: Set<String> = ["comodo", "leggero", "a strati", "impermeabile", "scarpe chiuse", "senza giacca", "senza tacchi"]

    private static func hasClockEvidence(_ time: String) -> Bool {
        time.range(of: #"\b(?:(?:al(?:l[ea])?|dal(?:l[ea])?|ore|verso le|le)\s+(?:\d{1,2}|un[ao]?|due|tre|quattro|cinque|sei|sette|otto|nove|dieci|undici|dodici|tredici|quattordici|quindici|sedici|diciassette|diciotto|diciannove|venti|ventuno|ventidue|ventitre)|\d{1,2}[:.]\d{2})\b"#,
                   options: .regularExpression) != nil
    }

    private static func hasRelativeEvidence(_ time: String) -> Bool {
        OutfitLanguage.has(["tra", "fra"], in: time) && OutfitLanguage.has(["ora", "ore", "minuto", "minuti", "mezz'ora", "mezz'oretta"], in: time)
    }

    private typealias StatedTime = (window: OutfitQueryContext.Window, note: String?)

    private func mostSpecific(_ first: StatedTime?, _ second: StatedTime?) -> StatedTime? {
        guard let first, let second else { return first ?? second }
        if case .future(let a) = first.window, case .future(let b) = second.window {
            return a.duration <= b.duration ? first : second
        }
        return first
    }

    private func quote(_ proposed: String?, in message: String) -> String? {
        guard let value = proposed?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty, value.count <= 100,
              message.range(of: value, options: [.caseInsensitive, .diacriticInsensitive]) != nil else { return nil }
        return value
    }

    private static func localPlace(in message: String) -> (venue: String?, destination: String?, setting: OutfitQueryContext.Setting?) {
        let text = OutfitLanguage.normalize(message)
        let indoor = OutfitLanguage.has(["al chiuso", "dentro", "in ufficio", "in sede", "a casa", "in casa", "in palestra", "al ristorante",
                                        "in pizzeria", "al cinema", "in teatro", "a teatro", "in sala", "al museo", "in un locale"], in: text)
        let outdoor = OutfitLanguage.has(["all'aperto", "sotto il cielo", "in giardino", "in terrazza", "in spiaggia",
                                         "al parco", "in montagna", "in piazza", "in campeggio", "in strada"], in: text)
        let setting: OutfitQueryContext.Setting? = indoor && outdoor ? .mixed : indoor ? .indoors : outdoor ? .outdoors : nil
        let place = message.firstMatch(of: #/(?i:\b(?:a|ad|in))\s+(\p{Lu}[\p{L}'’\-]+(?:\s+\p{Lu}[\p{L}'’\-]+){0,2})\b/#)
            .map { String($0.1) }
            .flatMap { OutfitLanguage.has(["natale", "capodanno", "pasqua", "casa", "ufficio", "sede"], in: OutfitLanguage.normalize($0)) ? nil : $0 }
        return (setting?.rawValue, place, setting)
    }
}
