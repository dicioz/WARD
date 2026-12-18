import Foundation
import WebKit

/// Scorre tutti gli ordini di un negozio in cui la persona è già entrata, quando lei lo chiede, e alla fine torna da dove era partito.
/// Segue solo i link che portano ad altri ordini: non tocca mai acquisti, resi, annullamenti o pagamenti.
@MainActor final class OrderScan {
    enum Outcome: Equatable { case finished(pages: Int), interrupted, stuck }

    private struct Trail: Decodable {
        /// La pagina chiede di accedere.
        var login = false
        /// Link alla pagina degli ordini, se quella aperta è un’altra.
        var orders = ""
        var next = ""
        /// C’è un pulsante per proseguire, ma senza indirizzo: va toccato.
        var tappable = false
        var details: [String] = []
        var numbers: [String] = []
    }

    private let web: WKWebView
    /// Amazon divide gli ordini per anno: si chiedono uno alla volta, senza dipendere da com’è fatto l’elenco.
    private let byYear: Bool
    private let pause: Duration
    private var pages = 0
    private var seen = Set<String>()
    /// Alcuni elenchi mostrano solo le foto: in quel caso servono i dettagli di ogni ordine.
    private var needsDetails = false
    private var details: [URL] = []
    /// La pagina degli ordini da cui si è partiti.
    private var home: (item: WKBackForwardListItem, page: URL)?

