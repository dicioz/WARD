import Foundation
import Vision

struct ReceiptDetails {
    var store = ""
    var code = ""
    var price = ""
    var page = ""

    var pageURL: URL? {
        guard let components = URLComponents(string: page.trimmed),
              ["https", "http"].contains(components.scheme?.lowercased() ?? ""),
              let host = components.host, !host.isEmpty, components.user == nil, components.password == nil
        else { return nil }
        return components.url
    }

    func searchURL(name: String, brand: String) -> URL? {
        let item = code.trimmed.isEmpty ? name.trimmed : code.trimmed
        guard !item.isEmpty else { return nil }
        var terms: [String] = []
        for term in [store.trimmed, brand.trimmed, item] where !term.isEmpty {
            if !terms.contains(where: { $0.compare(term, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
                terms.append(String(term.prefix(100)))
            }
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "duckduckgo.com"
        components.path = "/"
        components.queryItems = [URLQueryItem(name: "q", value: terms.joined(separator: " "))]
        return components.url
    }
}

struct ReceiptArticle: Identifiable {
    let id = UUID()
    var fields = Fields()
    var receipt = ReceiptDetails()
    var selected = true

    var title: String {
        if fields.valid { return fields.name.trimmed }
        if !receipt.code.trimmed.isEmpty { return "Articolo \(receipt.code.trimmed)" }
        return "Capo da nominare"
    }

    var canSave: Bool {
        (fields.hasDetails || !receipt.code.trimmed.isEmpty || !receipt.price.trimmed.isEmpty || receipt.pageURL != nil)
            && (receipt.page.trimmed.isEmpty || receipt.pageURL != nil)
    }
}

/// Un frammento di testo letto sulla foto, in coordinate normalizzate con l'origine in basso.
struct ReceiptFragment {
    var text: String
    var left: CGPoint
    var right: CGPoint
    var height: Double
}

enum ReceiptLayout {
    /// Ricompone le righe stampate: descrizione a sinistra e prezzo a destra tornano sulla stessa riga,
    /// anche se la foto è un po' storta e il riconoscimento legge lo scontrino a colonne.
    static func rows(_ fragments: [ReceiptFragment]) -> [String] {
        let slopes = fragments.filter { $0.right.x - $0.left.x > 0.15 }
            .map { ($0.right.y - $0.left.y) / ($0.right.x - $0.left.x) }.sorted()
        let slope = slopes.isEmpty ? 0 : slopes[slopes.count / 2]
        func level(_ item: ReceiptFragment) -> Double {
            (item.left.y + item.right.y) / 2 - slope * (item.left.x + item.right.x) / 2
        }
        var rows: [(level: Double, height: Double, items: [ReceiptFragment])] = []
        for item in fragments.sorted(by: { level($0) > level($1) }) {
            let position = level(item)
            if let last = rows.last, abs(last.level - position) < 0.5 * min(last.height, item.height) {
                rows[rows.count - 1].items.append(item)
            } else {
                rows.append((position, item.height, [item]))
            }
        }
        return rows.map { row in row.items.sorted { $0.left.x < $1.left.x }.map(\.text).joined(separator: " ") }
    }
}

/// Propone solo ciò che è davvero un capo: una riga con un nome di abbigliamento e un prezzo o un codice.
/// Nel dubbio non propone nulla; la persona può sempre aggiungere una riga a mano.
enum ReceiptParser {
    private static let pricePattern = #/(?i)(?:^|\s)(?:EUR\s*|€\s*)?(-?(?:\d{1,3}(?:\.\d{3})+,\s?\d{2}|\d{1,5}[,.]\s?\d{2})-?)(?:\s*(?:€|EUR))?(?:\s+[A-D*])?\s*$/#
    private static let vatPattern = #/(?:^|\s)(?:4|5|10|22)(?:[,.]00)?\s*%|\s(?:4|5|10|22)[,.]00\s*$/#
    private static let vatAmount = #/^(?:4|5|10|22)[,.]00$/#
    private static let quantity = #/(?i)^\d{1,2}\s*(?:[x*]|pz\.?|n\.?)\s+/#
    private static let explicitCode = #/(?i)\b(?:sku|cod(?:ice)?\.?(?:\s+art(?:icolo)?\.?)?|art(?:icolo)?\.?(?=\s*[:#-]?\s*\d)|ref(?:erence)?\.?)\s*[:#-]?\s*([A-Z0-9][A-Z0-9_\/.-]{3,30})\b/#
    private static let implicitCode = #/(?i)(?:^|\s)([A-Z0-9][A-Z0-9_\/.-]{4,24})(?=\s|$)/#
    private static let sizePattern = #/(?i)\b(?:taglia|tg\.?|size)\s*[:=-]?\s*(XXXS|XXS|XS|S|M|L|XL|XXL|XXXL|[0-9]{2}(?:[,.][05])?)\b/#
    private static let brandPattern = #/(?i)^(?:marca|brand)\s*[:=-]?\s*(.+)$/#
    /// Parole che, a inizio riga, escludono la riga.
    private static let ignored = #/(?i)^(?:(?:sub\s*)?total[ei]?|importo|iva|di\s+cui|imponibile|sconto|discount|promo(?:zione)?|pagamento|payment|resto|change|contanti|cash|corrispettivo|carta|tessera|fidelity|punti|transazione|documento|scontrino|ricevuta|receipt|res[oia]|cambi[oa]?|refund|grazie|thank\s+you|data|ora|reparto|rep\.?|busta|sacchetto|shopping\s+bag|buono|gift|spedizione|via|viale|piazza|piazzale|corso|largo|strada|loc\.?|v\.le|c\.so|p\.zza)(?![a-zà-ù])/#
    /// Dati dello scontrino che non compaiono mai nella riga di un capo.
    private static let noise = #/(?i)\+39|\b(?:num\.?\s*tel|tel(?:efono)?|fax|cell|p\.?\s*iva|partita\s+iva|c\.\s?f\.|cod(?:ice)?\.?\s+fisc(?:ale)?|matricola|mairicola|registro|r\.?e\.?a|aee|raee|lotteria|server|cassa|cassiere|operatore|prov|cap\s+\d{5}|stan|aut(?:orizzazione)?|a\.?\s?id|terminale?|tml|acquirer|esercente|commer\w*|bancomat|pagobancomat|visa|mastercard|maestro|contactless|iban|capitale|sede\s+legale|imponibile|totale)\b|www\.|https?:|@|\b\d{4}-\d{2}-\d{2}|\b\d{1,2}[\/.-]\d{1,2}[\/.-]\d{2,4}\b|\b\d{1,2}:\d{2}\b|^\d{5}\s+[a-z]|\([A-Z]{2}\)\s*$/#
    private static let totalLine = #/(?i)^(?:sub\s*)?total[ei]?\b/#
    private static let columnTitles = #/(?i)\bdescrizione\b/#
    private static let shop = #/(?i)\b(?:shop|store|boutique|s\.?r\.?l|s\.?p\.?a)\b/#
    private static let garment = #/(?i)\b(?:t[\s-]?shirts?|tee|magli[ae]|magliett[ae]|maglion[ei]|maglioncin[oi]|felp[ae]|camici[ae]|camicett[ae]|giacc[ah]\w*|giacc|giubb\w*|giub|piumin[oi]|parka|trench|impermeabil[ei]|gilet|panciott[oi]|soprabit[oi]|pantalon\w*|pantaloncin[oi]|pant|bermuda|jeans|chino|jogger|gonn[ae]|minigonn[ae]|abit[oi]|abitin[oi]|vestit[oi]|complet[oi]|tut[ae]|salopette|cappott[oi]|scarp[ae]|stival\w*|sandal[oi]|mocassin[oi]|ciabatt[ae]|infradito|sneakers?|bors[ae]|borsett[ae]|zain[oi]|pol[oa]|shorts|leggings?|blazer|top|canott\w*|body|bluse?|blus[ae]|cardigan|pullover|dolcevita|hoodie|sweater|sweatshirt|trousers|pants|dress|skirt|shirt|coat|jacket|shoes|boots|bag|denim|sciarp[ae]|foulard|guant[oi]|cappell\w*|berrett[oi]|cravatt[ae]|cintur[ae]|calz[ae]|calzin[oi]|calzettoni|collant|slip|boxer|mutand[ae]|reggisen[oi]|pigiam[ai]|costum[ei])\b/#

    private struct Row {
        var text: String
        var title = ""
        var price = ""
        var size = ""
        var code = ""
        var excluded = false
        var isGarment = false
    }

    static func parse(pages: [String]) -> [ReceiptArticle] {
        let sheets = pages.map { $0.components(separatedBy: .newlines).map(\.trimmed).filter { !$0.isEmpty } }
        let store = sheets.joined().prefix(8).first(where: isStore) ?? ""
        let certain = sheets.flatMap { page -> [ReceiptArticle] in
            let inside = garments(in: itemArea(page), store: store)
            // Se il totale è stato letto fuori posto, i capi possono trovarsi dopo.
            return inside.isEmpty ? garments(in: page, store: store) : inside
        }
        if !certain.isEmpty { return certain }
        return sheets.flatMap { uncertain(in: $0, store: store) }
    }

    private static func isExcluded(_ text: String) -> Bool {
        text.firstMatch(of: ignored) != nil || text.firstMatch(of: noise) != nil || text.firstMatch(of: columnTitles) != nil
    }

    private static func isStore(_ text: String) -> Bool {
        !isExcluded(text) && text.firstMatch(of: pricePattern) == nil
            && (text.firstMatch(of: garment) == nil || text.firstMatch(of: shop) != nil)
            && text.firstMatch(of: explicitCode) == nil && text.firstMatch(of: sizePattern) == nil
            && text.firstMatch(of: brandPattern) == nil && text.rangeOfCharacter(from: .letters) != nil
            && text.count <= 80
    }

    /// Gli articoli stanno dopo l'intestazione delle colonne, se c'è, e prima del primo totale.
    private static func itemArea(_ lines: [String]) -> [String] {
        let start = lines.firstIndex { $0.firstMatch(of: columnTitles) != nil }.map { $0 + 1 } ?? 0
        let end = lines[start...].firstIndex { $0.firstMatch(of: totalLine) != nil } ?? lines.endIndex
        return Array(lines[start..<end])
    }

    private static func read(_ text: String) -> Row {
        var row = Row(text: text, excluded: isExcluded(text))
        guard !row.excluded else { return row }
        var title = text
        if let match = title.firstMatch(of: pricePattern) {
            row.price = match.1.filter { !$0.isWhitespace }
            title.removeSubrange(match.range)
            // Storni e sconti non sono capi; sotto l'euro ci sono solo buste e contributi.
            if row.price.contains("-") || row.price.hasPrefix("0,") || row.price.hasPrefix("0.") {
                row.excluded = true
                return row
            }
        }
        if let match = title.firstMatch(of: vatPattern) { title.replaceSubrange(match.range, with: " ") }
        if let match = title.firstMatch(of: sizePattern) {
            row.size = String(match.1).uppercased()
            title.replaceSubrange(match.range, with: " ")
        }
        title = title.trimmed
        if let match = (title + " ").firstMatch(of: quantity) { title = String((title + " ")[match.range.upperBound...]) }
        if let match = title.firstMatch(of: explicitCode) {
            row.code = String(match.1)
            title.replaceSubrange(match.range, with: " ")
        } else if let match = title.matches(of: implicitCode).first(where: {
            let value = $0.1
            return value.contains(where: \.isNumber) && (value.count >= 6 || value.contains(where: \.isLetter))
        }) {
            row.code = String(match.1)
            title.replaceSubrange(match.range, with: " ")
        }
        row.title = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ":·-–|*")))
        row.isGarment = row.title.firstMatch(of: garment) != nil
        return row
    }

