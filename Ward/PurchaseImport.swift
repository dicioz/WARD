import PDFKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import WebKit

// MARK: - Da dove

/// I modi per portare in WARD. ciò che si è comprato online.
struct PurchaseSources: View {
    struct Shop: Identifiable, Hashable {
        let name: String
        let page: URL
        /// Dopo l’accesso la pagina si apre già sugli ordini.
        var opensOrders = false
        var id: String { name }

        init(_ name: String, _ page: String, opensOrders: Bool = false) {
            self.name = name
            self.page = URL(string: page)!
            self.opensOrders = opensOrders
        }
        init(page: URL) {
            name = page.host?.replacing(#/^www\./#, with: "") ?? "Negozio"
            self.page = page
        }
    }

    private static let shops = [
        Shop("Amazon", "https://www.amazon.it/gp/css/order-history", opensOrders: true),
        Shop("Zara", "https://www.zara.com/it/"),
        Shop("SHEIN", "https://it.shein.com/user/orders/list", opensOrders: true),
        Shop("Zalando", "https://www.zalando.it/"),
        Shop("H&M", "https://www2.hm.com/it_it/index.html"),
        Shop("ASOS", "https://my.asos.com/my-account/orders", opensOrders: true),
        Shop("Vinted", "https://www.vinted.it/my_orders", opensOrders: true),
        Shop("Nike", "https://www.nike.com/it/"),
        Shop("Mango", "https://shop.mango.com/it/it"),
        Shop("Uniqlo", "https://www.uniqlo.com/it/it/"),
        Shop("Bershka", "https://www.bershka.com/it/"),
        Shop("Pull&Bear", "https://www.pullandbear.com/it/"),
        Shop("eBay", "https://www.ebay.it/mye/myebay/purchase", opensOrders: true)
    ]

    let saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var address = ""
    @State private var shop: Shop?
    @State private var gmail = false
    @State private var choosing = false
    @State private var file: PurchaseFile?
    @State private var forgetting = false
    @State private var failure: String?
    /// Da un negozio è già arrivato qualcosa: chiudendo si torna al guardaroba.
    @State private var imported = false

    var body: some View {
        Form {
            Section {
                let columns = type.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 96), spacing: 8)]
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(Self.shops) { shop in
                        Button { self.shop = shop } label: {
                            Text(shop.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity, minHeight: 52).padding(.horizontal, 6)
                                .background(Color.backdrop, in: .rect(cornerRadius: 14))
                        }.buttonStyle(TileButtonStyle())
                    }
                }.padding(.vertical, 4)
                HStack {
                    TextField("Altro negozio o link di un capo", text: $address)
                        .keyboardType(.webSearch).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .submitLabel(.go).onSubmit(open)
                    Button("Apri", action: open).disabled(address.trimmed.isEmpty)
                }
            } header: {
                Text("Dal negozio")
            } footer: {
                Text("Accedi sul sito del negozio: quando lo decidi tu, WARD. scorre i tuoi ordini e trova i vestiti. La password la vede solo il negozio.")
                    .foregroundStyle(Color.inkSecondary)
            }
            Section {
                Button { gmail = true } label: { row("Gmail", systemImage: "envelope") }
                Button { choosing = true } label: { row("Email o PDF salvati", systemImage: "doc") }
            } header: {
                Text("Dalle email d’ordine")
            } footer: {
                Text("Hai ordini in un’altra casella? Inoltrali al tuo Gmail: WARD. li trova lì. Oppure salva l’email in PDF e condividila con WARD.")
                    .foregroundStyle(Color.inkSecondary)
            }
            Section {
                Button("Esci da tutti i negozi", role: .destructive) { forgetting = true }
            }
        }
        .navigationTitle("Acquisti online").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi", systemImage: "xmark") { if imported { saved() } else { dismiss() } } } }
        .navigationDestination(item: $shop) { ShopBrowser(shop: $0) { imported = true } }
        .navigationDestination(isPresented: $gmail) { GmailImport(saved: saved) }
        .navigationDestination(item: $file) { PurchaseFileImport(file: $0, saved: saved) }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.pdf, .emailMessage]) { choice in
            guard case .success(let url) = choice else { return }
            file = PurchaseFile(opening: url)
            if file == nil { failure = "Impossibile leggere il file." }
        }
        .confirmationDialog("Uscire da tutti i negozi?", isPresented: $forgetting, titleVisibility: .visible) {
            Button("Esci", role: .destructive) { ShopBrowser.forgetVisits() }
            Button("Annulla", role: .cancel) {}
        } message: { Text("WARD. dimentica gli accessi fatti qui dentro. I capi già importati restano.") }
        .failureAlert($failure)
    }

    private func row(_ title: String, systemImage: String) -> some View {
        HStack {
            Label(title, systemImage: systemImage).foregroundStyle(Color.ink)
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkSecondary).accessibilityHidden(true)
        }.contentShape(.rect)
    }

    private func open() {
        guard let page = ShopBrowser.page(for: address) else { return }
        shop = Shop(page: page)
    }
}

