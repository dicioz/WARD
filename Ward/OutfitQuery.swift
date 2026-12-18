import Foundation

struct OutfitQueryContext {
    enum Window: Equatable {
        case now
        case future(DateInterval)
    }

    enum Occasion: String {
        case everyday = "Tempo libero"
        case coffee = "Caffè"
        case office = "Ufficio"
        case dinner = "Cena fuori"
        case ceremony = "Cerimonia"
        case active = "Attività all’aperto"
        case exercise = "Sport"
    }

    enum Style: String {
        case casual = "Casual"
        case smart = "Curato"
        case elegant = "Elegante"
        case sporty = "Sportivo"
    }

    enum Practical: Hashable {
        case comfortable, light, layered, waterproof, closedShoes, noCoat, noHeels
    }

    enum Setting: String {
        case indoors = "Al chiuso"
        case outdoors = "All’aperto"
        case mixed = "Tra interno ed esterno"
    }

    let requestedAt: Date
    let window: Window
    let occasion: Occasion
    let style: Style
    let colors: Set<String>
    let excludedColors: Set<String>
    let practical: Set<Practical>
    let timeNote: String?
    var occasionName: String? = nil
    var venue: String? = nil
    var destination: String? = nil
    var setting: Setting? = nil

    var start: Date {
        if case .future(let interval) = window { return interval.start }
        return requestedAt
    }

    func timeLabel(calendar: Calendar = .current) -> String {
        guard case .future(let range) = window else { return "Adesso" }
        func dayLabel(_ date: Date) -> String {
            if calendar.isDate(date, inSameDayAs: requestedAt) { return "Oggi" }
            if let tomorrow = calendar.date(byAdding: .day, value: 1, to: requestedAt),
               calendar.isDate(date, inSameDayAs: tomorrow) { return "Domani" }
            let format = Date.FormatStyle(locale: Locale(identifier: "it_IT"), calendar: calendar, timeZone: calendar.timeZone)
            return date.formatted(format.weekday(.wide).day().month())
        }
        let first = OutfitLanguage.hour(range.start, calendar: calendar)
        let last = OutfitLanguage.hour(range.end, calendar: calendar)
        let nextDay = calendar.isDate(range.start, inSameDayAs: range.end) ? "" : dayLabel(range.end).lowercased() + " "
        return "\(dayLabel(range.start)), \(first)–\(nextDay)\(last)"
    }
}

enum OutfitLanguage {
    static func normalize(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "it"))
            .replacingOccurrences(of: "’", with: "'")
    }

    static func has(_ terms: [String], in text: String) -> Bool {
        terms.contains { term in
            text.range(of: "\\b" + NSRegularExpression.escapedPattern(for: term) + "\\b", options: .regularExpression) != nil
        }
    }

    static func hour(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    static let colorWords: [String: [String]] = [
        "avorio": ["avorio", "crema"], "sabbia": ["sabbia"], "oliva": ["oliva"], "indaco": ["indaco"],
        "nero": ["nero", "nera", "neri", "nere"], "bianco": ["bianco", "bianca", "bianchi", "bianche"],
        "grigio": ["grigio", "grigia", "grigi", "grigie"], "marrone": ["marrone", "marroni"],
        "blu": ["blu", "navy", "azzurro", "azzurra", "azzurri", "azzurre", "celeste", "celesti"],
        "rosso": ["rosso", "rossa", "rossi", "rosse"], "rosa": ["rosa"],
        "verde": ["verde", "verdi"], "giallo": ["giallo", "gialla", "gialli", "gialle"],
        "viola": ["viola", "lilla"], "arancione": ["arancione", "arancioni"],
        "beige": ["beige"], "bordeaux": ["bordeaux", "borgogna"]
    ]
    static let neutrals: Set<String> = ["avorio", "sabbia", "nero", "bianco", "grigio", "beige", "marrone"]
    static let lightColors: Set<String> = ["bianco", "avorio", "sabbia", "beige", "rosa", "giallo"]
    static let darkColors: Set<String> = ["nero", "indaco", "bordeaux", "marrone", "blu", "oliva"]

    static func colors(in text: String) -> Set<String> {
        var matches = Set(colorWords.compactMap { has($0.value, in: text) ? $0.key : nil })
        if has(["colori neutri", "toni neutri", "monocromatico", "monocromatica"], in: text) { matches.formUnion(neutrals) }
        if has(["chiaro", "chiara", "chiari", "chiare"], in: text) { matches.formUnion(lightColors) }
        if has(["scuro", "scura", "scuri", "scure"], in: text) { matches.formUnion(darkColors) }
        return matches
    }
}

