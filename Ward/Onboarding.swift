import SwiftUI

/// Come si esce dalla presentazione.
enum FirstStep { case purchases, photos, sample, later }

/// Quattro schermate, mostrate al primo avvio e riapribili dal Profilo. Non legge e non modifica i capi.
struct Presentation: View {
    @Binding var liveWeatherEnabled: Bool
    @ObservedObject var location: SeasonLocation
    let finish: (FirstStep) -> Void
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: Int
    private let last = 3

    init(liveWeatherEnabled: Binding<Bool>, location: SeasonLocation, page: Int = 0, finish: @escaping (FirstStep) -> Void) {
        _liveWeatherEnabled = liveWeatherEnabled
        self.location = location
        self.finish = finish
        _page = State(initialValue: page)
    }

    var body: some View {
        TabView(selection: $page) {
            welcome.tag(0)
            filling.tag(1)
            advice.tag(2)
            privacy.tag(3)
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .background(Color.surface)
        .safeAreaBar(edge: .top, spacing: 0) {
            HStack {
                Spacer()
                Button("Salta") { finish(.later) }
                    .buttonStyle(.glass).buttonBorderShape(.capsule)
                    .opacity(page == last ? 0 : 1).disabled(page == last).accessibilityHidden(page == last)
                    .accessibilityIdentifier("presentation.skip")
            }.padding(.horizontal, Metrics.margin).padding(.vertical, 6)
        }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            VStack(spacing: 14) {
                dots
                if page != last { PrimaryAction(title: "Continua", systemImage: "arrow.right") { move(to: page + 1) } }
                else if !scrollsChoices { choices }
            }.padding(.horizontal, Metrics.margin).padding(.vertical, 10)
        }
        .interactiveDismissDisabled()
    }

    /// Con il testo molto grande o l’iPhone in orizzontale le scelte scorrono con la pagina, altrimenti la coprirebbero.
    private var scrollsChoices: Bool { type.isAccessibilitySize || height == .compact }

    private func move(to next: Int) {
        if reduceMotion { page = next } else { withAnimation(.smooth) { page = next } }
    }

    private var dots: some View {
        HStack(spacing: 8) {
            ForEach(0...last, id: \.self) { index in
                Capsule().fill(index == page ? Color.loden : Color.inkSecondary.opacity(0.35))
                    .frame(width: index == page ? 20 : 7, height: 7)
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: page)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Schermata \(page + 1) di \(last + 1)")
    }

    /// La scelta finale: un’azione tinta e le alternative, tutte con lo stesso esito di quelle nell’app.
    private var choices: some View {
        VStack(spacing: 8) {
            PrimaryAction(title: "Scegli foto", systemImage: "photo.on.rectangle") { finish(.photos) }
            Button { finish(.purchases) } label: {
                Label("Importa acquisti online", systemImage: "bag").font(.headline).frame(maxWidth: .infinity, minHeight: 34)
            }.buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.large)
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            layout {
                Button { finish(.sample) } label: { Text("Vedi un esempio").frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }
                Button { finish(.later) } label: { Text("Lo faccio dopo").frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }
            }.font(.subheadline.weight(.medium))
        }
    }

    // MARK: Schermate

    private var welcome: some View {
        PresentationPage(title: "Il tuo guardaroba, in ordine.",
                         text: "WARD. raccoglie i tuoi capi, ti aiuta ad abbinarli e ricorda cosa hai indossato.") {
            RailArt(active: page == 0)
        } details: {
            PresentationPoint(symbol: "iphone", title: "Solo su questo iPhone", text: "I tuoi capi e le tue foto restano qui.")
            PresentationPoint(symbol: "person.crop.circle.badge.xmark", title: "Senza account", text: "Nessuna registrazione e nessun tracciamento.")
        }
    }

    private var filling: some View {
        PresentationPage(title: "Riempilo in pochi minuti",
                         text: "Non serve fotografare un capo alla volta.") {
            SplitArt(active: page == 1)
        } details: {
            PresentationPoint(symbol: "camera", title: "Più capi in una foto", text: "WARD. li separa, li ritaglia e propone nome e colore.")
            PresentationPoint(symbol: "bag", title: "Acquisti online", beta: true, text: "Li trova nei tuoi ordini o nelle email dei negozi.")
            PresentationPoint(symbol: "doc.viewfinder", title: "Scontrino", beta: true, text: "Fotografalo e controlla i capi trovati.")
        }
    }

    private var advice: some View {
        PresentationPage(title: "Cosa mi metto oggi?",
                         text: "WARD. propone outfit con i capi che hai già, adatti al meteo e a dove devi andare.") {
            WeatherArt(active: page == 2)
        } details: {
            VStack(alignment: .leading, spacing: 12) {
                LiveWeatherSettings(enabled: $liveWeatherEnabled, location: location)
                Text("È facoltativo: senza, WARD. usa una stima della stagione.")
                    .font(.footnote).foregroundStyle(Color.inkSecondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(16).background(Color.backdrop, in: .rect(cornerRadius: 20))
        }
    }

    private var privacy: some View {
        PresentationPage(title: "I tuoi dati restano tuoi",
                         text: "Capi, foto e diario non entrano nel backup di iCloud. Senza una copia, se perdi l’iPhone perdi anche loro.") {
            LockArt(active: page == 3)
        } details: {
            PresentationPoint(symbol: "square.and.arrow.up", title: "Salva una copia ogni tanto",
                              text: "Apri il Profilo e tocca «Crea una copia»: potrai ripristinarla anche su un altro iPhone.")
            if scrollsChoices { choices }
        }
    }
}

/// Illustrazione, titolo e dettagli: la struttura comune delle quattro schermate.
private struct PresentationPage<Art: View, Details: View>: View {
    let title: String
    let text: String
    @ViewBuilder let art: Art
    @ViewBuilder let details: Details
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                // Con il testo molto grande o l’iPhone in orizzontale il disegno lascia spazio alle parole.
                if !type.isAccessibilitySize, height != .compact {
                    art.frame(maxWidth: .infinity).frame(height: 230)
                        .background(Color.backdrop, in: .rect(cornerRadius: 28))
                        .clipShape(.rect(cornerRadius: 28))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).font(.title.bold()).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                    Text(text).foregroundStyle(Color.inkSecondary)
                }.fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 18) { details }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Metrics.margin).padding(.top, 8).padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct PresentationPoint: View {
    let symbol: String
    let title: String
    var beta = false
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Color.loden).frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(title).font(.headline).foregroundStyle(Color.ink)
                    if beta { BetaBadge() }
                }
                Text(text).font(.subheadline).foregroundStyle(Color.inkSecondary)
            }.fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }
}