// MARK: - Negozio

/// Il sito del negozio dentro WARD. La persona accede e apre i suoi ordini; la ricerca parte solo quando tocca il pulsante.
/// Alla fine si resta sulla pagina degli ordini, con i capi trovati in un riquadro che si può chiudere.
struct ShopBrowser: View {
    let shop: PurchaseSources.Shop
    /// Dei capi sono stati salvati. Il negozio resta aperto: si può continuare.
    let imported: () -> Void
    @State private var browser = Browser()
    @State private var basket = PurchaseBasket()
    @State private var work: Task<Void, Never>?
    @State private var search: OrderScan?
    @State private var pages = 0
    @State private var waitingLogin = false
    /// La pagina aperta è un elenco di ordini: si può cominciare, se la persona lo chiede.
    @State private var ready = false
    /// Quanti capi c’erano prima della ricerca in corso.
    @State private var started = 0
    @State private var summary: String?
    @State private var showingResults = false
    @State private var picking = false
    @State private var message: String?

    private var busy: Bool { work != nil }

    var body: some View {
        WebPage(browser: browser)
            // Mentre WARD. scorre gli ordini un tocco lo porterebbe altrove.
            .allowsHitTesting(!busy || waitingLogin)
            .overlay(alignment: .top) {
                if browser.progress < 1 { ProgressView(value: browser.progress).progressViewStyle(.linear).accessibilityLabel("Caricamento della pagina") }
            }
            .overlay {
                if let problem = browser.problem, !busy {
                    ContentUnavailableView {
                        Label("Pagina non disponibile", systemImage: "wifi.exclamationmark")
                    } description: { Text(problem) } actions: { Button("Riprova") { browser.open(shop.page) } }
                        .background(Color.surface)
                }
            }
            .safeAreaBar(edge: .bottom) { controls.padding(.horizontal, Metrics.margin).padding(.vertical, 8) }
            .navigationTitle(browser.host.isEmpty ? shop.name : browser.host).navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled()
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("Pagina precedente", systemImage: "chevron.backward.circle") { browser.web.goBack() }.disabled(!browser.canGoBack || busy)
                    Button("Ricarica", systemImage: "arrow.clockwise") { browser.web.reload() }.disabled(busy)
                }
            }
            .task {
                if browser.web.url == nil { browser.open(shop.page) }
                // Guarda soltanto che pagina è aperta, per proporre il pulsante giusto: da qui non parte nessuna ricerca.
                while !Task.isCancelled {
                    if !busy { ready = await OrderScan.isReady(browser.web) }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            .onDisappear { if !picking { stop() } }
            .sheet(isPresented: $picking) {
                NavigationStack { PurchasePicker(basket: basket, agent: browser.agent, saved: keepBrowsing) }
            }
            .failureAlert($message)
    }

    @ViewBuilder private var controls: some View {
        if busy {
            VStack(spacing: 10) {
                if waitingLogin {
                    Text("Il negozio chiede di nuovo l’accesso. Appena entri, la ricerca che hai avviato riprende.").font(.subheadline).multilineTextAlignment(.center)
                } else {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(status).font(.subheadline).monospacedDigit()
                    }.accessibilityElement(children: .combine)
                }
                Button("Ferma", action: interrupt).font(.subheadline)
            }.frame(maxWidth: .infinity, minHeight: 64)
        } else if showingResults {
            VStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(summary ?? "").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink).frame(maxWidth: .infinity, alignment: .leading)
                    Button("Chiudi i risultati", systemImage: "xmark") { showingResults = false }
                        .labelStyle(.iconOnly).foregroundStyle(Color.inkSecondary).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                }
                PrimaryAction(title: "Rivedi e importa", systemImage: "square.and.arrow.down") { picking = true }
                HStack(spacing: 20) {
                    if ready { Button("Cerca di nuovo", action: start) }
                    Button("Solo questa pagina", action: readPage)
                }.font(.subheadline)
            }
        } else {
            VStack(spacing: 8) {
                Text(summary ?? hint).font(.footnote).foregroundStyle(Color.inkSecondary).multilineTextAlignment(.center)
                Group {
                    if ready { PrimaryAction(title: "Inizia l’importazione", systemImage: "sparkle.magnifyingglass", action: start) }
                    else { PrimaryAction(title: "Vai ai tuoi ordini", systemImage: "bag", action: openOrders) }
                }.disabled(browser.problem != nil)
                HStack(spacing: 20) {
                    Button("Solo questa pagina", action: readPage)
                    if !basket.items.isEmpty { Button("Rivedi gli articoli trovati") { picking = true } }
                }.font(.subheadline)
            }
        }
    }

    private var hint: String {
        if ready { return "Quando vuoi, cerco i vestiti in tutti i tuoi ordini. Poi scegli tu cosa salvare." }
        return shop.opensOrders ? "Accedi per vedere i tuoi ordini. L’importazione la avvii tu." : "Accedi e apri i tuoi ordini. L’importazione la avvii tu."
    }

    private var status: String { pages == 0 ? "Leggo la pagina" : "Pagina \(pages) · \(Self.clothes(basket.clothes))" }

    private static func clothes(_ count: Int) -> String { count == 1 ? "1 capo" : "\(count) capi" }

    /// Solo dal pulsante.
    private func start() {
        guard work == nil else { return }
        let before = basket.clothes, scan = OrderScan(web: browser.web)
        begin()
        started = before
        search = scan
        work = Task {
            let outcome = await scan.run(found: { basket.add($0) }, status: { pages = $0 }, login: { waitingLogin = $0 })
            guard !Task.isCancelled else { return }
            stop()
            if outcome == .stuck { message = "Non riesco a leggere gli ordini. Apri la pagina dei tuoi ordini e riprova." }
            else { show(since: before) }
        }
    }

    /// Ferma la ricerca e torna agli ordini, tenendo ciò che è già stato trovato.
    private func interrupt() {
        let scan = search
        stop()
        scan?.comeBack(stopping: true)
        show(since: started, interrupted: true)
    }

    private func begin() {
        pages = 0
        summary = nil
        showingResults = false
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func stop() {
        work?.cancel()
        work = nil
        search = nil
        waitingLogin = false
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Dice che cosa c’è di nuovo senza coprire la pagina: l’elenco si apre solo se la persona lo chiede.
    private func show(since before: Int, interrupted: Bool = false) {
        let total = basket.clothes, new = total - before, read = pages == 1 ? "1 pagina" : "\(pages) pagine"
        showingResults = new > 0
        if new > 0 {
            summary = (before > 0 ? "\(Self.clothes(new)) in più: ora sono \(total)" : "\(Self.clothes(new)) in \(read)") + (interrupted ? ", prima di fermarmi" : "")
        } else if interrupted {
            summary = "Ricerca fermata."
        } else {
            summary = total > 0 ? "Ho letto \(read): nessun capo nuovo." : "Ho letto \(read) senza trovare vestiti. Se non è la pagina dei tuoi ordini, aprila e riprova."
        }
    }

    /// I capi scelti sono nel guardaroba: si chiude l’elenco, non il negozio.
    private func keepBrowsing() {
        picking = false
        showingResults = false
        summary = "Capi salvati nel guardaroba. Puoi continuare da qui."
        imported()
    }

    /// Porta alla pagina degli ordini e si ferma lì.
    private func openOrders() {
        Task {
            guard let orders = await OrderScan.ordersLink(in: browser.web) else {
                message = "Accedi e apri la pagina dei tuoi ordini. Se li vedi già, tocca Solo questa pagina."
                return
            }
            guard !busy else { return }
            browser.open(orders)
        }
    }

    private func readPage() {
        guard work == nil else { return }
        let before = basket.clothes
        begin()
        started = before
        work = Task {
            await PurchaseReader.revealAll(in: browser.web)
            let products = (try? await PurchaseReader.products(in: browser.web)) ?? []
            let found = PurchaseReader.purchases(from: products, store: browser.web.url?.host ?? "")
            guard !Task.isCancelled else { return }
            stop()
            guard !found.isEmpty else {
                message = "Non ho trovato articoli in questa pagina. Apri i tuoi ordini o la scheda di un capo."
                return
            }
            pages = 1
            basket.add(found)
            show(since: before)
        }
    }

    /// Un indirizzo scritto a mano, oppure una ricerca.
    static func page(for text: String) -> URL? {
        let text = text.trimmed
        guard !text.isEmpty else { return nil }
        if !text.contains(" "), text.contains(".") {
            let address = text.contains("://") ? text.replacing(#/^http:/#, with: "https:") : "https://" + text
            if let url = URL(string: address), url.scheme == "https", url.host != nil { return url }
        }
        var search = URLComponents(string: "https://duckduckgo.com/")!
        search.queryItems = [URLQueryItem(name: "q", value: text)]
        return search.url
    }

    /// Cancella cookie e accessi ai negozi.
    static func forgetVisits() {
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
    }
}

@MainActor @Observable final class Browser: NSObject, WKNavigationDelegate, WKUIDelegate {
    private(set) var host = ""
    private(set) var progress = 0.0
    private(set) var canGoBack = false
    private(set) var problem: String?
    private(set) var agent: String?
    @ObservationIgnored private var watchers: [NSKeyValueObservation] = []

    @ObservationIgnored private(set) lazy var web: WKWebView = {
        let setup = WKWebViewConfiguration()
        // Come Safari: senza questo alcuni negozi mostrano solo l’invito a cambiare browser.
        let version = UIDevice.current.systemVersion.split(separator: ".").prefix(2).joined(separator: ".")
        setup.applicationNameForUserAgent = "Version/\(version) Mobile/15E148 Safari/604.1"
        setup.allowsInlineMediaPlayback = true
        let web = WKWebView(frame: .zero, configuration: setup)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = false
        watchers = [
            web.observe(\.estimatedProgress) { [weak self] web, _ in MainActor.assumeIsolated { self?.progress = web.estimatedProgress } },
            web.observe(\.canGoBack) { [weak self] web, _ in MainActor.assumeIsolated { self?.canGoBack = web.canGoBack } },
            web.observe(\.url) { [weak self] web, _ in MainActor.assumeIsolated { self?.host = web.url?.host?.replacing(#/^www\./#, with: "") ?? "" } }
        ]
        return web
    }()

    func open(_ page: URL) {
        problem = nil
        web.load(URLRequest(url: page))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        problem = nil
        Task { agent = try? await webView.evaluateJavaScript("navigator.userAgent") as? String }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        let code = (error as NSError).code
        // Una pagina interrotta da un’altra non è un errore.
        guard code != NSURLErrorCancelled, code != 102 else { return }
        problem = "Controlla la connessione e riprova."
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        // Niente salti verso altre app: gli ordini si leggono qui.
        ["https", "http", "about", "blob", "data"].contains(action.request.url?.scheme?.lowercased() ?? "") ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // I link che aprirebbero un’altra finestra restano in questa.
        webView.load(action.request)
        return nil
    }
}

private struct WebPage: UIViewRepresentable {
    let browser: Browser
    func makeUIView(context: Context) -> WKWebView { browser.web }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

// MARK: - Scelta

/// Gli articoli trovati finora, anche in pagine diverse.
@MainActor @Observable final class PurchaseBasket {
    private(set) var items: [Purchase] = []
    var chosen = Set<UUID>()
    @ObservationIgnored private var judged = Set<UUID>()
    /// I capi da proporre, senza resi né altri articoli.
    var clothes: Int { items.count { $0.likely && !$0.returned } }

    func add(_ found: [Purchase]) {
        var known = Set(items.map(\.key))
        items += found.filter { known.insert($0.key).inserted }
    }

    /// Parte con i capi già scelti, tranne quelli che sono nel guardaroba.
    func propose(owned: (Purchase) -> Bool) {
        for item in items where judged.insert(item.id).inserted && item.likely && !item.returned && !owned(item) { chosen.insert(item.id) }
    }
}

struct PurchasePicker: View {
    let basket: PurchaseBasket
    let agent: String?
    let saved: () -> Void
    @Query private var garments: [Garment]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var importing = false
    /// I capi dell’importazione in corso. Le foto sono pesanti: se sono tanti si procede a gruppi.
    @State private var group: [Purchase] = []
    private static let groupSize = 30

    private var chosen: [Purchase] { basket.items.filter { basket.chosen.contains($0.id) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                let likely = basket.items.filter { $0.likely && !$0.returned }, returned = basket.items.filter { $0.likely && $0.returned }, others = basket.items.filter { !$0.likely }
                if !likely.isEmpty { section("Capi", likely) }
                if !returned.isEmpty { section("Resi o annullati", returned) }
                if !others.isEmpty { section(likely.isEmpty ? "Articoli" : "Altri articoli", others) }
            }.padding(.horizontal, Metrics.gridGap * 2).padding(.vertical, 12)
        }
        .background(Color.surface)
        .safeAreaBar(edge: .bottom) {
            if !basket.chosen.isEmpty {
                let count = basket.chosen.count
                PrimaryAction(title: count == 1 ? "Importa 1 capo" : count > Self.groupSize ? "Importa i primi \(Self.groupSize) di \(count)" : "Importa \(count) capi", systemImage: "square.and.arrow.down") {
                    group = Array(chosen.prefix(Self.groupSize))
                    importing = true
                }
                    .padding(.horizontal, Metrics.margin).padding(.vertical, 8)
            }
        }
        .navigationTitle("Cosa importare?").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Indietro") { dismiss() } }
            ToolbarItem(placement: .primaryAction) {
                Button(basket.chosen.isEmpty ? "Scegli tutti" : "Nessuno") {
                    basket.chosen = basket.chosen.isEmpty ? Set(basket.items.filter { $0.likely && !$0.returned && !isOwned($0) }.map(\.id)) : []
                }
            }
        }
        .onAppear { basket.propose(owned: isOwned) }
        .navigationDestination(isPresented: $importing) {
            BatchReview(drafts: [], waiting: group.map { IncomingPhoto(purchase: $0, agent: agent) }) {
                basket.chosen.subtract(group.map(\.id))
                if basket.chosen.isEmpty { saved() } else { importing = false }
            }
                .navigationBarBackButtonHidden()
        }
    }

    private func isOwned(_ item: Purchase) -> Bool {
        garments.contains { garment in
            guard let store = garment.receiptStore, store.caseInsensitiveCompare(item.receipt.store) == .orderedSame else { return false }
            if let code = garment.receiptCode, !item.receipt.code.isEmpty { return code.caseInsensitiveCompare(item.receipt.code) == .orderedSame }
            return garment.name.caseInsensitiveCompare(item.fields.name) == .orderedSame && garment.size == item.fields.size
        }
    }

    private func section(_ title: String, _ items: [Purchase]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).foregroundStyle(Color.ink).padding(.horizontal, 4).accessibilityAddTraits(.isHeader)
            let columns = type.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 105), spacing: Metrics.gridGap, alignment: .top)]
            LazyVGrid(columns: columns, spacing: 16) { ForEach(items) { tile($0) } }
        }
    }

    private func tile(_ item: Purchase) -> some View {
        let selected = basket.chosen.contains(item.id)
        return Button {
            if selected { basket.chosen.remove(item.id) } else { basket.chosen.insert(item.id) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                PurchaseThumbnail(item: item, agent: agent)
                    .aspectRatio(0.8, contentMode: .fit).clipShape(.rect(cornerRadius: 12)).opacity(selected ? 1 : 0.5)
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 22)).symbolRenderingMode(.palette)
                            .foregroundStyle(selected ? Color.onLoden : Color.inkSecondary, selected ? Color.loden : Color.inkSecondary).padding(8)
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.fields.name).font(.footnote.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(type.isAccessibilitySize ? nil : 2)
                    let details = isOwned(item) ? "Già nel guardaroba" : [item.fields.size, item.receipt.price].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !details.isEmpty { Text(details).font(.caption).foregroundStyle(Color.inkSecondary).lineLimit(1) }
                }.multilineTextAlignment(.leading).padding(.horizontal, 4)
            }
        }
        .buttonStyle(TileButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct PurchaseThumbnail: View {
    let item: Purchase
    let agent: String?
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        Color.backdrop
            .overlay {
                if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
                else if failed { Image(systemName: "photo").foregroundStyle(Color.inkSecondary) }
                else { ProgressView() }
            }
            .clipped().accessibilityHidden(true)
            .task {
                guard image == nil else { return }
                image = await PurchaseReader.thumbnail(of: item, agent: agent)
                failed = image == nil
            }
    }
}

