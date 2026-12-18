import SwiftUI
import UIKit

// Neutri da studio fotografico: il colore lo portano i capi.
// Ogni tinta ha le varianti chiaro, scuro e contrasto aumentato richieste dalle linee guida Apple.
extension Color {
    /// Fondo delle schermate.
    static let surface = adaptive(light: 0xFFFFFF, dark: 0x0E0F0E)
    /// Fondale dietro a ogni capo.
    static let backdrop = adaptive(light: 0xECEEED, dark: 0x2A2D2A, lightContrast: 0xE2E5E3, darkContrast: 0x1B1D1B)
    static let ink = adaptive(light: 0x171916, dark: 0xF1F3EF, lightContrast: 0x000000, darkContrast: 0xFFFFFF)
    static let inkSecondary = adaptive(light: 0x5C605A, dark: 0xB0B5AC, lightContrast: 0x3A3D38, darkContrast: 0xD6DAD2)
    /// Unico accento: il verde oliva dell’icona.
    static let loden = adaptive(light: 0x3C4A2C, dark: 0xC3D1A8, lightContrast: 0x27331A, darkContrast: 0xDCE8C4)
    /// Testo e simboli sopra all’accento pieno.
    static let onLoden = adaptive(light: 0xFFFFFF, dark: 0x1A2112)
    /// Segnala ciò che è da completare.
    static let signal = adaptive(light: 0xB84F12, dark: 0xF08A48, lightContrast: 0x9A3F08, darkContrast: 0xFFAB75)

    private static func adaptive(light: UInt32, dark: UInt32, lightContrast: UInt32? = nil, darkContrast: UInt32? = nil) -> Color {
        Color(uiColor: UIColor { traits in
            let high = traits.accessibilityContrast == .high
            let rgb = traits.userInterfaceStyle == .dark ? (high ? darkContrast ?? dark : dark) : (high ? lightContrast ?? light : light)
            return UIColor(red: CGFloat((rgb >> 16) & 0xFF) / 255,
                           green: CGFloat((rgb >> 8) & 0xFF) / 255,
                           blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
        })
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

/// Il logo, unico punto in cui resta il carattere con le grazie.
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
