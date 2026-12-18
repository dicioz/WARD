import AppKit
import Foundation
import Network
import WebKit

/// Controlla l’import degli acquisti: pagine d’ordine, email anche inoltrate e dialogo con la casella. Non si collega a nessun account.
@main
enum AcquistiChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        texts()
        try await orderPage()
        try await tiles()
        try await productPage()
        try await scans()
        try await email()
        try await mailbox()
        for address in CommandLine.arguments.dropFirst() { try await live(address) }
    }

    private static func texts() {
        for (title, category) in [("Levi's 501 Original Fit, Jeans Uomo", "Pantaloni"), ("CAMICIA OXFORD SLIM FIT", "Camicie"), ("Maglietta da abbinare ai jeans", "Magliette"),
                                  ("Women's Running Shoes", "Scarpe"), ("Giacca a vento", "Capispalla"), ("Cover per iPhone effetto jeans", nil), ("Caricatore USB-C", nil),
                                  ("Cappotto misto lana", "Capispalla"), ("Felpa con cappuccio", "Maglieria"), ("Abito midi a fiori", "Abiti")] {
            expect(PurchaseReader.category(of: title) == category, "\(title): \(PurchaseReader.category(of: title) ?? "niente")")
        }
        expect(PurchaseReader.shortName("Levi's 501 Original Fit, Jeans Uomo, Blu (Stonewash), 32W / 34L") == "Levi's 501 Original Fit Jeans Uomo", PurchaseReader.shortName("Levi's 501 Original Fit, Jeans Uomo, Blu (Stonewash), 32W / 34L"))
        expect(PurchaseReader.shortName("CAMICIA OXFORD SLIM FIT") == "Camicia oxford slim fit", "maiuscole")
        expect(PurchaseReader.color(in: "T-shirt bianca") == "Bianco" && PurchaseReader.color(in: "Navy blue") == "Blu", "colori")
        for (host, name) in [("www.amazon.it", "Amazon"), ("www2.hm.com", "H&M"), ("email.zara.com", "Zara"), ("www.asos.co.uk", "ASOS")] {
            expect(PurchaseReader.store(host: host).name == name, "\(host): \(PurchaseReader.store(host: host).name)")
        }
        func big(_ text: String) -> String { PurchaseReader.imageURLs([text])[0].absoluteString }
        expect(big("https://m.media-amazon.com/images/I/71abc._AC_SX180_.jpg") == "https://m.media-amazon.com/images/I/71abc.jpg", "foto grande di Amazon")
        expect(big("https://static.zara.net/a/b.jpg?ts=1&w=200") == "https://static.zara.net/a/b.jpg?ts=1&w=1200", "foto grande di Zara")
        expect(big("https://img.ltwebstatic.com/v1/a_thumbnail_220x293.webp") == "https://img.ltwebstatic.com/v1/a.webp", "foto grande di SHEIN")
        expect(big("https://ci3.googleusercontent.com/meips/xyz#https://shop.it/a.jpg") == "https://shop.it/a.jpg", "foto inoltrata da Gmail")
        print("OK · nomi, categorie, colori, negozi e foto grandi")
    }

    private static let pixel = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="

    /// Un elenco di ordini come quelli dei grandi negozi, con un oggetto qualsiasi e i suggerimenti in fondo.
    @MainActor private static func orderPage() async throws {
        func item(_ name: String, _ code: String, _ image: String, _ extra: String) -> String {
            #"<div class="item"><a href="/dp/\#(code)?ref=x"><img width="90" height="90" src="https://m.media-amazon.com/images/I/\#(image)._AC_SX90_.jpg" alt=""></a><div><a href="/gp/product/\#(code)?psc=1">x</a><a href="/dp/\#(code)?ref=y">\#(name)</a><div>\#(extra)</div><div>Restituibile fino al 3 gennaio</div><button>Acquista di nuovo</button></div></div>"#
        }
        let html = #"""
        <html><body><header><img width="120" height="60" src="https://shop/logo.png" alt="Amazon"></header>
        <div class="order"><div>Ordine effettuato il 3 dicembre 2026</div><div>Totale € 84,90</div>
        \#(item("Levi's 501 Original Fit, Jeans Uomo, Blu, 32W / 34L", "B0AAAAAAA1", "jeans", "Taglia: 32W / 34L<br>€ 59,90"))
        \#(item("Caricatore USB-C 65W", "B0AAAAAAA2", "charger", "€ 25,00"))</div>
        <div class="order"><div>Ordine effettuato il 1 novembre 2026</div>
        \#(item("Maglione a collo alto in lana", "B0AAAAAAA3", "knit", "Colore: verde bosco<br>Taglia: L"))</div>
        <div><h2>Potrebbe interessarti</h2>\#(item("Camicia di lino", "B0AAAAAAA4", "linen", "€ 19,90"))\#(item("Scarpe da corsa", "B0AAAAAAA5", "run", "€ 39,90"))</div>
        </body></html>
        """#
        let found = PurchaseReader.purchases(from: await SealedPage().products(in: html), store: "www.amazon.it")
        let likely = found.filter(\.likely)
        expect(likely.map(\.receipt.code) == ["B0AAAAAAA1", "B0AAAAAAA3"], "capi dell’ordine: \(found.map { "\($0.title) \($0.likely)" })")
        guard likely.count == 2 else { return }
        expect(likely[0].fields.name == "Levi's 501 Original Fit Jeans Uomo" && likely[0].fields.category == "Pantaloni" && likely[0].fields.color == "Blu", "jeans: \(likely[0].fields)")
        expect(likely[0].fields.size.hasPrefix("32W") && likely[0].receipt.price == "€ 59,90", "taglia e prezzo: \(likely[0].fields.size), \(likely[0].receipt.price)")
        expect(likely[1].fields.color == "Verde" && likely[1].fields.size == "L" && likely[1].receipt.store == "Amazon", "maglione: \(likely[1].fields)")
        print("OK · pagina degli ordini: \(likely.map(\.fields.name).joined(separator: ", ")); esclusi \(found.count - likely.count)")
    }

    /// Foto senza link proprio, testo accanto e un contenitore che si chiama come i suggerimenti.
    @MainActor private static func tiles() async throws {
        let tiles = [("Felpa grigia", "M"), ("Gonna nera", "S"), ("Parka verde", "XL")].enumerated().map { index, item in
            "<div><div><img width=150 height=200 src='https://shop.it/\(index).jpg' alt='man-\(index)-foto-uno'></div><div>\(item.0)<br>\(item.1)<br>5,00 €</div><a href='/items/\(index)-x'></a></div>"
        }.joined()
        let found = PurchaseReader.purchases(from: await SealedPage().products(in: "<html><body><div class='recommended-grid'>\(tiles)</div></body></html>"), store: "www.vinted.it")
        expect(found.filter(\.likely).map(\.fields.name) == ["Felpa grigia", "Gonna nera", "Parka verde"] && found.map(\.fields.size) == ["M", "S", "XL"], "riquadri: \(found.map { ($0.title, $0.fields.size, $0.likely) })")
        print("OK · riquadri senza link sulla foto")
    }

    @MainActor private static func productPage() async throws {
        let html = """
        <html><head><meta property="og:type" content="product"><script type="application/ld+json">{"@context":"https://schema.org","@type":"Product","name":"CAPPOTTO MISTO LANA","color":"Nero","brand":{"@type":"Brand","name":"ZARA"},"image":["https://static.zara.net/c.jpg?w=750"],"offers":{"price":"129.00","priceCurrency":"EUR"}}</script></head>
        <body><img width="300" height="400" src="https://static.zara.net/altro.jpg" alt="Pantaloni a palazzo"></body></html>
        """
        // Nelle email gli script spariscono; nel negozio aperto dentro WARD. la scheda li usa per descriversi.
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 402, height: 780))
        web.loadHTMLString(html, baseURL: nil)
        try await Task.sleep(for: .seconds(2))
        let found = PurchaseReader.purchases(from: try await PurchaseReader.products(in: web), store: "www.zara.com")
        let likely = found.filter(\.likely)
        expect(likely.count == 1 && likely[0].fields.name == "Cappotto misto lana" && likely[0].fields.color == "Nero" && likely[0].fields.category == "Capispalla", "scheda prodotto: \(found.map(\.fields))")
        print("OK · scheda di un prodotto: \(likely[0].fields.name), \(likely[0].receipt.price)")
    }

    /// Tre negozi finti: uno diviso per anni, uno a pagine con solo foto, uno con un pulsante che aggiunge ordini.
    @MainActor private static func scans() async throws {
        for (address, orders) in [("https://www.amazon.it/your-orders/orders?x=1", true), ("https://www.amazon.it/gp/css/order-history", true), ("https://www.amazon.it/ap/signin?return_to=/your-orders", false),
                                  ("https://m.shein.com/it/user/orders/list", true), ("https://m.shein.com/it/user/login?redirection=orders", false), ("https://www.vinted.it/my_orders", true),
                                  ("https://www.vinted.it/member/register/select_type?ref_url=%2Fmy_orders", false), ("https://my.asos.com/my-account/orders", true), ("https://signin.ebay.it/x/orders", false),
                                  ("https://www.zara.com/it/", false), ("https://shop.it/borders/", false), ("https://shop.it/checkout/order", false)] {
            expect(OrderScan.isOrders(URL(string: address)) == orders, "riconoscere \(address)")
        }
        for kind in ["anni", "pagine", "altri"] {
            let shop = FakeShop()
            let setup = WKWebViewConfiguration()
            setup.websiteDataStore = .nonPersistent()
            setup.setURLSchemeHandler(shop, forURLScheme: "negozio")
            let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 402, height: 780), configuration: setup)
            web.load(URLRequest(url: URL(string: "negozio://\(kind).it/")!))
            try await Task.sleep(for: .seconds(1.5))
            let link = await OrderScan.ordersLink(in: web)
            expect(link?.path == "/your-orders/orders", "\(kind): link agli ordini \(link?.absoluteString ?? "assente")")
            web.load(URLRequest(url: link!))
            try await Task.sleep(for: .seconds(1.5))
            expect(await !OrderScan.isReady(web), "\(kind): prima dell’accesso non si parte")
            var found: [Purchase] = [], asked = false
            let outcome = await OrderScan(web: web, byYear: kind == "anni", pause: .milliseconds(10)).run(found: { found += $0 }, status: { _ in }, login: { waiting in
                // Come se la persona entrasse nel suo account.
                if waiting { asked = true; shop.open = true; web.load(URLRequest(url: URL(string: "negozio://\(kind).it/")!)) }
            })
            let kept = Set(found.filter { $0.likely && !$0.returned }.map(\.fields.name))
            let wanted: Set<String> = kind == "anni" ? Set((0..<12).map { "Camicia numero \($0)" } + ["Gonna vecchia"]) : kind == "pagine" ? ["Giacca 1001", "Giacca 1002", "Giacca 1003"] : Set((0..<6).map { "Felpa numero \($0)" })
            expect(asked, "\(kind): l’accesso va chiesto alla persona")
            expect(kept == wanted, "\(kind): trovati \(kept.sorted())")
            if case .finished = outcome {} else { expect(false, "\(kind): \(outcome)") }
            expect(kind != "anni" || found.contains { $0.returned && $0.fields.name == "Parka reso" }, "il reso va riconosciuto")
            expect(shop.forbidden.isEmpty, "\(kind): aperte pagine vietate \(shop.forbidden)")
            // Alla fine si resta sugli ordini da cui si era partiti, e da lì non riparte niente.
            func settled(_ moment: String, previous: Int) async throws {
                try await Task.sleep(for: .seconds(1.5))
                expect(web.url == link, "\(kind), \(moment): la pagina è \(web.url?.absoluteString ?? "assente")")
                expect(await OrderScan.isReady(web), "\(kind), \(moment): gli ordini si devono vedere")
                expect(web.backForwardList.backList.count == previous, "\(kind), \(moment): \(web.backForwardList.backList.count) pagine precedenti")
                let visits = shop.visits
                try await Task.sleep(for: .seconds(2))
                expect(shop.visits == visits, "\(kind), \(moment): la ricerca è ripartita da sola")
            }
            try await settled("fine", previous: kind == "anni" ? 1 : 3)
            // Una seconda ricerca, fermata a metà, torna allo stesso punto.
            let scan = OrderScan(web: web, byYear: kind == "anni", pause: .milliseconds(10))
            var late = false, stopped = false
            let second = Task { await scan.run(found: { _ in if stopped { late = true } }, status: { _ in }, login: { _ in }) }
            try await Task.sleep(for: .seconds(kind == "altri" ? 1 : 3))
            second.cancel()
            stopped = true
            scan.comeBack(stopping: true)
            try await settled("ferma", previous: kind == "anni" ? 1 : 3)
            expect(!late, "\(kind): articoli arrivati dopo lo stop")
            print("OK · negozio a \(kind): \(kept.count) capi in \(shop.visits) pagine, poi di nuovo agli ordini")
        }
    }

    private static var forwarded: String {
        let html = """
        <html><body><div>---------- Forwarded message ---------<br>Da: Negozio &lt;ordini@news.mango.com&gt;</div>
        <table><tr><td><img src="https://shop/logo.png" width=200 height=40 alt="Mango"></td></tr>
        <tr><td><img src="https://st.mngbcn.com/giacca.jpg" width=3D"140" height=3D"196"></td><td>Giacca di pelle<br>Colore: Nero<br>Taglia: M<br>79,99 =E2=82=AC</td></tr>
        <tr><td><img src="cid:gonna" width="140" height="196"></td><td>Gonna a pieghe<br>Colore: Beige<br>Taglia: S<br>35,99 =E2=82=AC</td></tr></table>
        <img src="https://traccia.mango.com/open.gif" width="1" height="1"></body></html>
        """
        let photo = Data(repeating: 7, count: 3000).base64EncodedString(options: .lineLength76Characters)
        return """
        From: =?UTF-8?Q?Cliente_di_prova?= <prova@gmail.com>
        To: prova@gmail.com
        Subject: =?UTF-8?B?\(Data("Fwd: Il tuo ordine è confermato".utf8).base64EncodedString())?=
        MIME-Version: 1.0
        Content-Type: multipart/related; boundary="fuori"

        --fuori
        Content-Type: multipart/alternative;
         boundary="dentro"

        --dentro
        Content-Type: text/plain; charset="UTF-8"

        Da: Negozio <ordini@news.mango.com>
        --dentro
        Content-Type: text/html; charset="UTF-8"
        Content-Transfer-Encoding: quoted-printable

        \(html.replacingOccurrences(of: "=\"", with: "=3D\"").replacingOccurrences(of: "=3D3D", with: "=3D").replacingOccurrences(of: "width=2", with: "width=3D2").replacingOccurrences(of: "height=4", with: "height=3D4"))
        --dentro--
        --fuori
        Content-Type: image/jpeg
        Content-ID: <gonna>
        Content-Transfer-Encoding: base64

        \(photo)
        --fuori--
        """.replacingOccurrences(of: "\n", with: "\r\n")
    }

    @MainActor private static func check(_ message: MailMessage) async {
        expect(message.subject == "Fwd: Il tuo ordine è confermato", "oggetto: \(message.subject)")
        expect(message.host == "news.mango.com", "negozio dell’email inoltrata: \(message.host)")
        let found = await OrderMail.purchases(in: message, with: SealedPage())
        expect(found.map(\.fields.name) == ["Giacca di pelle", "Gonna a pieghe"] && found.allSatisfy(\.likely), "capi dell’email: \(found.map(\.title))")
        guard found.count == 2 else { return }
        expect(found[0].fields.size == "M" && found[0].fields.color == "Nero" && found[0].fields.brand == "Mango" && found[0].receipt.price == "79,99 €", "dati: \(found[0].fields) \(found[0].receipt)")
        expect(found[1].images.first?.scheme == "data", "foto dentro l’email")
    }

    @MainActor private static func email() async throws {
        await check(MailMessage(Data(forwarded.utf8)))
        print("OK · email inoltrata: codifiche, negozio, capi e foto allegate")
    }

    /// Una casella finta su questo Mac, che risponde come Gmail.
    @MainActor private static func mailbox() async throws {
        let server = try FakeMailbox(message: forwarded)
        let port = try await server.start()
        let box = Mailbox(host: "127.0.0.1", port: port, using: .tcp)
        do {
            try await box.open(MailAccount(address: "prova@gmail.com", password: "sbagliata"))
            expect(false, "una password sbagliata va rifiutata")
        } catch MailError.refused {}
        await box.close()
        let second = Mailbox(host: "127.0.0.1", port: port, using: .tcp)
        try await second.open(MailAccount(address: "prova@gmail.com", password: "abcd \"x\\"))
        expect(server.log.contains { $0.contains("EXAMINE \"[Gmail]/Tutti i messaggi\"") }, "cartella: \(server.log)")
        let ids = try await second.orders()
        expect(ids == [42, 7], "risultati: \(ids)")
        guard let message = try await second.message(42) else { return expect(false, "messaggio non letto") }
        await check(message)
        await second.close()
        expect(!server.log.contains { $0.contains(#/ (SELECT|STORE|EXPUNGE|DELETE|APPEND|COPY|MOVE) /#) }, "solo lettura")
        print("OK · casella: accesso rifiutato, sola lettura, ricerca e messaggio")
    }

    /// Facoltativo: una pagina vera, aperta come farebbe WARD.
    @MainActor private static func live(_ address: String) async throws {
        guard let url = URL(string: address) else { return }
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        setup.applicationNameForUserAgent = "Version/27.0 Safari/605.1.15"
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 402, height: 780), configuration: setup)
        web.load(URLRequest(url: url))
        try await Task.sleep(for: .seconds(9))
        await PurchaseReader.revealAll(in: web)
        let found = PurchaseReader.purchases(from: try await PurchaseReader.products(in: web), store: web.url?.host ?? "")
        let agent = try? await web.evaluateJavaScript("navigator.userAgent") as? String
        print("\n\(web.url?.host ?? address) · \(web.title ?? "") · \(found.count) articoli, \(found.filter(\.likely).count) capi")
        for item in found.prefix(6) {
            let photo = await PurchaseReader.photo(of: item, agent: agent)
            let size = photo.flatMap { Foreground.orientedImage($0, pixels: 4000) }.map { "\($0.width)×\($0.height)" } ?? "nessuna foto"
            print("  \(item.likely ? "✓" : "–") \(item.fields.name) | \(item.fields.category) | \(item.fields.color) | \(item.fields.size) | \(item.receipt.price) | \(item.fields.brand) | \(size)")
        }
    }

    private static func expect(_ condition: Bool, _ message: String) {
        guard !condition else { return }
        print("ERRORE · \(message)")
        exit(EXIT_FAILURE)
    }
}

private final class FakeMailbox: @unchecked Sendable {
    private let listener: NWListener
    private let message: String
    private let queue = DispatchQueue(label: "casella")
    private(set) var log: [String] = []

    init(message: String) throws {
        self.message = message
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> NWEndpoint.Port {
        listener.newConnectionHandler = { [self] connection in
            connection.start(queue: queue)
            reply("* OK Gimap ready\r\n", on: connection)
            listen(connection, Data())
        }
        return await withCheckedContinuation { done in
            listener.stateUpdateHandler = { [listener] state in
                if case .ready = state { listener.stateUpdateHandler = nil; done.resume(returning: listener.port!) }
            }
            listener.start(queue: queue)
        }
    }

    private func listen(_ connection: NWConnection, _ pending: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, _, _ in
            guard let data else { return }
            var pending = pending + data
            while let end = pending.range(of: Data("\r\n".utf8)) {
                answer(String(decoding: pending[..<end.lowerBound], as: UTF8.self), on: connection)
                pending = Data(pending[end.upperBound...])
            }
            listen(connection, pending)
        }
    }

    private func answer(_ line: String, on connection: NWConnection) {
        log.append(line)
        let tag = line.prefix { $0 != " " }
        if line.contains("LOGIN") {
            reply(line.hasSuffix(#""abcd \"x\\""#) ? "* CAPABILITY IMAP4rev1\r\n\(tag) OK done\r\n" : "\(tag) NO [AUTHENTICATIONFAILED] Invalid credentials\r\n", on: connection)
        } else if line.contains("LIST") {
            reply("* LIST (\\HasNoChildren) \"/\" \"INBOX\"\r\n* LIST (\\All \\HasNoChildren) \"/\" \"[Gmail]/Tutti i messaggi\"\r\n\(tag) OK done\r\n", on: connection)
        } else if line.contains("SEARCH") {
            reply("* SEARCH 7 42\r\n\(tag) OK done\r\n", on: connection)
        } else if line.contains("FETCH") {
            let bytes = Data(message.utf8)
            let all = Data("* 1 FETCH (UID 42 BODY[]<0> {\(bytes.count)}\r\n".utf8) + bytes + Data(")\r\n\(tag) OK done\r\n".utf8)
            // A pezzi, come arriva davvero dalla rete.
            for start in stride(from: 0, to: all.count, by: 700) { connection.send(content: all[start..<min(all.count, start + 700)], completion: .idempotent) }
        } else { reply("\(tag) OK done\r\n", on: connection) }
    }

    private func reply(_ text: String, on connection: NWConnection) { connection.send(content: Data(text.utf8), completion: .idempotent) }
}

private final class FakeShop: NSObject, WKURLSchemeHandler {
    var open = false
    var visits = 0
    var forbidden: [String] = []

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let url = task.request.url!, html = page(url)
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/html; charset=utf-8"])!)
        task.didReceive(Data("<html><body><a href='/'>Home</a> <a href='/your-orders/orders'>I miei ordini</a>\(html)</body></html>".utf8))
        task.didFinish()
    }

    private func order(_ number: Int, _ items: String) -> String {
        "<div class=order><div>Ordine 404-\(1_000_000 + number)-1234567</div>\(items)<a href='/orders/cancel/\(100_000 + number)'>Annulla ordine</a><a href='/gp/buyagain/\(number)'>Acquista di nuovo</a></div>"
    }
    private func item(_ name: String, _ id: Int, _ note: String = "") -> String {
        "<div><a href='/dp/\(id)'><img width=90 height=120 src='https://foto.it/\(id).jpg' alt=''></a><a href='/dp/\(id)'>\(name)</a><p>\(note)</p></div>"
    }

    private func page(_ url: URL) -> String {
        if url.path.contains("cancel") || url.path.contains("buyagain") || url.path.contains("/dp/") { forbidden.append(url.path); return "" }
        guard url.path.contains("order") else { return "<h1>Negozio</h1>" }
        guard open else { return "<input type=password style='width:200px;height:30px'>" }
        visits += 1
        let query = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        let extra = "<div class=recommendations>\(item("Scarpe consigliate", 9999))\(item("Borsa consigliata", 9998))</div>"
        switch url.host {
        case "anni.it":
            let now = Calendar.current.component(.year, from: .now), year = Int(query["timeFilter"]?.dropFirst(5) ?? "") ?? now, first = Int(query["startIndex"] ?? "") ?? 0
            if year == now { return (first..<max(first, min(12, first + 10))).map { order($0, item("Camicia numero \($0)", $0)) }.joined() + extra }
            if year == now - 2, first == 0 { return order(50, item("Gonna vecchia", 50) + item("Parka reso", 51, "Rimborsato")) + order(52, item("Frullatore", 52)) + extra }
            return "<p>Nessun ordine</p>" + extra
        case "pagine.it":
            if let id = Int(url.lastPathComponent) { return item("Giacca \(id)", id) }
            let number = Int(query["page"] ?? "") ?? 1
            return "<div><a href='/orders/\(1000 + number)'><img width=90 height=120 src='https://foto.it/\(1000 + number).jpg'></a></div>"
                + (number < 3 ? "<a href='/your-orders/orders?page=\(number + 1)'>Successiva</a>" : "<a class=disabled href='/your-orders/orders?page=9'>Successiva</a>")
        default:
            let more = (2..<6).map { item("Felpa numero \($0)", $0) }
            return "<div id=elenco>\(item("Felpa numero 0", 0))\(item("Felpa numero 1", 1))</div><button id=altri style='width:200px;height:40px'>Mostra altri ordini</button>"
                + "<script>const altri = \(String(decoding: try! JSONEncoder().encode(more), as: UTF8.self)); document.getElementById('altri').onclick = e => { elenco.insertAdjacentHTML('beforeend', altri.splice(0, 2).join('')); if (!altri.length) e.target.remove(); };</script>"
        }
    }
}