// MARK: - Gmail

struct GmailImport: View {
    let saved: () -> Void
    @State private var account: MailAccount?
    @State private var address = ""
    @State private var password = ""
    @State private var basket = PurchaseBasket()
    @State private var work: Task<Void, Never>?
    @State private var status = ""
    @State private var progress: Double?
    @State private var summary: String?
    @State private var picking = false
    @State private var failure: String?

    private var busy: Bool { work != nil }

    var body: some View {
        Form {
            if let account {
                Section {
                    LabeledContent("Casella", value: account.address)
                    if busy {
                        VStack(alignment: .leading, spacing: 8) {
                            if let progress { ProgressView(value: progress) { Text(status) } } else { ProgressView { Text(status) }.frame(maxWidth: .infinity) }
                        }
                        Button("Interrompi", role: .cancel) { stop() }
                    } else {
                        Button("Cerca le email d’ordine", systemImage: "magnifyingglass") { search(account) }
                        if !basket.items.isEmpty { Button("Rivedi gli articoli trovati", systemImage: "bag") { picking = true } }
                    }
                } footer: {
                    Text(summary ?? "WARD. cerca le email d’ordine dell’ultimo anno, anche quelle inoltrate, in sola lettura. Le foto si scaricano dal negozio solo quando le vedi nell’elenco.")
                        .foregroundStyle(Color.inkSecondary)
                }
                Section {
                    Button("Scollega Gmail", role: .destructive) {
                        MailAccount.forget()
                        self.account = nil
                        basket = PurchaseBasket()
                        summary = nil
                    }.disabled(busy)
                } footer: {
                    Text("Per togliere del tutto l’accesso elimina anche la password per le app dal tuo account Google.").foregroundStyle(Color.inkSecondary)
                }
            } else {
                Section {
                    Text("Google chiede una password creata apposta per WARD., diversa da quella del tuo account.").foregroundStyle(Color.ink)
                    Link(destination: URL(string: "https://myaccount.google.com/apppasswords")!) { Label("Crea la password per WARD.", systemImage: "arrow.up.right") }
                } header: {
                    Text("1. Crea la password")
                } footer: {
                    Text("Serve la verifica in due passaggi attiva sul tuo account Google. Scrivi WARD come nome e copia le 16 lettere.").foregroundStyle(Color.inkSecondary)
                }
                Section {
                    TextField("Indirizzo Gmail", text: $address).keyboardType(.emailAddress).textContentType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Password per le app", text: $password).textContentType(.password)
                    if busy { ProgressView("Collegamento a Gmail") }
                    else { Button("Collega", action: connect).disabled(!address.contains("@") || password.filter { !$0.isWhitespace }.count < 16) }
                } header: {
                    Text("2. Incollala qui")
                } footer: {
                    Text("Resta nel Portachiavi di questo iPhone. Questa password darebbe accesso a tutta la posta: WARD. la usa solo per cercare gli ordini e apre la casella in sola lettura. Puoi revocarla quando vuoi.")
                        .foregroundStyle(Color.inkSecondary)
                }
            }
        }
        .navigationTitle("Gmail").navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(busy)
        .onAppear { if account == nil { account = MailAccount.saved() } }
        .onDisappear { if !picking { stop() } }
        .sheet(isPresented: $picking) { NavigationStack { PurchasePicker(basket: basket, agent: nil, saved: saved) } }
        .failureAlert($failure)
    }

