import SwiftUI
import UIKit

// Carta calda e inchiostro: il colore lo portano i capi.
// Ogni tinta ha le varianti chiaro, scuro e contrasto aumentato richieste dalle linee guida Apple.
extension Color {
    /// Fondo delle schermate.
    static let surface = Color(uiColor: Palette.surface)
    /// Fondale dietro a ogni capo.
    static let backdrop = Color(uiColor: Palette.backdrop)
    static let ink = Color(uiColor: Palette.ink)
    static let inkSecondary = Color(uiColor: Palette.inkSecondary)
    /// Unico accento: il verde oliva dell’icona.
    static let loden = Color(uiColor: Palette.loden)
    /// Testo e simboli sopra all’accento pieno.
    static let onLoden = Color(uiColor: Palette.onLoden)
    /// Segnala ciò che è da completare.
    static let signal = Color(uiColor: Palette.signal)
    /// Segmento attivo dei controlli segmentati, sopra al fondale.
    static let segmentActive = Color(uiColor: Palette.segmentActive)
    /// Velo che scalda il vetro di barre e pulsanti tondi.
    static let paper = Color(uiColor: Palette.surface).opacity(0.35)
}

/// Le stesse tinte per le parti UIKit.
enum Palette {
    static let surface = adaptive(light: 0xF4EFE7, dark: 0x14120F)
    static let backdrop = adaptive(light: 0xE8E1D5, dark: 0x2A2722, lightContrast: 0xDDD4C5, darkContrast: 0x1E1B17)
    static let ink = adaptive(light: 0x1F1C17, dark: 0xF3EEE6, lightContrast: 0x000000, darkContrast: 0xFFFFFF)
    static let inkSecondary = adaptive(light: 0x6E665B, dark: 0xB5AC9F, lightContrast: 0x4E473E, darkContrast: 0xDAD2C6)
    static let loden = adaptive(light: 0x3C4A2C, dark: 0xC3D1A8, lightContrast: 0x27331A, darkContrast: 0xDCE8C4)
    static let onLoden = adaptive(light: 0xFFFFFF, dark: 0x1A2112)
    static let signal = adaptive(light: 0xB84F12, dark: 0xF08A48, lightContrast: 0x9A3F08, darkContrast: 0xFFAB75)
    static let segmentActive = adaptive(light: 0xFBF8F3, dark: 0x45403A)

    private static func adaptive(light: UInt32, dark: UInt32, lightContrast: UInt32? = nil, darkContrast: UInt32? = nil) -> UIColor {
        UIColor { traits in
            let high = traits.accessibilityContrast == .high
            let rgb = traits.userInterfaceStyle == .dark ? (high ? darkContrast ?? dark : dark) : (high ? lightContrast ?? light : light)
            return UIColor(red: CGFloat((rgb >> 16) & 0xFF) / 255,
                           green: CGFloat((rgb >> 8) & 0xFF) / 255,
                           blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
        }
    }
}

extension Font {
    /// Il carattere con le grazie di sistema (New York): titoli, nomi dei capi e degli outfit, numeri grandi.
    static func serif(_ style: Font.TextStyle) -> Font { .system(style, design: .serif, weight: .semibold) }
    static func serif(size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .system(size: UIFontMetrics(forTextStyle: style.uiKit).scaledValue(for: size), weight: .semibold, design: .serif)
    }
}

private extension Font.TextStyle {
    var uiKit: UIFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }
}

extension Glass {
    /// Vetro caldo, non bianco freddo, per i pulsanti tondi sopra al contenuto.
    static var paper: Glass { .regular.tint(.paper) }
}

/// Aspetto delle parti UIKit che SwiftUI non espone: titoli delle barre in serif e controlli segmentati color carta.
enum PaperAppearance {
    @MainActor static func apply() {
        func serif(_ style: UIFont.TextStyle, size: CGFloat) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: .semibold)
            let font = base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? base
            return UIFontMetrics(forTextStyle: style).scaledFont(for: font)
        }
        let bar = UINavigationBar.appearance()
        bar.largeTitleTextAttributes = [.font: serif(.largeTitle, size: 34), .foregroundColor: Palette.ink]
        bar.titleTextAttributes = [.font: serif(.headline, size: 17), .foregroundColor: Palette.ink]
        let segments = UISegmentedControl.appearance()
        segments.selectedSegmentTintColor = Palette.segmentActive
        segments.backgroundColor = Palette.backdrop
        segments.setTitleTextAttributes([.foregroundColor: Palette.ink], for: .selected)
        segments.setTitleTextAttributes([.foregroundColor: Palette.inkSecondary], for: .normal)
    }
}