    private static func garments(in lines: [String], store: String) -> [ReceiptArticle] {
        var articles: [ReceiptArticle] = []
        var pendingSize = ""
        var pendingBrand = ""
        // Codice, taglia e prezzo si aggiungono a un capo solo se lo seguono subito.
        var open = false
        for text in lines where text != store {
            if let brand = text.wholeMatch(of: brandPattern) {
                if open { articles[articles.count - 1].fields.brand = String(brand.1) }
                else { pendingBrand = String(brand.1) }
                continue
            }
            let row = read(text)
            if row.excluded { open = false; continue }
            if row.isGarment {
                var article = ReceiptArticle()
                article.fields.name = row.title
                article.fields.size = row.size.isEmpty ? pendingSize : row.size
                article.fields.brand = pendingBrand
                article.receipt = ReceiptDetails(store: store, code: row.code, price: row.price)
                articles.append(article)
                pendingSize = ""
                pendingBrand = ""
                open = true
                continue
            }
            // Alcuni negozi stampano sotto al capo una sigla e il codice numerico lungo.
            let labelledCode = !row.title.contains(" ") && row.title.count <= 4 && row.code.count >= 8
                && row.code.allSatisfy { $0.isNumber || $0 == "/" }
            guard row.title.isEmpty || labelledCode else { open = false; continue }
            guard open else { if !row.size.isEmpty { pendingSize = row.size }; continue }
            let last = articles.count - 1
            if !row.size.isEmpty { articles[last].fields.size = row.size }
            if !row.code.isEmpty, articles[last].receipt.code.isEmpty { articles[last].receipt.code = row.code }
            let known = articles[last].receipt.price
            let replaceable = known.isEmpty || known.wholeMatch(of: vatAmount) != nil
            if !row.price.isEmpty, replaceable, !(labelledCode && row.price.wholeMatch(of: vatAmount) != nil) {
                articles[last].receipt.price = row.price
            }
        }
        return articles.filter { !$0.receipt.price.isEmpty || !$0.receipt.code.isEmpty }
    }