    private func stop() {
        work?.cancel()
        work = nil
    }

    private func connect() {
        // Google mostra la password a gruppi di quattro lettere.
        let candidate = MailAccount(address: address.trimmed, password: password.filter { !$0.isWhitespace })
        work = Task {
            defer { work = nil }
            let box = Mailbox()
            do {
                try await box.open(candidate)
                await box.close()
                guard !Task.isCancelled else { return }
                guard candidate.save() else { failure = "Non riesco a salvare la password nel Portachiavi."; return }
                account = candidate
                password = ""
            } catch {
                await box.close()
                if !Task.isCancelled { failure = explanation(of: error) }
            }
        }
    }

    private func search(_ account: MailAccount) {
        status = "Cerco le email d’ordine"
        progress = nil
        summary = nil
        work = Task {
            defer { work = nil }
            let box = Mailbox()
            do {
                try await box.open(account)
                let messages = try await box.orders(), page = SealedPage()
                var withItems = 0
                for (index, id) in messages.enumerated() {
                    guard !Task.isCancelled else { break }
                    status = "Leggo l’email \(index + 1) di \(messages.count)"
                    progress = Double(index) / Double(messages.count)
                    guard let message = try await box.message(id) else { continue }
                    let found = await OrderMail.purchases(in: message, with: page)
                    if found.contains(where: \.likely) { withItems += 1 }
                    // Nelle email gli articoli che non sono capi sono quasi sempre pubblicità.
                    basket.add(found.filter(\.likely))
                }
                await box.close()
                guard !Task.isCancelled else { return }
                summary = messages.isEmpty ? "Nessuna email d’ordine nell’ultimo anno."
                    : basket.items.isEmpty ? "Ho letto \(messages.count) email, ma nessuna mostra la foto di un capo. Prova dal sito del negozio."
                    : "Ho letto \(messages.count) email: \(withItems) mostrano dei capi."
                picking = !basket.items.isEmpty
            } catch {
                await box.close()
                if !Task.isCancelled { failure = explanation(of: error) }
            }
        }
    }

