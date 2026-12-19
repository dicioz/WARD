import Foundation

struct OutfitPiece {
    let id: UUID
    let category: String
    let description: String
    let worn: Date?
    var color = ""
    var name = ""
}

struct OutfitSuggestion: Identifiable {
    let pieces: [OutfitPiece]
    let missing: [String]
    var id: [UUID] { pieces.map(\.id) }
}

struct AskedOutfit: Identifiable {
    let title: String
    let reason: String
    let outfit: OutfitSuggestion
    var id: [UUID] { outfit.id }
}

enum AskedOutfits {
    private enum Slot: Hashable { case top, bottom, dress, coat, shoes, extra, other }

    private struct Request {
        let query: OutfitQueryContext
        let conditions: DailyWeather
        let layer: Bool

        var rain: Bool { conditions.sky == .rain }
        var avoidCoat: Bool { query.practical.contains(.noCoat) }
        var light: Bool { query.practical.contains(.light) }
    }

    private static let baseSlots: Set<Slot> = [.top, .bottom, .dress]

    /// Al massimo tre proposte per risposta: la migliore e, se reggono il confronto, una o due alternative.
    static let maxProposals = 3
    /// Quanto può valere meno della prima, già scontata la somiglianza con le altre, una proposta in più.
    /// Così una variante che cambia solo un accessorio non conta come abbinamento diverso.
    private static let alternativeMargin = 30

    private struct Candidate {
        let piece: OutfitPiece
        let slot: Slot
        let color: String
        let words: String
        let waterproof: Bool
        let score: Int
    }

    private struct Option {
        let chosen: [Candidate]
        let missing: [String]
        let score: Int
        let ids: Set<UUID>
        let baseIDs: Set<UUID>

        var outfit: OutfitSuggestion { OutfitSuggestion(pieces: chosen.map(\.piece), missing: missing) }
    }

    static func suggest(_ pieces: [OutfitPiece], query: OutfitQueryContext, weather: WeatherSlotSummary,
                        excluding shown: Set<Set<UUID>> = [], calendar: Calendar = .current) -> [AskedOutfit] {
        let indoors = query.setting == .indoors
        let rain = query.practical.contains(.waterproof) || (weather.rain == true && !indoors)
        let layer = query.practical.contains(.layered) || weather.minimum < (indoors ? 10 : 16)
        let conditions = DailyWeather(degrees: Int((weather.average > 22 ? weather.average : weather.minimum).rounded()),
                                      sky: rain ? .rain : .cloudy)
        let request = Request(query: query, conditions: conditions, layer: layer)
        let selected = select(pieces, request: request, excluding: shown, calendar: calendar)
        return selected.map { option in
            let frequentlyUsed = selected.filter { $0.ids != option.ids }.reduce(into: Set<UUID>()) { ids, other in
                ids.formUnion(other.ids)
            }
            let focus = option.chosen.first { !frequentlyUsed.contains($0.piece.id) && !$0.piece.name.isEmpty }
            return describe(option, focus: focus?.piece.name, request: request, weather: weather, calendar: calendar)
        }
    }