struct OutfitQueryParser {
    var calendar = Calendar.current

    func parse(_ message: String, now: Date, previous: OutfitQueryContext? = nil,
               continuing: Bool = false, occasionHint: OutfitQueryContext.Occasion? = nil,
               styleHint: OutfitQueryContext.Style? = nil) -> OutfitQueryContext {
        let text = OutfitLanguage.normalize(message)
        let terms = preferenceClauses(text)
        func wants(_ words: [String]) -> Bool { OutfitLanguage.has(words, in: terms.yes) }
        func avoids(_ words: [String]) -> Bool { OutfitLanguage.has(words, in: terms.no) }

        let occasions: [(OutfitQueryContext.Occasion, [String])] = [
            (.ceremony, ["matrimonio", "cerimonia", "battesimo", "comunione", "gala", "laurea", "ricevimento", "nozze"]),
            (.office, ["ufficio", "riunione", "colloquio", "lavoro", "meeting", "business"]),
            (.dinner, ["cena", "pranzo", "ristorante", "pizzeria", "aperitivo", "appuntamento"]),
            (.exercise, ["palestra", "allenamento", "corsa", "sport"]),
            (.active, ["passeggiata", "camminata", "escursione", "trekking", "parco", "bicicletta", "bici", "gita"]),
            (.coffee, ["caffe", "bar", "colazione", "brunch"]),
            (.everyday, ["tutti i giorni", "quotidiano", "commissioni", "giornata normale", "tempo libero"])
        ]
        let occasion = occasionHint ?? occasions.first { wants($0.1) }?.0
        let style = statedStyle(in: terms) ?? styleHint
        let time = timing(text, now: now)
        let colors = OutfitLanguage.colors(in: terms.yes)
        let excluded = OutfitLanguage.colors(in: terms.no)
        let practical: [(OutfitQueryContext.Practical, Bool)] = [
            (.comfortable, wants(["comodo", "comoda", "comodi", "comode", "comodita", "pratico", "pratica",
                                 "non mi stringa", "senza stringere", "tanto da camminare", "a lungo in piedi"])),
            (.light, wants(["leggero", "leggera", "leggeri", "leggere", "fresco", "fresca"])),
            (.layered, wants(["a strati", "a cipolla", "coperto", "coperta", "caldo", "calda"])),
            (.waterproof, wants(["impermeabile", "impermeabili", "antipioggia", "pioggia"])),
            (.closedShoes, wants(["scarpe chiuse", "scarpe chiusa"]) || avoids(["sandali", "infradito"])),
            (.noCoat, avoids(["giacca", "giacche", "cappotto", "capospalla", "giubbotto"])),
            (.noHeels, avoids(["tacchi", "tacco"]) || wants(["scarpe basse"]))
        ]
        let selected = Set(practical.filter { $0.1 }.map(\.0))
        let followUp = previous.flatMap { old in
            continuing || (occasion == nil && (style != nil || !colors.isEmpty || !excluded.isEmpty || !selected.isEmpty || time != nil)) ? old : nil
        }
        let targetOccasion = occasion ?? followUp?.occasion ?? .everyday
        var window = time?.window ?? followUp?.window ?? .now
        if case .future(let interval) = window {
            window = interval.end > now ? .future(DateInterval(start: max(interval.start, now), end: interval.end)) : .now
        }
        let rejected = (followUp?.excludedColors ?? []).subtracting(colors).union(excluded)
        var requirements = (followUp?.practical ?? []).union(selected)
        if wants(["giacca", "giacche", "cappotto", "capospalla"]) { requirements.remove(.noCoat) }
        if wants(["tacchi", "tacco"]) { requirements.remove(.noHeels) }
        return OutfitQueryContext(
            requestedAt: now, window: window, occasion: targetOccasion,
            style: style ?? (occasion != nil && occasion != followUp?.occasion ? nil : followUp?.style) ?? defaultStyle(targetOccasion),
            colors: (colors.isEmpty ? followUp?.colors ?? [] : colors).subtracting(rejected),
            excludedColors: rejected, practical: requirements, timeNote: time?.note
        )
    }