    private func explanation(of error: any Error) -> String {
        switch error {
        case MailError.refused: "Google non accetta indirizzo o password. Usa la password per le app, non quella del tuo account."
        case MailError.unreachable: "Gmail non risponde. Controlla la connessione e riprova."
        default: "Gmail ha dato una risposta inattesa. Riprova tra poco."
        }
    }
}

// MARK: - File

/// Un’email o un PDF d’ordine scelto da File o condiviso da un’altra app.
struct PurchaseFile: Identifiable, Hashable {
    let id = UUID()
    let data: Data
    let isPDF: Bool

    init?(opening url: URL) {
        guard url.isFileURL else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count < 60_000_000 else { return nil }
        self.data = data
        isPDF = data.starts(with: Data("%PDF".utf8))
        // iOS lascia una copia di ciò che si condivide con l’app.
        if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) }
    }
}

struct PurchaseFileImport: View {
    let file: PurchaseFile
    let saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var basket = PurchaseBasket()
    @State private var pages: [IncomingPhoto] = []
    @State private var done = false

    var body: some View {
        Group {
            if !done { ProgressView("Leggo l’ordine").frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if !pages.isEmpty { BatchReview(drafts: [], waiting: pages, saved: saved).navigationBarBackButtonHidden() }
            else if !basket.items.isEmpty { PurchasePicker(basket: basket, agent: nil, saved: saved).navigationBarBackButtonHidden() }
            else {
                ContentUnavailableView("Nessun capo trovato", systemImage: "doc.questionmark",
                                       description: Text("Il file non mostra foto di capi. Prova dal sito del negozio, oppure aggiungi una foto."))
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } } }
            }
        }
        .task {
            guard !done else { return }
            if file.isPDF { pages = await Self.pages(of: file.data).map { IncomingPhoto(data: $0) } }
            else { basket.add(await OrderMail.purchases(in: MailMessage(file.data), with: SealedPage())) }
            done = true
        }
    }

    /// Ogni pagina diventa una foto in cui cercare i capi.
    @concurrent private static func pages(of data: Data) async -> [Data] {
        guard let document = PDFDocument(data: data) else { return [] }
        return (0..<min(document.pageCount, 10)).compactMap { index in
            guard let page = document.page(at: index) else { return nil }
            let box = page.bounds(for: .mediaBox), scale = 2000 / max(box.width, box.height, 1)
            return page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox).jpegData(compressionQuality: 0.92)
        }
    }
}