    /// Senza alcun capo riconosciuto, le righe con un prezzo prima del totale vengono mostrate, ma non selezionate.
    private static func uncertain(in lines: [String], store: String) -> [ReceiptArticle] {
        guard lines.contains(where: { $0.firstMatch(of: totalLine) != nil }) else { return [] }
        return itemArea(lines).filter { $0 != store }.map(read).compactMap { row in
            guard !row.excluded, !row.price.isEmpty, !row.code.isEmpty || row.title.filter(\.isLetter).count >= 3 else { return nil }
            var article = ReceiptArticle(selected: false)
            article.fields.name = row.title
            article.fields.size = row.size
            article.receipt = ReceiptDetails(store: store, code: row.code, price: row.price)
            return article
        }
    }
}

enum ReceiptOCR {
    @concurrent static func read(_ pages: [Data]) async -> [ReceiptArticle] {
        ReceiptParser.parse(pages: await transcripts(pages))
    }

    /// Il testo di ogni pagina, una riga stampata per riga.
    @concurrent static func transcripts(_ pages: [Data]) async -> [String] {
        var transcripts: [String] = []
        for page in pages {
            guard !Task.isCancelled else { return [] }
            var request = RecognizeDocumentsRequest()
            request.textRecognitionOptions.recognitionLanguages = [.init(identifier: "it"), .init(identifier: "en")]
            request.textRecognitionOptions.useLanguageCorrection = false
            request.barcodeDetectionOptions.enabled = false
            let documents = (try? await request.perform(on: page)) ?? []
            let fragments = documents.flatMap { $0.document.text.lines }.map { line in
                ReceiptFragment(text: line.transcript,
                                left: middle(line.topLeft.cgPoint, line.bottomLeft.cgPoint),
                                right: middle(line.topRight.cgPoint, line.bottomRight.cgPoint),
                                height: abs(line.topLeft.y - line.bottomLeft.y))
            }
            let found = fragments.isEmpty ? fallback(page) : fragments
            transcripts.append(ReceiptLayout.rows(found).joined(separator: "\n"))
        }
        return transcripts
    }

    private static func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }

    private static func fallback(_ page: Data) -> [ReceiptFragment] {
        guard !Task.isCancelled else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["it-IT", "en-US"]
        request.usesLanguageCorrection = false
        guard (try? VNImageRequestHandler(data: page, options: [:]).perform([request])) != nil else { return [] }
        return (request.results ?? []).compactMap { line in
            guard let text = line.topCandidates(1).first?.string else { return nil }
            return ReceiptFragment(text: text, left: middle(line.topLeft, line.bottomLeft),
                                   right: middle(line.topRight, line.bottomRight), height: abs(line.topLeft.y - line.bottomLeft.y))
        }
    }
}