    private static func select(_ pieces: [OutfitPiece], request: Request, excluding shown: Set<Set<UUID>> = [],
                               calendar: Calendar) -> [Option] {
        let day = calendar.startOfDay(for: request.query.start)
        let candidates = pieces.compactMap { candidate($0, request: request, day: day, calendar: calendar) }
        let pools = Dictionary(grouping: candidates, by: \.slot).mapValues { candidates in
            Array(candidates.sorted(by: betterCandidate).prefix(4))
        }

        var templates: [[Slot]] = []
        if pools[.dress] != nil { templates.append([.dress, .shoes]) }
        if pools[.top] != nil || pools[.bottom] != nil || templates.isEmpty { templates.append([.top, .bottom, .shoes]) }
        let options: [Option] = templates.flatMap { core in
            var selections: [[Candidate]] = [[]]
            for slot in core + [.coat, .extra] {
                guard let pool = pools[slot] else { continue }
                let variants = selections.flatMap { current in pool.map { current + [$0] } }
                selections = core.contains(slot) ? variants : selections + variants
            }
            return selections.compactMap { chosen -> Option? in
                guard !chosen.isEmpty else { return nil }
                return option(chosen, core: core, request: request)
            }
        }
        var remaining = options
        if !options.contains(where: { !$0.baseIDs.isEmpty }) {
            remaining += (pools[.other] ?? []).map {
                option([$0], core: [.top, .bottom, .shoes], request: request)
            }
        }
        if remaining.count == 1, let sole = remaining.first {
            for candidate in sole.chosen where baseSlots.contains(candidate.slot) {
                let core: [Slot] = candidate.slot == .dress ? [.dress, .shoes] : [.top, .bottom, .shoes]
                remaining.append(option([candidate], core: core, request: request))
            }
        }
        var selected: [Option] = []
        var seen = Set<Set<UUID>>()
        remaining = remaining.filter { seen.insert($0.ids).inserted }
        // Le proposte già viste non tornano e allontanano quelle quasi uguali.
        let previous = remaining.filter { shown.contains($0.ids) }
        remaining.removeAll { shown.contains($0.ids) }
        var bar: (rank: Int, missing: Int)?
        while !remaining.isEmpty, selected.count < maxProposals {
            let best = remaining.indices.min { lhs, rhs in
                let a = rank(remaining[lhs], against: previous + selected)
                let b = rank(remaining[rhs], against: previous + selected)
                if a != b { return a > b }
                return remaining[lhs].chosen.map(\.piece.id.uuidString)
                    .lexicographicallyPrecedes(remaining[rhs].chosen.map(\.piece.id.uuidString))
            }
            guard let best else { break }
            let score = rank(remaining[best], against: previous + selected)
            // La prima passa sempre; le alternative solo se complete quanto lei e non molto più deboli.
            if let bar, remaining[best].missing.count > bar.missing || score < bar.rank - alternativeMargin { break }
            if bar == nil { bar = (score, remaining[best].missing.count) }
            selected.append(remaining.remove(at: best))
        }
        return selected
    }