    func statedTime(in text: String, now: Date, continuingOn day: Date? = nil) -> (window: OutfitQueryContext.Window, note: String?)? {
        timing(OutfitLanguage.normalize(text), now: now, continuingOn: day).map { ($0.window, $0.note) }
    }

    func statedStyle(in message: String) -> OutfitQueryContext.Style? {
        statedStyle(in: preferenceClauses(OutfitLanguage.normalize(message)))
    }

    private func statedStyle(in terms: (yes: String, no: String)) -> OutfitQueryContext.Style? {
        let styles: [(OutfitQueryContext.Style, [String])] = [
            (.smart, ["smart casual", "casual chic", "semi formale", "curato", "curata", "professionale"]),
            (.elegant, ["elegante", "formale", "chic"]),
            (.sporty, ["sportivo", "sportiva", "athleisure"]),
            (.casual, ["casual", "informale", "semplice", "sobrio", "sobria"])
        ]
        return styles.first { OutfitLanguage.has($0.1, in: terms.yes) && !OutfitLanguage.has($0.1, in: terms.no) }?.0
    }

    private func defaultStyle(_ occasion: OutfitQueryContext.Occasion) -> OutfitQueryContext.Style {
        switch occasion {
        case .ceremony: return .elegant
        case .office, .dinner: return .smart
        case .active, .exercise: return .sporty
        case .everyday, .coffee: return .casual
        }
    }

    private func preferenceClauses(_ text: String) -> (yes: String, no: String) {
        let pattern = #/\b(?:senza|evita(?:re)?|niente|non\s+(?:voglio|mettere|uso|usare)|no)\b[^;.!?]*?(?=\b(?:ma|pero|preferisco|vorrei|meglio|con)\b|[;.!?]|$)/#
        let matches = text.matches(of: pattern)
        var positive = text
        for match in matches.reversed() { positive.replaceSubrange(match.range, with: " ") }
        return (positive, matches.map { String($0.output) }.joined(separator: " "))
    }

    private struct Timing {
        let window: OutfitQueryContext.Window
        var note: String?
    }

    private enum Part {
        case morning, afternoon, evening, night, noon

        var hours: (start: Int, end: Int) {
            switch self {
            case .morning: return (6, 12)
            case .afternoon: return (12, 18)
            case .evening: return (18, 24)
            case .night: return (22, 30)
            case .noon: return (12, 14)
            }
        }
    }