/// Filtro a capsula: pieno verde quando è scelto, sul fondale altrimenti.
struct FilterChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? Color.onLoden : Color.ink)
                .padding(.horizontal, 16).frame(minHeight: 36)
                .background(selected ? Color.loden : Color.backdrop, in: .capsule)
                .frame(minHeight: 44).contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Icona tonda in vetro della testata, uguale in Guardaroba, Outfit e Consigli.
struct HeaderIcon: View {
    let systemImage: String
    var tinted = false

    var body: some View {
        Image(systemName: systemImage).font(.system(size: 19, weight: .medium))
            .foregroundStyle(tinted ? Color.onLoden : Color.ink)
            .frame(width: 46, height: 46).contentShape(.circle)
            .glassEffect(tinted ? .regular.tint(.loden).interactive() : .paper.interactive(), in: .circle)
    }
}

/// Titolo grande delle pagine principali, in serif.
struct PageTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.serif(.largeTitle)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
    }
}

/// Titolo di sezione in serif.
struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.serif(.title3)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
    }
}

enum Metrics {
    /// Margine laterale dei testi. Le foto arrivano ai bordi.
    static let margin: CGFloat = 20
    /// Spazio tra le foto della griglia, e tra queste e i bordi dello schermo.
    static let gridGap: CGFloat = 8
}

/// Etichetta delle funzioni ancora in prova.
struct BetaBadge: View {
    var body: some View {
        Text("Beta").font(.caption.weight(.semibold)).foregroundStyle(Color.ink)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Color.backdrop, in: .capsule)
    }
}

/// Etichetta Beta con l’avviso di controllare i risultati.
struct BetaNote: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            BetaBadge()
            Text(text).font(.footnote).foregroundStyle(Color.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }
}

/// Il logo, in Didot come l’icona.
struct Wordmark: View {
    var body: some View {
        Text("WARD.").font(.custom("Didot-Bold", size: 40, relativeTo: .largeTitle)).foregroundStyle(Color.loden)
    }
}

struct Notice: View {
    let text: Text

    var body: some View {
        Label {
            text.font(.subheadline).foregroundStyle(Color.ink)
        } icon: {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color.signal).accessibilityHidden(true)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Azione principale di una schermata: una sola, in basso, in Liquid Glass tinto.
struct PrimaryAction: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .foregroundStyle(Color.onLoden)
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    }
}

/// Barra in fondo alle schede: segna l’uso di oggi, poi ne mostra la conferma.
struct WearBar: View {
    let wornToday: Bool
    let action: () -> Void

    var body: some View {
        Group {
            if wornToday {
                Label("Indossato oggi", systemImage: "checkmark.circle.fill")
                    .font(.headline).foregroundStyle(Color.loden)
                    .padding(.horizontal, 22).frame(minHeight: 50)
                    .glassEffect(.regular, in: .capsule)
            } else {
                PrimaryAction(title: "Lo indosso oggi", systemImage: "checkmark", action: action)
            }
        }
        .accessibilityIdentifier("outfit.wear")
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Metrics.margin).padding(.vertical, 8)
        .sensoryFeedback(.success, trigger: wornToday) { _, worn in worn }
    }
}

/// Riga etichetta e valore delle schede.
struct FactRow: View {
    let label: String
    let value: String

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(label).foregroundStyle(Color.inkSecondary)
                    Spacer(minLength: 16)
                    Text(value).foregroundStyle(Color.ink).lineLimit(1)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.subheadline).foregroundStyle(Color.inkSecondary)
                    Text(value).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.vertical, 13)
            Divider()
        }.accessibilityElement(children: .combine)
    }
}

/// Pressione appena accennata per le aree fotografiche.
struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.65 : 1).contentShape(.rect)
    }
}

/// La foto in testa arriva sotto la barra: l’effetto di bordo compare solo quando ci scorre sotto il testo.
private struct HeroScroll: ViewModifier {
    @State private var pastHero = false

    func body(content: Content) -> some View {
        content
            .ignoresSafeArea(edges: .top)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .scrollEdgeEffectHidden(!pastHero, for: .top)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 260 } action: { _, value in pastHero = value }
    }
}

extension View {
    /// Ombra leggera sotto a un capo ritagliato, uguale in tutta l’app.
    func garmentShadow(_ visible: Bool = true, radius: CGFloat = 6) -> some View {
        shadow(color: .black.opacity(visible ? 0.16 : 0), radius: radius, y: radius * 0.7)
    }

    func heroScroll() -> some View { modifier(HeroScroll()) }

    /// Messaggio di errore con il solo pulsante OK.
    func failureAlert(_ message: Binding<String?>) -> some View {
        alert(message.wrappedValue ?? "", isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK") {}
        }
    }
}
