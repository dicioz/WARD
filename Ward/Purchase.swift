import Foundation
import ImageIO
import WebKit

/// Un articolo comprato online, letto dalla pagina di un negozio o da un’email d’ordine.
struct Purchase: Identifiable {
    let id = UUID()
    var title: String
    var images: [URL]
    var fields: Fields
    var receipt: ReceiptDetails
    /// È davvero qualcosa da indossare, e non un suggerimento del negozio.
    var likely: Bool
    /// Reso, rimborsato o annullato: non è più nell’armadio.
    var returned = false

    /// Lo stesso articolo visto due volte, per esempio in conferma d’ordine e spedizione.
    var key: String {
        let name = title.lowercased().filter { $0.isLetter || $0.isNumber }
        let shop = receipt.store.lowercased()
        if !receipt.code.isEmpty { return "\(shop)|\(receipt.code.lowercased())|\(fields.size.lowercased())" }
        if name.count >= 4 { return "\(shop)|\(name)|\(fields.size.lowercased())" }
        return images.first?.absoluteString ?? id.uuidString
    }
}

/// Ciò che la pagina mostra intorno a una foto, prima di essere interpretato.
struct PageProduct: Decodable {
    var images: [String]
    var links: [String] = []
    var alt = ""
    var lines: [String] = []
    var href = ""
    var suggested = false
    var brand = ""
    var color = ""
    /// La pagina è la scheda di questo prodotto.
    var sheet = false
}

enum PurchaseReader {
    // MARK: Testi

    private static let price = #/(?i)(?:(?:€|EUR|£|\$)\s*\d{1,5}(?:[.,]\d{3})*(?:[.,]\d{2})?|\d{1,5}(?:[.,]\d{3})*(?:[.,]\d{2})?\s*(?:€|EUR|£|\$))/#
    private static let sizeLabel = #/(?i)(?:^|[\s,;|(])(?:taglia|tg\.?|size|misura|größe|taille|talla)\s*[:=-]?\s*((?:EU|IT|UK|US|FR)?\s*(?:X{0,4}[SL]|M|[0-9]{1,3}(?:[.,\/][0-9]{1,2})?|W?\d{2}W?\s*[\/x]?\s*L?\d{2}L?|unica|one\s*size)(?:\s*\((?:EU|IT|UK|US|FR)?\s*[0-9A-Z.,\/-]{1,6}\))?)(?=$|[\s,;|)\/])/#
    private static let sizeAlone = #/(?i)^(?:X{0,4}S|M|X{0,4}L|[2-5]XL|(?:EU|IT)\s*\d{2}(?:[.,]\d)?|W\d{2}\s*\/?\s*L\d{2}|3[2-9]|4[0-9]|5[0-6])$/#
    private static let colorLabel = #/(?i)(?:^|[\s,;|(])(?:colore|color|colour|farbe|couleur)\s*[:=-]?\s*([\p{L}][\p{L} \/-]{1,30})/#
    private static let codeLabel = #/(?i)\b(?:sku|cod(?:ice)?\.?(?:\s+art(?:icolo)?\.?)?|art(?:icolo)?\.?|ref\.?|referenza|product\s*(?:code|id))\s*[:#.-]?\s*([A-Z0-9]*\d[A-Z0-9_\/.-]{3,24})/#
    /// Righe che parlano dell’ordine e non dell’articolo.
    private static let service = #/(?i)^(?:qt[àa]|quantit|qty|ordin[ei]\b|order\b|n[.°º]|numero|totale|total\b|subtotal|prezzo|price|consegn|deliver|spedi|shipp|arriv|in arrivo|reso\b|resi\b|return|rimbors|refund|traccia|track|visualizza|vedi|view|mostra|scrivi|write|lascia|acquista|compra|buy|aggiungi|add to|dettagli|details|annulla|cancel|paga|fattura|invoice|ricevuta|assistenza|help|contatt|venduto|sold by|taglia|size|colore|colou?r|sconto|ciao|grazie|thank|gentile|hai bisogno|valuta|recensi|review|condividi|share|continua|scopri|shop now|unsubscribe|disiscri|privacy|immagine|image|foto|photo|logo|icon)/#
    /// Un reso già concluso, non la scadenza per farlo.
    private static let goneBack = #/(?i)\b(?:annullat[oaie]|cancell?ed|rimborsat[oaie]|rimborso (?:emesso|effettuato|completato)|refunded|refund issued|reso (?:completato|effettuato|ricevuto|rimborsato)|restituit[oaie]|return (?:complete|received)|returned)\b/#
    private static let badge = #/(?i)^(?:(?:offerta|più colori|super richiesto|novità|nuovo|new in|best ?seller|saldi|sale|sponsorizzato|sponsored)\s*)+(?=\p{Lu})/#
    private static let boring = #/(?i)^(?:image|immagine|foto|photo|picture|product(?: image)?|prodotto|thumbnail|logo.*|.*\blogo|icon.*|banner.*|avatar.*|facebook|instagram|tiktok|youtube|pinterest|twitter|x|app store|google play|visa|mastercard|paypal|klarna)$/#