    private func timing(_ text: String, now: Date, continuingOn day: Date? = nil) -> Timing? {
        if OutfitLanguage.has(["adesso", "subito", "in questo momento", "tra poco", "fra poco"], in: text) {
            return Timing(window: .now)
        }
        let today = calendar.startOfDay(for: now)
        let thisMorning = OutfitLanguage.has(["stamattina", "stamani"], in: text)
        let tomorrowMorning = OutfitLanguage.has(["domattina", "domani mattina"], in: text)
        let tonight = OutfitLanguage.has(["stasera", "questa sera"], in: text)
        let thisNight = OutfitLanguage.has(["stanotte", "questa notte"], in: text)
        let explicitToday = thisMorning || tonight || thisNight || OutfitLanguage.has(["oggi"], in: text)
        let dayOffset: Int? = OutfitLanguage.has(["dopodomani", "dopo domani"], in: text) ? 2 :
            (tomorrowMorning || OutfitLanguage.has(["domani"], in: text) ? 1 : (explicitToday ? 0 : nil))

        if let relative = text.firstMatch(of: #/\b(?:tra|fra)\s+(\d{1,2}|un[ao]?|due|tre|quattro|cinque|mezz[ao]?)['\s]+(or[ae]|minut[oi])\b/#) {
            let words = ["un": 1, "una": 1, "uno": 1, "due": 2, "tre": 3, "quattro": 4, "cinque": 5]
            let value = String(relative.1)
            let factor = relative.2.hasPrefix("or") ? 60 : 1
            let minutes = value.hasPrefix("mezz") ? 30 : (Int(value) ?? words[value] ?? 0) * factor
            let start = now.addingTimeInterval(Double(minutes) * 60)
            return interval(from: start, until: start.addingTimeInterval(3 * 3600), now: now)
        }

        let part: Part?
        if thisNight || OutfitLanguage.has(["notte", "notturno"], in: text) { part = .night }
        else if tonight || OutfitLanguage.has(["sera", "serata", "all'imbrunire", "al tramonto", "sul fare della sera"], in: text) { part = .evening }
        else if thisMorning || tomorrowMorning || OutfitLanguage.has(["mattina", "mattino", "mattinata", "all'alba"], in: text) { part = .morning }
        else if OutfitLanguage.has(["pomeriggio"], in: text) { part = .afternoon }
        else if OutfitLanguage.has(["mezzogiorno"], in: text) { part = .noon }
        else { part = nil }

        let weekdays = ["domenica", "lunedi", "martedi", "mercoledi", "giovedi", "venerdi", "sabato"]
        let weekday = weekdays.firstIndex { OutfitLanguage.has([$0], in: text) }.map { $0 + 1 }
        let weekdayDelta = weekday.map { ($0 - calendar.component(.weekday, from: today) + 7) % 7 }
        let weekdayOffset = weekdayDelta.map { $0 == 0 && OutfitLanguage.has(["prossimo", "prossima"], in: text) ? 7 : $0 }
        let specifiedDay = dayOffset ?? weekdayOffset
        let explicitDate = calendarDate(in: text, today: today)
        let anchor = explicitDate ?? (specifiedDay.flatMap { calendar.date(byAdding: .day, value: $0, to: today) }) ?? day ?? today

        let clocks = text.matches(of: #/\b(?:(?:dalle?|alle?|ore|verso|fino alle?)\s+([01]?\d|2[0-3])(?:[:.]([0-5]\d))?(?![:.][0-9])|([01]?\d|2[0-3])[:.]([0-5]\d))\b/#)
        if let first = clocks.first {
            func components(_ clock: (Substring, Substring?, Substring?, Substring?, Substring?)) -> (Int, Int) {
                var hour = Int(clock.1 ?? clock.3 ?? "0") ?? 0
                if hour < 12, hour >= 1, part == .evening || part == .afternoon { hour += 12 }
                return (hour, Int(clock.2 ?? clock.4 ?? "0") ?? 0)
            }
            let (hour, minute) = components(first.output)
            let afterMidnight = part == .night && hour < 6
                && (!thisNight || calendar.component(.hour, from: now) >= 6)
            guard var start = clock(hour, minute, on: anchor, offset: afterMidnight ? 1 : 0) else { return Timing(window: .now) }
            if start < now, calendar.isDate(start, inSameDayAs: now), !explicitToday, explicitDate == nil, day == nil, dayOffset == nil {
                start = clock(hour, minute, on: anchor, offset: weekday == nil ? 1 : 7) ?? start
            }
            var end = start.addingTimeInterval(3 * 3600)
            if let second = clocks.dropFirst().first {
                let (endHour, endMinute) = components(second.output)
                if let sameDay = clock(endHour, endMinute, on: start) {
                    end = sameDay > start ? sameDay : clock(endHour, endMinute, on: start, offset: 1) ?? end
                }
            }
            return interval(from: start, until: end, now: now)
        }

        if let part {
            let hours = part.hours
            if thisNight && calendar.component(.hour, from: now) < 6,
               let end = clock(6, on: today) {
                return interval(from: now, until: end, now: now)
            }
            guard let start = clock(hours.start, on: anchor), let end = clock(hours.end, on: anchor) else { return nil }
            if end <= now, !explicitToday, explicitDate == nil, day == nil, dayOffset == nil {
                let offset = weekday == nil ? 1 : 7
                if let nextStart = clock(hours.start, on: anchor, offset: offset), let nextEnd = clock(hours.end, on: anchor, offset: offset) {
                    return interval(from: nextStart, until: nextEnd, now: now)
                }
            }
            return interval(from: start, until: end, now: now)
        }
        guard specifiedDay.map({ $0 > 0 }) == true || explicitDate != nil else {
            let nowPhrases = ["esco ora", "vado ora", "ora esco", "ora vado", "proprio ora"]
            return explicitToday || text == "ora" || OutfitLanguage.has(nowPhrases, in: text) ? Timing(window: .now) : nil
        }
        guard let start = clock(8, on: anchor), let end = clock(20, on: anchor) else { return nil }
        return interval(from: start, until: end, now: now)
    }

    private func calendarDate(in text: String, today: Date) -> Date? {
        var day: Int
        var month: Int
        let year: Int?
        if let iso = text.firstMatch(of: #/\b(20\d{2})-(\d{1,2})-(\d{1,2})\b/#) {
            year = Int(iso.1)
            month = Int(iso.2) ?? 0
            day = Int(iso.3) ?? 0
        } else if let numeric = text.firstMatch(of: #/\b(\d{1,2})\/(\d{1,2})(?:\/(20\d{2}))?\b/#) {
            day = Int(numeric.1) ?? 0
            month = Int(numeric.2) ?? 0
            year = numeric.3.flatMap { Int($0) }
        } else if let written = text.firstMatch(of: #/\b(\d{1,2})\s+(gennaio|febbraio|marzo|aprile|maggio|giugno|luglio|agosto|settembre|ottobre|novembre|dicembre)(?:\s+(20\d{2}))?\b/#) {
            let months = ["gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto", "settembre", "ottobre", "novembre", "dicembre"]
            day = Int(written.1) ?? 0
            month = (months.firstIndex(of: String(written.2)) ?? -1) + 1
            year = written.3.flatMap { Int($0) }
        } else { return nil }
        guard (1...31).contains(day), (1...12).contains(month) else { return nil }
        func date(year: Int) -> Date? {
            guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
                  calendar.component(.day, from: date) == day else { return nil }
            return date
        }
        let currentYear = calendar.component(.year, from: today)
        if let year { return date(year: year) }
        if let thisYear = date(year: currentYear), thisYear >= today { return thisYear }
        return date(year: currentYear + 1)
    }

    private func clock(_ hour: Int, _ minute: Int = 0, on date: Date, offset: Int = 0) -> Date? {
        guard let day = calendar.date(byAdding: .day, value: offset + hour / 24, to: calendar.startOfDay(for: date)) else { return nil }
        return calendar.nextDate(after: day.addingTimeInterval(-1),
                                 matching: DateComponents(hour: hour % 24, minute: minute, second: 0),
                                 matchingPolicy: .nextTimePreservingSmallerComponents, repeatedTimePolicy: .first,
                                 direction: .forward)
    }

    private func interval(from start: Date, until end: Date, now: Date) -> Timing {
        guard end > now else {
            return Timing(window: .now, note: "La fascia indicata è già passata. Uso le condizioni di adesso.")
        }
        return Timing(window: .future(DateInterval(start: max(start, now), end: end)))
    }
}