    init(web: WKWebView, byYear: Bool? = nil, pause: Duration = .milliseconds(700)) {
        self.web = web
        self.byYear = byYear ?? (web.url?.host?.contains(#/(?:^|\.)amazon\.[a-z.]+$/#) ?? false)
        self.pause = pause
    }

    /// `found` riceve gli articoli man mano, `status` il numero di pagine lette.
    func run(found: ([Purchase]) -> Void, status: (Int) -> Void, login: (Bool) -> Void) async -> Outcome {
        guard let start = web.url else { return .stuck }
        home = web.backForwardList.currentItem.map { ($0, start) }
        let outcome = await walk(from: start, found: found, status: status, login: login)
        // Chi ha fermato la ricerca ha già riportato indietro la pagina.
        if !Task.isCancelled { comeBack() }
        return outcome
    }

    /// Riapre la pagina degli ordini di partenza. Le pagine lette non restano tra quelle precedenti.
    func comeBack(stopping: Bool = false) {
        guard let home else { return }
        if web.backForwardList.currentItem === home.item {
            // L’elenco può essere andato avanti senza cambiare indirizzo.
            if stopping || pages > 1 { web.reload() }
        } else if web.go(to: home.item) == nil { web.load(URLRequest(url: home.page)) }
    }

    private func walk(from start: URL, found: ([Purchase]) -> Void, status: (Int) -> Void, login: (Bool) -> Void) async -> Outcome {
        func visit(_ page: URL) async -> Bool {
            guard await open(page) else { return false }
            return await signedIn(page, login: login)
        }
        func read() async -> (fresh: Bool, trail: Trail) {
            await reveal()
            let products = (try? await PurchaseReader.products(in: web)) ?? [], trail = await trail()
            // Ricerca fermata: la pagina aperta ormai è un’altra.
            guard !Task.isCancelled else { return (false, Trail()) }
            let purchases = PurchaseReader.purchases(from: products, store: web.url?.host ?? "", inOrders: true)
            let own = products.filter { !$0.suggested }
            if own.count > purchases.count || !purchases.contains(where: \.likely) { needsDetails = needsDetails || !own.isEmpty }
            let before = seen.count
            seen.formUnion(own.compactMap { $0.images.first } + trail.numbers)
            for link in trail.details.compactMap({ URL(string: $0) }) where !details.contains(link) { details.append(link) }
            pages += 1
            found(purchases)
            status(pages)
            return (seen.count > before, trail)
        }

        if byYear {
            let year = Calendar.current.component(.year, from: .now)
            var empty = 0
            for filter in (0..<15).map({ year - $0 }) where empty < 3 {
                var any = false
                for first in stride(from: 0, to: 500, by: 10) {
                    guard !Task.isCancelled else { return .interrupted }
                    guard let page = URL(string: "/your-orders/orders?timeFilter=year-\(filter)&startIndex=\(first)", relativeTo: start)?.absoluteURL,
                          await visit(page) else { break }
                    let result = await read()
                    // Oltre l’ultima pagina il negozio ripete o non mostra ordini.
                    guard result.fresh, !result.trail.numbers.isEmpty || first == 0 else { break }
                    any = true
                    if result.trail.numbers.isEmpty { break }
                }
                empty = any ? 0 : empty + 1
            }
        } else {
            guard await signedIn(start, login: login) else { return Task.isCancelled ? .interrupted : .stuck }
            while pages < 80 {
                guard !Task.isCancelled else { return .interrupted }
                let result = await read()
                guard result.fresh || pages == 1 else { break }
                if let next = URL(string: result.trail.next), next != web.url { guard await visit(next) else { break } }
                else if result.trail.tappable { await tapNext() }
                else { break }
            }
        }
        if needsDetails {
            for page in details.prefix(80) {
                guard !Task.isCancelled else { return .interrupted }
                guard await visit(page) else { continue }
                _ = await read()
            }
        }
        return Task.isCancelled ? .interrupted : pages == 0 ? .stuck : .finished(pages: pages)
    }

    // MARK: Pagine

    /// Vero se l’indirizzo è quello di un elenco di ordini, e non quello di accesso che ci porta.
    static func isOrders(_ page: URL?) -> Bool {
        guard let page, !isLogin(page) else { return false }
        return page.path.contains(#/(?i)(?:^|[\/_-])(?:my-?)?(?:orders?|ordini|ordine|purchases?|acquisti|order-?history)(?:$|[\/_.-])/#)
            && !page.path.contains(#/(?i)cart|checkout|carrello|track|return|resi\b/#)
    }

    static func isLogin(_ page: URL) -> Bool {
        page.path.contains(#/(?i)(?:^|[\/_.-])(?:sign-?in|log-?in|log-?on|accedi|register|registra\w*|auth\w*|ap)(?:$|[\/_.-])/#)
            || (page.host ?? "").contains(#/(?i)^(?:signin|login|accounts?|auth|id|sso)\./#)
    }

    /// Vero quando la pagina aperta è un elenco di ordini pronto da leggere.
    static func isReady(_ web: WKWebView) async -> Bool {
        guard !web.isLoading, isOrders(web.url) else { return false }
        return !((try? await web.callAsyncJavaScript(passwordField, contentWorld: .defaultClient) as? Bool) ?? true)
    }

    /// Cerca nella pagina il link ai propri ordini.
    static func ordersLink(in web: WKWebView) async -> URL? {
        let scan = OrderScan(web: web)
        guard let link = URL(string: await scan.trail().orders), link.host != nil else { return nil }
        return link
    }

    private func open(_ page: URL) async -> Bool {
        try? await Task.sleep(for: pause)
        guard !Task.isCancelled else { return false }
        web.load(URLRequest(url: page))
        return await settle()
    }

    private func settle() async -> Bool {
        try? await Task.sleep(for: .milliseconds(300))
        for _ in 0..<100 {
            guard !Task.isCancelled else { return false }
            if !web.isLoading { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        // Certe pagine non finiscono mai di caricare: ciò che c’è si può leggere.
        return true
    }

    /// Se il negozio richiede di nuovo la password si aspetta la persona, poi si riprende dalla stessa pagina.
    private func signedIn(_ page: URL, login: (Bool) -> Void) async -> Bool {
        guard await trail().login || web.url.map(Self.isLogin) ?? false else { return true }
        login(true)
        defer { login(false) }
        for _ in 0..<600 {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return false }
            guard !web.isLoading, let now = web.url, !Self.isLogin(now), await !trail().login else { continue }
            if now != page { guard await open(page) else { return false } }
            // La copia di prima dell’accesso mostrerebbe ancora la richiesta della password.
            if page == home?.page, let item = web.backForwardList.currentItem { home = (item, page) }
            return true
        }
        return false
    }

    /// Scorre fino in fondo, e continua finché arrivano altri ordini.
    private func reveal() async {
        // Molti negozi scrivono l’elenco solo dopo aver aperto la pagina.
        for _ in 0..<12 {
            if Task.isCancelled { return }
            if let count = try? await PurchaseReader.products(in: web).count, count > 0 { break }
            try? await Task.sleep(for: .milliseconds(400))
        }
        var height = 0.0
        for _ in 0..<40 {
            if Task.isCancelled { return }
            await PurchaseReader.revealAll(in: web)
            if Task.isCancelled { return }
            let more = (try? await web.callAsyncJavaScript(Self.tapMore, contentWorld: .defaultClient) as? Bool) ?? false
            if more { try? await Task.sleep(for: .seconds(1.2)) }
            let now = (try? await web.callAsyncJavaScript("return document.documentElement.scrollHeight", contentWorld: .defaultClient) as? Double) ?? 0
            guard more || now > height + 200 else { return }
            height = now
        }
    }

    private func tapNext() async {
        try? await Task.sleep(for: pause)
        guard !Task.isCancelled else { return }
        _ = try? await web.callAsyncJavaScript(Self.helpers + "const b = nextControl(); if (b) b.click(); return !!b;", contentWorld: .defaultClient)
        try? await Task.sleep(for: .seconds(1.2))
        _ = await settle()
    }

    private func trail() async -> Trail {
        guard let json = try? await web.callAsyncJavaScript(Self.reading, contentWorld: .defaultClient) as? String,
              let trail = try? JSONDecoder().decode(Trail.self, from: Data(json.utf8)) else { return Trail() }
        return trail
    }

    // MARK: Lettura

    private static let passwordField = "return [...document.querySelectorAll('input[type=password]')].some(i => i.offsetWidth > 0 && i.offsetHeight > 0);"

    /// I soli testi che fanno proseguire un elenco. Qualunque altro pulsante resta intoccato.
    private static let helpers = #"""
        const clean = s => (s || '').replace(/\s+/g, ' ').trim();
        const visible = e => e.offsetWidth > 0 && e.offsetHeight > 0;
        const active = e => !e.disabled && e.getAttribute('aria-disabled') !== 'true' && !/disabled/i.test(e.className?.toString() || '') && !e.closest('[aria-disabled=true], .disabled, .a-disabled');
        const label = e => clean(e.innerText) || clean(e.getAttribute('aria-label')) || clean(e.title);
        const nextText = /^(?:(?:pagina )?(?:successiv[ao]|seguente)|avanti|next(?: page)?|vai alla pagina successiva|go to next page)\s*[›»→>]*$|^[›»→]$/i;
        const controls = () => [...document.querySelectorAll('a, button, [role=button]')].filter(e => visible(e) && active(e));
        const carousel = e => e.closest('[class*=carousel i], [class*=slider i], [class*=swiper i], [class*=recommend i]');
        const nextControl = () => document.querySelector('a[rel=next]') || controls().find(e => nextText.test(label(e)) && !carousel(e));
        """#
    private static let tapMore = helpers + #"""
        const more = controls().find(e => /^(?:(?:mostra|carica|vedi|visualizza) (?:altri|più)(?: (?:ordini|acquisti|risultati))?|(?:load|show|view) more(?: (?:orders|purchases|results))?)$/i.test(label(e)) && !carousel(e) && (e.tagName !== 'A' || !e.getAttribute('href') || e.getAttribute('href').startsWith('#')));
        if (more) more.click();
        return !!more;
        """#
    private static let reading = helpers + #"""
        const forbidden = /cancel|annull|return|\breso\b|\bresi\b|refund|rimbors|reorder|riordin|\bbuy|acquista|cart|carrello|checkout|\bpay|paga|invoice|fattura|print|stampa|log-?out|sign-?out|esci|review|recension|help|assist|contact|contatt|track|traccia/i;
        const here = location.href.split('#')[0], links = [...document.querySelectorAll('a[href]')].filter(a => a.host === location.host && a.protocol === location.protocol);
        const orders = links.find(a => /^(?:i miei |i tuoi |my |your |vedi |view )?(?:ordini|acquisti|orders|purchases|ordini e resi|resi e ordini|orders (?:and|&) returns|returns (?:and|&) orders)$/i.test(label(a)) )
            || links.find(a => /(?:^|[\/_-])(?:my-?)?(?:orders|ordini|order-history|purchases|acquisti)(?:$|[\/_.?-])/i.test(a.pathname) && !forbidden.test(a.pathname));
        const next = nextControl(), target = next?.tagName === 'A' && !/^(#|javascript:)/i.test(next.getAttribute('href') || '#') ? next.href : '';
        const details = links.filter(a => /order|ordin|purchase|acquist/i.test(a.pathname) && /\d{4,}/.test(a.pathname + a.search) && !forbidden.test(a.pathname + a.search) && a.href.split('#')[0] !== here).map(a => a.href.split('#')[0]);
        return JSON.stringify({
            login: [...document.querySelectorAll('input[type=password]')].some(visible),
            orders: orders?.href || '', next: target, tappable: !!next && !target, details: [...new Set(details)].slice(0, 100),
            numbers: [...new Set((document.body?.innerText || '').match(/\b\d{3}-\d{7}-\d{7}\b/g) || [])]
        });
        """#
}