    /// Parole che dicono di quale capo si tratta. Vince la prima categoria che compare.
    private static let kinds: [(category: String, words: Regex<Substring>)] = [
        ("Scarpe", #/(?i)\b(?:scarp[ae]|scarponcin[oi]|stival\w*|sandal[oi]|mocassin[oi]|ciabatt[ae]|infradito|sneakers?|trainers?|shoes?|boots?|loafers?|heels|décolleté|ballerin[ae]|espadrill\w*|sabot|stiefel|schuhe?|zapat\w*)\b/#),
        ("Capispalla", #/(?i)\b(?:giacc\w*|giubb\w*|piumin[oi]|parka|trench|impermeabil[ei]|gilet|smanicato|cappott[oi]|soprabit[oi]|blazer|coat|jacket|bomber|anorak|puffer|overshirt|jacke|mantel|chaqueta|veste)\b/#),
        ("Maglieria", #/(?i)\b(?:maglion\w*|maglioncin[oi]|felp[ae]|cardigan|pullover|dolcevita|lupetto|hoodie|sweaters?|sweatshirts?|jumper|knit\w*|maglieria|fleece|pile|pulli|sudadera)\b/#),
        ("Magliette", #/(?i)\b(?:t[\s-]?shirts?|tee|magli[ae]|magliett[ae]|pol[oa]|canott\w*|tank\s?top|top|body|crop\s?top|camiseta)\b/#),
        ("Camicie", #/(?i)\b(?:camici[ae]|camicett[ae]|blus[ae]|blouse|shirts?|hemd|camisa)\b/#),
        ("Gonne", #/(?i)\b(?:gonn[ae]|minigonn[ae]|skirts?|falda)\b/#),
        ("Pantaloni", #/(?i)\b(?:pantalon\w*|pantaloncin[oi]|bermuda|jeans|chinos?|joggers?|shorts|leggings?|trousers|pants|denim|hose|cargo)\b/#),
        ("Abiti", #/(?i)\b(?:abit[oi]|abitin[oi]|vestit[oi]|complet[oi]|tut[ae]|salopette|dress(?:es)?|jumpsuit|suit|kleid|vestido|robe)\b/#),
        ("Accessori", #/(?i)\b(?:bors[ae]|borsett[ae]|zain[oi]|tracolla|bag|backpack|tote|sciarp[ae]|foulard|scarf|guant[oi]|gloves?|cappell\w*|berrett[oi]|beanie|cap|hat|cravatt[ae]|tie|cintur[ae]|belt|calz[ae]|calzin[oi]|socks?|collant|tights|occhiali|sunglasses|collan[ae]|orecchin[oi]|bracciale?|anell[oi]|orologi[oa]?)\b/#),
        ("Altro", #/(?i)\b(?:boxer|slip|mutand[ae]|reggisen[oi]|bra|pigiam[ai]|pyjamas?|costum[ei]|bikini|swim\w*|intimo)\b/#)
    ]
    /// Oggetti che nominano un capo ma non lo sono.
    private static let notWorn = #/(?i)\b(?:cover|custodia|detersivo|ammorbidente|appendiabiti|grucc[ei]|hangers?|stendi\w*|lego|libro|book|poster|giocattol\w*|cane|gatto|pet|telefono|iphone|samsung|xiaomi|coprisedil\w*|stiracamicie|portascarpe|scarpiera|lacci|solett[ae]|spazzol\w*|bambol[ae]|puzzle|cuscin\w*|lenzuol\w*|copripiumin\w*)\b/#

    private static let colors: [(name: String, words: Regex<Substring>)] = [
        ("Bordeaux", #/(?i)\b(?:bordeaux|burgundy|borgogna|vinaccia)\b/#), ("Avorio", #/(?i)\b(?:avorio|ivory|panna|ecru|écru|cream|crema|off[\s-]?white)\b/#),
        ("Oliva", #/(?i)\b(?:oliva|olive|khaki|kaki|cachi|militare)\b/#), ("Sabbia", #/(?i)\b(?:sabbia|sand|cammello|camel|tan)\b/#),
        ("Indaco", #/(?i)\b(?:indaco|indigo)\b/#), ("Beige", #/(?i)\b(?:beige|tortora|taupe|nude)\b/#),
        ("Nero", #/(?i)\b(?:ner[oaie]|black|schwarz|negro|noir)\b/#), ("Bianco", #/(?i)\b(?:bianc(?:o|a|hi|he)|white|weiß|blanco|blanc)\b/#),
        ("Grigio", #/(?i)\b(?:grigi[oae]?|grey|gray|antracite|charcoal|grau|gris)\b/#), ("Marrone", #/(?i)\b(?:marron[ei]|brown|cioccolato|chocolate|cuoio|braun)\b/#),
        ("Blu", #/(?i)\b(?:blu|blue|navy|azzurr[oaie]|celeste|blau|azul|bleu|denim)\b/#), ("Rosso", #/(?i)\b(?:ross[oaie]|red|rot|rojo|rouge)\b/#),
        ("Rosa", #/(?i)\b(?:rosa|pink|fucsia|fuchsia|cipria)\b/#), ("Verde", #/(?i)\b(?:verd[ei]|green|grün|vert|menta|salvia)\b/#),
        ("Giallo", #/(?i)\b(?:giall[oaie]|yellow|senape|mustard|gelb)\b/#), ("Viola", #/(?i)\b(?:viola|purple|lilla|lilac|lavanda|violet)\b/#),
        ("Arancione", #/(?i)\b(?:arancion[ei]|orange|corallo|coral|ruggine|rust)\b/#)
    ]

    static func category(of text: String) -> String? {
        guard text.firstMatch(of: notWorn) == nil else { return nil }
        // "Maglietta da abbinare ai jeans": conta la parola che viene prima.
        return kinds.compactMap { kind in text.firstMatch(of: kind.words).map { (kind.category, $0.range.lowerBound) } }
            .min { $0.1 < $1.1 }?.0
    }

    static func color(in text: String) -> String? {
        colors.compactMap { color in text.firstMatch(of: color.words).map { (color.name, $0.range.lowerBound) } }.min { $0.1 < $1.1 }?.0
    }

    // MARK: Negozi

    private static let houses = ["zara": "Zara", "hm": "H&M", "mango": "Mango", "uniqlo": "Uniqlo", "bershka": "Bershka", "pullandbear": "Pull&Bear",
                                 "stradivarius": "Stradivarius", "massimodutti": "Massimo Dutti", "cos": "COS", "cosstores": "COS", "nike": "Nike", "adidas": "adidas",
                                 "shein": "SHEIN", "oysho": "Oysho", "benetton": "Benetton", "levi": "Levi’s", "ovs": "OVS", "arket": "ARKET", "weekday": "Weekday"]
    private static let sellers = ["asos": "ASOS", "ebay": "eBay", "yoox": "YOOX", "aboutyou": "ABOUT YOU", "farfetch": "Farfetch", "temu": "Temu"]

    /// Il nome del negozio dal sito o dal dominio di chi scrive l’email. `own` se vende capi con il proprio marchio.
    static func store(host: String) -> (name: String, own: Bool) {
        var parts = host.lowercased().split(separator: ".").map(String.init)
        if parts.count > 1 { parts.removeLast() }
        if parts.count > 1, let last = parts.last, ["co", "com"].contains(last) { parts.removeLast() }
        guard let name = parts.last else { return ("", false) }
        if let house = houses[name] { return (house, true) }
        return (sellers[name] ?? name.prefix(1).uppercased() + name.dropFirst(), false)
    }

    // MARK: Articoli

    static func purchases(from products: [PageProduct], store host: String, keepingLinks: Bool = true, inOrders: Bool = false) -> [Purchase] {
        let shop = store(host: host)
        let sheet = products.contains(where: \.sheet)
        // Se sembra tutto un suggerimento, è la pagina stessa a chiamarsi così. Non tra gli ordini: lì è un elenco vuoto.
        let all = !inOrders && products.allSatisfy(\.suggested)
        var seen = Set<String>(), result: [Purchase] = []
        for product in products {
            guard var purchase = purchase(from: product, suggested: product.suggested && !all, shop: shop), seen.insert(purchase.key).inserted else { continue }
            if !keepingLinks { purchase.receipt.page = "" }
            // Nella scheda di un prodotto il resto della pagina sono altre foto e consigli.
            if sheet { purchase.likely = product.sheet }
            result.append(purchase)
        }
        // Prima ciò che si indossa, nell’ordine della pagina.
        return result.filter(\.likely) + result.filter { !$0.likely }
    }

    private static func purchase(from product: PageProduct, suggested: Bool, shop: (name: String, own: Bool)) -> Purchase? {
        let images = imageURLs(product.images)
        guard !images.isEmpty else { return nil }
        let lines = product.lines.map(tidy).filter { !$0.isEmpty }
        let alt = tidy(product.alt)
        func descriptive(_ text: String) -> Bool {
            text.filter(\.isLetter).count >= 3 && text.firstMatch(of: service) == nil && text.wholeMatch(of: boring) == nil
                // "man-jeans-slim" è il nome di un file, non di un capo.
                && (text.contains(" ") || text.count(where: { $0 == "-" || $0 == "_" }) < 2)
                && text.wholeMatch(of: sizeAlone) == nil && text.firstMatch(of: #/(?i)^https?:|\.(?:jpe?g|png|webp)$/#) == nil
        }
        let links = product.links.map(tidy).filter(descriptive)
        let plain = lines.filter { descriptive($0) && $0.count <= 160 && $0.replacing(price, with: "").filter(\.isLetter).count >= 3 }
        let options = links + (descriptive(alt) ? [alt] : []) + plain
        // Il nome che dice che capo è vale più di uno generico.
        guard let raw = options.first(where: { category(of: $0) != nil }) ?? options.first else { return nil }

        var fields = Fields()
        let all = ([raw, alt] + lines)
        fields.name = shortName(raw)
        fields.category = category(of: raw) ?? ""
        fields.brand = product.brand.trimmed.isEmpty ? (shop.own ? shop.name : "") : tidy(product.brand)
        if let labelled = all.lazy.compactMap({ $0.firstMatch(of: sizeLabel) }).first { fields.size = tidy(String(labelled.1)) }
        else if let alone = lines.first(where: { $0.wholeMatch(of: sizeAlone) != nil }) { fields.size = alone.uppercased() }
        let named = product.color.isEmpty ? all.lazy.compactMap({ $0.firstMatch(of: colorLabel) }).first.map { String($0.1) } : product.color
        // Senza un’indicazione precisa il colore si misura poi sulla foto.
        fields.color = named.flatMap(color) ?? color(in: raw) ?? "Non specificato"

        var receipt = ReceiptDetails(store: shop.name)
        if let match = product.href.firstMatch(of: #/\/(?:dp|gp\/product)\/([A-Z0-9]{10})/#) { receipt.code = String(match.1) }
        else if let match = all.lazy.compactMap({ $0.firstMatch(of: codeLabel) }).first { receipt.code = String(match.1) }
        if let match = lines.lazy.compactMap({ $0.firstMatch(of: price) }).first { receipt.price = String(match.0).trimmed }
        receipt.page = pageLink(product.href)
        return Purchase(title: raw, images: images, fields: fields, receipt: receipt, likely: !suggested && !fields.category.isEmpty,
                        returned: lines.contains { $0.firstMatch(of: goneBack) != nil })
    }

    private static func tidy(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace || $0 == "\u{200B}" || $0 == "\u{200C}" || $0 == "\u{FEFF}" }).joined(separator: " ")
    }

    /// I titoli dei negozi sono lunghi: si tiene la parte che dice di che capo si tratta.
    static func shortName(_ title: String) -> String {
        let clean = tidy(title.replacing(price, with: " ").replacing(badge, with: ""))
        var name = ""
        for piece in clean.split(separator: #/\s*[,|;–—(]\s*|\s+-\s+/#) where !piece.isEmpty {
            if !name.isEmpty, name.count + piece.count > 60 { break }
            name += (name.isEmpty ? "" : " ") + piece
            if category(of: name) != nil { break }
        }
        if name.isEmpty { name = clean }
        if name.count > 60 {
            let cut = name.prefix(60)
            name = String(cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut)
        }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:|-–—()"))
        // I titoli tutti maiuscoli si leggono male nella griglia.
        if name.count > 4, name == name.uppercased() { name = name.prefix(1) + name.dropFirst().lowercased() }
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    /// Il link della scheda prodotto senza i codici di tracciamento. Quelli delle email non si conservano: identificano chi le riceve.
    private static func pageLink(_ href: String) -> String {
        guard var parts = URLComponents(string: href), parts.scheme == "https", parts.host != nil else { return "" }
        if let match = href.firstMatch(of: #/\/(?:dp|gp\/product)\/([A-Z0-9]{10})/#) { parts.path = "/dp/\(match.1)" }
        parts.query = nil
        parts.fragment = nil
        return parts.url?.absoluteString ?? ""
    }

    // MARK: Foto

    /// Gli indirizzi da provare in ordine: prima la foto grande, poi quella mostrata nella pagina.
    static func imageURLs(_ sources: [String]) -> [URL] {
        var result: [URL] = []
        for source in sources {
            var source = source
            // Gmail fa passare le foto dei messaggi inoltrati dai propri server e mette l’indirizzo vero dopo il cancelletto.
            if source.contains("googleusercontent.com/"), let mark = source.firstIndex(of: "#"), source[mark...].hasPrefix("#http") { source = String(source[source.index(after: mark)...]) }
            if source.hasPrefix("//") { source = "https:" + source }
            guard let url = URL(string: source), ["https", "http", "data"].contains(url.scheme?.lowercased() ?? "") else { continue }
            for option in [larger(url), url].compactMap({ $0 }) where !result.contains(option) { result.append(option) }
        }
        return result
    }

    static func larger(_ url: URL) -> URL? {
        guard url.scheme != "data", var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let host = parts.host ?? ""
        var path = parts.percentEncodedPath
        if host.contains("media-amazon") || host.contains("images-amazon") || host.contains("ssl-images") {
            path = path.replacing(#/\._[^\/]*_\.(jpe?g|png|webp)$/#) { ".\($0.1)" }
        }
        if host.contains("ltwebstatic") { path = path.replacing(#/_thumbnail_\d+x\d*/#, with: "") }
        if host.contains("shopify") || path.contains("/cdn/shop/") { path = path.replacing(#/_\d*x\d*(?:_crop_\w+)?(?:@\dx)?(\.\w+)$/#) { String($0.1) } }
        parts.percentEncodedPath = path
        if let items = parts.percentEncodedQueryItems {
            parts.percentEncodedQueryItems = items.map { item in
                guard ["w", "wid", "width", "imwidth", "sw"].contains(item.name.lowercased()), let value = item.value.flatMap(Int.init), value < 1200 else { return item }
                return URLQueryItem(name: item.name, value: "1200")
            }
        }
        return parts.url == url ? nil : parts.url
    }

    /// Scarica la foto dal negozio, senza cookie. `agent` è quello della pagina da cui arriva.
    @concurrent static func photo(of purchase: Purchase, agent: String?) async -> Data? {
        for url in purchase.images {
            if let data = await load(url, agent: agent), side(of: data) >= 120 { return data }
        }
        return nil
    }

    @concurrent static func thumbnail(of purchase: Purchase, agent: String?) async -> CGImage? {
        for url in purchase.images.reversed() {
            if let data = await load(url, agent: agent), let image = Foreground.orientedImage(data, pixels: 360) { return image }
        }
        return nil
    }

    private static let session: URLSession = {
        let setup = URLSessionConfiguration.ephemeral
        setup.httpShouldSetCookies = false
        setup.httpCookieAcceptPolicy = .never
        setup.timeoutIntervalForRequest = 20
        return URLSession(configuration: setup)
    }()

    @concurrent private static func load(_ url: URL, agent: String?) async -> Data? {
        if url.scheme == "data" { return try? Data(contentsOf: url) }
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.scheme = "https"
        guard let secure = parts?.url else { return nil }
        var request = URLRequest(url: secure)
        if let agent { request.setValue(agent, forHTTPHeaderField: "User-Agent") }
        request.setValue("image/jpeg,image/png,image/webp,image/*;q=0.8", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
              data.count < 25_000_000 else { return nil }
        return data
    }

    private static func side(of data: Data) -> Int {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return 0 }
        return min(facts[kCGImagePropertyPixelWidth] as? Int ?? 0, facts[kCGImagePropertyPixelHeight] as? Int ?? 0)
    }

    // MARK: Lettura della pagina

    /// Scorre la pagina perché i negozi caricano le foto solo quando si vedono, poi torna dov’era.
    @MainActor static func revealAll(in web: WKWebView) async {
        _ = try? await web.callAsyncJavaScript("""
            const start = window.scrollY, pause = ms => new Promise(r => setTimeout(r, ms));
            for (let i = 0, y = 0; i < 40 && y < document.documentElement.scrollHeight; i++, y += window.innerHeight * 0.8) { window.scrollTo(0, y); await pause(130); }
            await pause(500);
            window.scrollTo(0, start);
            """, contentWorld: .defaultClient)
    }

    @MainActor static func products(in web: WKWebView) async throws -> [PageProduct] {
        guard let json = try await web.callAsyncJavaScript(script, contentWorld: .defaultClient) as? String else { return [] }
        return try JSONDecoder().decode([PageProduct].self, from: Data(json.utf8))
    }

    /// Per ogni foto grande abbastanza da essere un prodotto trova il riquadro che la contiene e i testi intorno.
    private static let script = #"""
        const clean = s => (s || '').replace(/\s+/g, ' ').trim();
        const absolute = u => { try { return new URL(u, document.baseURI).href } catch { return '' } };
        const path = u => { if (!u) return ''; try { const x = new URL(u, document.baseURI); return x.host + x.pathname } catch { return '' } };
        const sources = img => {
            const sets = [img.srcset, img.dataset.srcset, ...[...(img.closest('picture')?.querySelectorAll('source') || [])].map(s => s.srcset || s.dataset.srcset)];
            const sized = sets.filter(Boolean).flatMap(s => s.split(/,\s+/)).map(s => { const [u, w] = s.trim().split(/\s+/); return [u, parseFloat(w) * (/x$/.test(w || '') ? 400 : 1) || 1] });
            sized.sort((a, b) => b[1] - a[1]);
            const list = [sized[0]?.[0], img.dataset.src, img.dataset.original, img.dataset.lazySrc, img.currentSrc, img.getAttribute('src')];
            return [...new Set(list.filter(Boolean).map(absolute).filter(u => /^(https?|data):/.test(u) && !/\.(svg|gif)(\?|$)|^data:image\/(svg|gif)/.test(u)))];
        };
        const number = v => /^\d+(px)?$/.test(v || '') ? parseInt(v) : 0;
        const size = img => {
            const box = img.getBoundingClientRect();
            const w = number(img.getAttribute('width')) || number(img.style.width), h = number(img.getAttribute('height')) || number(img.style.height);
            if (img.naturalWidth > 1) return [box.width, box.height, true];
            return [w || h, h || w, false];
        };
        const roots = [document], every = [];
        for (let i = 0; i < roots.length && i < 200; i++) {
            every.push(...roots[i].querySelectorAll('img'));
            if (roots[i].querySelectorAll('*').length < 20000) for (const e of roots[i].querySelectorAll('*')) if (e.shadowRoot) roots.push(e.shadowRoot);
        }
        const keep = new Map();
        for (const img of every) {
            const urls = sources(img);
            if (!urls.length || img.closest('header, nav, footer, [role=navigation], [role=banner]')) continue;
            const [w, h, shown] = size(img);
            if (shown ? (w < 48 || h < 48) : (w && w < 48 || h && h < 48)) continue;
            if (w && h && (w / h > 2.4 || w / h < 0.3)) continue;
            keep.set(img, urls);
        }
        const link = img => img.closest('a[href]')?.href || '';
        // I link delle inserzioni passano tutti dallo stesso indirizzo: lì conta la foto.
        const identity = img => { const p = path(link(img)); return p && !/\/(clk|click|sspa|redirect)\b/i.test(p) ? p : keep.get(img)[0] };
        const section = /recommend|suggest|consigl|sponsor|similar|also-?(bought|viewed|like)|recently|rhf|cross-?sell|up-?sell|you-?may/i;
        const heading = /potrebbe|potrebber|consigliat|suggerit|per te\b|visti di recente|visualizzat|ispirat|correlat|simili|completa il look|sponsor|recommend|you may|you might|also (like|bought|viewed)|recently viewed|best ?seller|novità|new in/i;
        const suggested = img => {
            for (let e = img, i = 0; e && e !== document.body && i < 14; e = e.parentElement, i++) {
                if (section.test(e.id + ' ' + (typeof e.className === 'string' ? e.className : '') + ' ' + (e.getAttribute('data-component-type') || ''))) return true;
                const title = [...e.children].find(c => /^H[1-6]$/.test(c.tagName) || c.querySelector(':scope > h1, :scope > h2, :scope > h3, :scope > h4'));
                if (title && !title.contains(img) && heading.test(clean(title.innerText))) return true;
            }
            return false;
        };
        const result = [], done = new Set();
        for (const [img, urls] of keep) {
            const me = identity(img);
            if (done.has(me)) continue;
            done.add(me);
            let card = img;
            while (card.parentElement && card.parentElement !== document.body) {
                const next = card.parentElement;
                if ([...next.querySelectorAll('img')].some(i => keep.has(i) && identity(i) !== me)) break;
                if ((next.innerText || '').length > 700) break;
                card = next;
            }
            const href = link(img) || [...card.querySelectorAll('a[href]')].find(a => /\/(dp|product|p|items?|prd)s?\/|-p-?\d|\.html/i.test(a.href))?.href || '';
            const links = [...card.querySelectorAll('a[href]')].filter(a => path(a.href) === path(href)).map(a => clean(a.innerText) || clean(a.getAttribute('aria-label'))).filter(Boolean);
            result.push({ images: urls, links: [...new Set(links)], alt: clean(img.alt || img.title), lines: (card.innerText || '').split(/\n|\t/).map(clean).filter(Boolean).slice(0, 40),
                          href, suggested: suggested(img), brand: '', color: '', sheet: false });
        }
        // La scheda di un singolo prodotto si descrive da sola.
        const found = [];
        const visit = node => {
            if (Array.isArray(node)) return node.forEach(visit);
            if (!node || typeof node !== 'object') return;
            if ([].concat(node['@type']).some(t => t === 'Product' || t === 'ProductGroup')) found.push(node);
            if (node['@graph']) visit(node['@graph']);
        };
        for (const s of document.querySelectorAll('script[type="application/ld+json"]')) { try { visit(JSON.parse(s.textContent)) } catch {} }
        const meta = n => document.querySelector(`meta[property="${n}"], meta[name="${n}"]`)?.content || '';
        const single = found.length === 1 ? found[0] : found.find(f => f['@type'] === 'ProductGroup');
        if (single || /^(og:)?product(\.item)?$/.test(meta('og:type'))) {
            const p = single || {}, variant = [].concat(p.hasVariant || [])[0] || {};
            const picture = [].concat(p.image || variant.image || []).map(i => i?.url || i?.contentUrl || i).filter(i => typeof i === 'string');
            const offer = [].concat(p.offers || variant.offers || [])[0] || {};
            const amount = offer.price || offer.lowPrice || meta('product:price:amount');
            const images = [...new Set([...picture.slice(0, 1), meta('og:image')].filter(Boolean).map(absolute))];
            if (images.length) result.unshift({ images, links: [clean(p.name || meta('og:title'))].filter(Boolean), alt: '', lines: amount ? [amount + ' ' + (offer.priceCurrency || meta('product:price:currency') || 'EUR')] : [],
                                                href: location.href, suggested: false, brand: clean(p.brand?.name || (typeof p.brand === 'string' ? p.brand : '')), color: clean(p.color || variant.color || ''), sheet: true });
        }
        return JSON.stringify(result);
        """#
}

/// Legge l’HTML di un’email senza collegarsi a niente: nessuna foto o pixel di tracciamento viene caricato.
@MainActor final class SealedPage: NSObject, WKNavigationDelegate {
    private var web: WKWebView?
    private var waiting: CheckedContinuation<Void, Never>?

    func products(in html: String) async -> [PageProduct] {
        guard let web = await sealed() else { return [] }
        await withCheckedContinuation { done in
            waiting = done
            web.loadHTMLString(html, baseURL: nil)
        }
        return (try? await PurchaseReader.products(in: web)) ?? []
    }

    private func sealed() async -> WKWebView? {
        if let web { return web }
        let rules = "[" + ["^http", "^ws", "^ftp"].map { #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"block"}}"# }.joined(separator: ",") + "]"
        // Senza il blocco non si legge niente: meglio nessun risultato che un’email che avvisa il mittente.
        guard let list = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "WARD.email", encodedContentRuleList: rules) else { return nil }
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        setup.defaultWebpagePreferences.allowsContentJavaScript = false
        setup.userContentController.add(list)
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 700, height: 1200), configuration: setup)
        web.navigationDelegate = self
        self.web = web
        return web
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finish() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish() }
    private func finish() { waiting?.resume(); waiting = nil }
}