    private static func candidate(_ piece: OutfitPiece, request: Request, day: Date, calendar: Calendar) -> Candidate? {
        let query = request.query
        let words = OutfitLanguage.normalize(piece.description)
        let slot = slot(for: piece.category) ?? inferredSlot(words)
        let color = OutfitLanguage.normalize(piece.color)
        let waterproof = hasWaterproof(words)
        guard !query.excludedColors.contains(color),
              !(request.avoidCoat && slot == .coat),
              !(query.practical.contains(.noHeels) && slot == .shoes && words.contains("tacc")),
              !(query.practical.contains(.closedShoes) && slot == .shoes && isOpenShoe(words)) else { return nil }

        let days = piece.worn.map {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: $0), to: day).day ?? 0
        }
        var score = weatherSuitability(piece, weather: request.conditions) / 3 + (days.map { min(12, max(0, $0)) } ?? 13)
        if query.colors.contains(color) { score += 32 }
        let refined = ["blazer", "sartorial", "elegant", "mocassin", "oxford", "derby", "seta", "raso", "completo", "tacco"]
        let relaxed = ["jeans", "sneaker", "felpa", "tuta", "jogger", "bermuda"]
        switch query.style {
        case .elegant, .smart:
            if containsAny(refined, in: words) || piece.category == "Camicie" { score += 22 }
            if containsAny(relaxed, in: words) { score -= query.style == .elegant ? 28 : 10 }
        case .casual, .sporty:
            if containsAny(relaxed + ["sportiv", "running", "tecnic"], in: words) { score += 20 }
            if query.style == .sporty && containsAny(refined, in: words) { score -= 20 }
        }
        if query.practical.contains(.comfortable) {
            if containsAny(["sneaker", "tuta", "elastic", "cotone", "comod", "jogger"], in: words) { score += 18 }
            if containsAny(["tacc", "rigid"], in: words) { score -= 22 }
        }
        if request.light {
            if containsAny(["lino", "cotone", "legger"], in: words) { score += 18 }
            if containsAny(["piumin", "pile", "imbottit"], in: words) { score -= 26 }
        }
        return Candidate(piece: piece, slot: slot, color: color, words: words, waterproof: waterproof, score: score)
    }

    private static func slot(for category: String) -> Slot? {
        switch category {
        case "Maglieria", "Camicie", "Magliette": return .top
        case "Gonne", "Pantaloni": return .bottom
        case "Abiti": return .dress
        case "Capispalla": return .coat
        case "Scarpe": return .shoes
        case "Accessori": return .extra
        default: return nil
        }
    }

    private static func weatherSuitability(_ piece: OutfitPiece, weather: DailyWeather) -> Int {
        let words = piece.description.lowercased()
        var score = 0
        if weather.degrees < 16 || weather.sky == .wind {
            if piece.category == "Maglieria" || containsAny(["lana", "pile", "imbottit", "piumin", "termic"], in: words) { score += 60 }
        } else if weather.degrees > 22 {
            if piece.category == "Magliette" || containsAny(["lino", "legger", "cotone"], in: words) { score += 40 }
            if piece.category == "Maglieria" || containsAny(["lana", "pile", "piumin", "imbottit"], in: words) { score -= 65 }
        }
        if weather.sky == .rain {
            if containsAny(["impermeabil", "antipioggia", "gore-tex", "gomma", "ombrello"], in: words) { score += 120 }
            if containsAny(["sandali", "infradito", "scamosciat"], in: words) { score -= 120 }
        }
        return score
    }

    private static func inferredSlot(_ words: String) -> Slot {
        let hints: [(Slot, [String])] = [
            (.coat, ["giacca", "blazer", "cappotto", "parka", "trench", "piumino", "giubbotto", "impermeabile"]),
            (.shoes, ["scarpa", "scarpe", "sneaker", "sneakers", "stivali", "mocassini", "sandali"]),
            (.bottom, ["pantaloni", "pantalone", "jeans", "gonna", "gonne", "bermuda", "jogger", "leggings", "shorts"]),
            (.top, ["maglia", "maglietta", "camicia", "felpa", "maglione", "cardigan", "polo", "top", "t-shirt"]),
            (.dress, ["abito", "vestito", "vestitino"]),
            (.extra, ["borsa", "cintura", "sciarpa", "ombrello", "zaino", "cappello"])
        ]
        return hints.first { OutfitLanguage.has($0.1, in: words) }?.0 ?? .other
    }

    private static func betterCandidate(_ a: Candidate, _ b: Candidate) -> Bool {
        a.score == b.score ? a.piece.id.uuidString < b.piece.id.uuidString : a.score > b.score
    }

    private static func option(_ chosen: [Candidate], core: [Slot], request: Request) -> Option {
        let colors = request.query.colors
        let slots = Set(chosen.map(\.slot))
        let coat = slots.contains(.coat)
        var missing = core.filter { !slots.contains($0) }.compactMap { slot -> String? in
            switch slot {
            case .top: return "un capo sopra"
            case .bottom: return "pantaloni o gonna"
            case .shoes: return "un paio di scarpe"
            case .dress, .coat, .extra, .other: return nil
            }
        }
        let warmTop = chosen.contains { $0.slot == .top && ($0.piece.category == "Maglieria" || containsAny(["felpa", "lana", "pile"], in: $0.words)) }
        if request.rain && !hasRainProtection(chosen) { missing.append("una protezione per la pioggia") }
        if request.layer && !coat && (!request.avoidCoat || !warmTop) {
            missing.append(request.avoidCoat ? "uno strato caldo" : "uno strato esterno")
        }
        let mainColors = Set(chosen.lazy.filter { $0.slot != .extra }.map(\.color)).intersection(Set(OutfitLanguage.colorWords.keys))
        let accents = mainColors.subtracting(OutfitLanguage.neutrals)
        var score = chosen.reduce(0) { $0 + $1.score } / chosen.count
        score -= 140 * missing.count
        score += accents.count <= 1 ? 12 : -7 * (accents.count - 1)
        if coat && !request.layer { score -= request.light ? 30 : 12 }
        if !colors.isEmpty && !chosen.contains(where: { colors.contains($0.color) }) { score -= 20 }
        let ids = Set(chosen.map(\.piece.id))
        let baseIDs = Set(chosen.filter { baseSlots.contains($0.slot) }.map(\.piece.id))
        return Option(chosen: chosen, missing: missing, score: score, ids: ids, baseIDs: baseIDs)
    }

    private static func rank(_ option: Option, against selected: [Option]) -> Int {
        let overlap = selected.map { other in
            return 24 * option.baseIDs.intersection(other.baseIDs).count / max(1, option.baseIDs.union(other.baseIDs).count)
                + 12 * option.ids.intersection(other.ids).count / max(1, option.ids.union(other.ids).count)
        }.max() ?? 0
        return option.score - overlap
    }

    private static func describe(_ option: Option, focus: String?, request: Request, weather: WeatherSlotSummary,
                                 calendar: Calendar) -> AskedOutfit {
        let query = request.query
        let chosen = option.chosen
        let hasCoat = chosen.contains { $0.slot == .coat }
        let palette = Set(chosen.map(\.color)).intersection(Set(OutfitLanguage.colorWords.keys))
        let requested = palette.intersection(query.colors).sorted()
        let title: String
        if let focus, focus.count <= 28 { title = "\(query.style.rawValue) · \(focus)" }
        else if !requested.isEmpty { title = "\(query.style.rawValue) in \(requested.joined(separator: " e "))" }
        else if hasCoat { title = "\(query.style.rawValue) a strati" }
        else if !palette.isEmpty, palette.isSubset(of: OutfitLanguage.neutrals) { title = "\(query.style.rawValue) in toni neutri" }
        else if let accent = palette.subtracting(OutfitLanguage.neutrals).sorted().first { title = "\(query.style.rawValue) con un tocco \(accent)" }
        else { title = query.style.rawValue }

        let degrees = Int(weather.minimum.rounded())
        let occasion = query.occasionName ?? query.occasion.rawValue
        let places = [query.venue, query.destination].compactMap { $0 }.filter {
            !OutfitLanguage.normalize(occasion).contains(OutfitLanguage.normalize($0))
        }
        let context = ([occasion] + places + [query.timeLabel(calendar: calendar)]).joined(separator: " · ")
        let thermal: String
        if request.rain {
            thermal = hasRainProtection(chosen) ? "Con protezione indicata nei tuoi capi per la pioggia." : "Da integrare per ripararti dalla pioggia."
        } else if hasCoat {
            thermal = "Capospalla da aggiungere se serve, con minime di \(degrees) °C."
        } else if weather.minimum < 16 {
            thermal = "Per una fascia fresca, con minime di \(degrees) °C."
        } else if weather.average > 22 {
            thermal = "Senza capospalla per una fascia calda."
        } else {
            thermal = "Per una fascia mite, intorno a \(Int(weather.average.rounded())) °C."
        }
        let preference = !query.colors.isEmpty && requested.isEmpty ? " Nessun capo di questa proposta ha il colore richiesto." : ""
        return AskedOutfit(title: title, reason: context + ". " + thermal + preference, outfit: option.outfit)
    }

    private static func containsAny(_ terms: [String], in words: String) -> Bool { terms.contains { words.contains($0) } }
    private static func isOpenShoe(_ words: String) -> Bool { containsAny(["sandal", "infradit", "ciabatt", "sabot"], in: words) }
    private static func hasWaterproof(_ words: String) -> Bool { containsAny(["impermeabil", "antipioggia", "idrorepellen", "gore-tex"], in: words) }
    private static func hasRainProtection(_ chosen: [Candidate]) -> Bool {
        chosen.contains { ($0.slot == .coat && $0.waterproof) || ($0.slot == .extra && $0.words.contains("ombrello")) }
    }
}