// MARK: - Animazioni, una per schermata

/// Porta un disegno dallo stato iniziale a quello finale quando la sua schermata è visibile.
/// Con Riduci movimento si vede subito quello finale.
private struct Entrance: ViewModifier {
    let active: Bool
    let animation: Animation
    @Binding var shown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.task(id: active) {
            guard active else { shown = false; return }
            if reduceMotion { shown = true; return }
            try? await Task.sleep(for: .seconds(0.35))
            guard !Task.isCancelled else { return }
            withAnimation(animation) { shown = true }
        }
    }
}

/// I capi scivolano sull’asta.
private struct RailArt: View {
    let active: Bool
    @State private var shown = false
    private let items: [SampleGarment.Drawing] = [.coat, .sweater, .shirt, .tshirt]

    var body: some View {
        VStack(spacing: 0) {
            Wordmark().padding(.top, 14)
            ZStack(alignment: .top) {
                Capsule().fill(Color.inkSecondary.opacity(0.55)).frame(height: 4).padding(.horizontal, 18)
                HStack(spacing: -10) {
                    ForEach(items.indices, id: \.self) { index in
                        VStack(spacing: -7) {
                            Image(systemName: "hanger").font(.system(size: 30)).foregroundStyle(Color.inkSecondary)
                            GarmentDrawing(kind: items[index]).frame(height: 108).garmentShadow(radius: 4)
                        }
                    }
                }
                .padding(.top, -7)
                .offset(x: shown ? 0 : 420)
            }.padding(.top, 12)
            Spacer(minLength: 0)
        }
        .modifier(Entrance(active: active, animation: .spring(duration: 0.9, bounce: 0.18), shown: $shown))
    }
}

/// Una foto sola con tre capi diventa tre capi separati.
private struct SplitArt: View {
    let active: Bool
    @State private var shown = false
    private let items: [SampleGarment.Drawing] = [.sweater, .jeans, .sneakers]

    var body: some View {
        HStack(spacing: shown ? 12 : 0) {
            ForEach(items.indices, id: \.self) { index in
                GarmentDrawing(kind: items[index]).garmentShadow(radius: 4)
                    .padding(10)
                    .frame(width: shown ? 96 : 78, height: 132)
                    .background(Color.surface.opacity(shown ? 1 : 0), in: .rect(cornerRadius: 14))
            }
        }
        .padding(shown ? 0 : 14)
        .background(Color.surface.opacity(shown ? 0 : 1), in: .rect(cornerRadius: 18))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(Entrance(active: active, animation: .smooth(duration: 0.8), shown: $shown))
    }
}

/// Arriva la pioggia e all’outfit si aggiunge il trench.
private struct WeatherArt: View {
    let active: Bool
    @State private var shown = false

    var body: some View {
        VStack(spacing: 14) {
            Label(shown ? "9°, pioggia" : "18°, sereno", systemImage: shown ? "cloud.rain.fill" : "sun.max.fill")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                .contentTransition(.opacity)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Color.surface, in: .capsule)
            HStack(spacing: 12) {
                if shown { GarmentDrawing(kind: .coat).garmentShadow(radius: 4).transition(.scale(scale: 0.8).combined(with: .opacity)) }
                GarmentDrawing(kind: .sweater).garmentShadow(radius: 4)
                GarmentDrawing(kind: .chinos).garmentShadow(radius: 4)
                GarmentDrawing(kind: .boots).garmentShadow(radius: 4)
            }.frame(height: 112).padding(.horizontal, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(Entrance(active: active, animation: .smooth(duration: 0.7), shown: $shown))
    }
}

/// I capi dentro l’iPhone e il lucchetto che si chiude.
private struct LockArt: View {
    let active: Bool
    @State private var shown = false

    var body: some View {
        VStack(spacing: 8) {
            let pairs: [[SampleGarment.Drawing]] = [[.shirt, .jeans], [.coat, .sneakers]]
            ForEach(pairs.indices, id: \.self) { row in
                HStack(spacing: 8) { ForEach(pairs[row].indices, id: \.self) { GarmentDrawing(kind: pairs[row][$0]).frame(height: 62) } }
            }
        }
        .padding(16)
        .frame(width: 148, height: 196)
        .background(Color.surface, in: .rect(cornerRadius: 26))
        .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(Color.ink.opacity(0.75), lineWidth: 4) }
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: shown ? "lock.fill" : "lock.open.fill")
                .contentTransition(.symbolEffect(.replace))
                .font(.title2).foregroundStyle(Color.onLoden)
                .frame(width: 54, height: 54).background(Color.loden, in: .circle)
                .offset(x: 24, y: 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(Entrance(active: active, animation: .smooth(duration: 0.5), shown: $shown))
    }
}
