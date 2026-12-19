import SwiftUI
import SwiftData

/// "Il tuo stile": colori, capi preferiti e capi dimenticati, dal diario. Le regole stanno in StyleStats.
struct StyleView: View {
    @Query(sort: \WearEntry.day, order: .reverse) private var entries: [WearEntry]
    @Query(sort: \Garment.created, order: .reverse) private var items: [Garment]
    @State private var period = StyleStats.Period.month
    @State private var composing = false

    var body: some View {
        let records = StyleStats.records(entries.map(\.record), since: period.start(now: .now))
        let garments = items.byID
        let forgotten = garments.resolving(StyleStats.forgotten(items.map { (id: $0.uuid, created: $0.created) },
                                                                 records: entries.map(\.record), now: .now))
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                Picker("Periodo", selection: $period) {
                    ForEach(StyleStats.Period.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("style.period")
                colors(records, garments: garments)
                favorites(records, garments: garments)
                forgottenSection(forgotten)
            }
            .padding(.horizontal, Metrics.margin).padding(.vertical, 12)
        }
        .background(Color.surface)
        .navigationTitle("Il tuo stile")
        .navigationBarTitleDisplayMode(.large)
        .navigationDestination(isPresented: $composing) { OutfitBuilder(starting: forgotten.map(\.uuid)) }
    }

    private func colors(_ records: [WearRecord], garments: [UUID: Garment]) -> some View {
        let shares = StyleStats.colorShares(records, colors: garments.mapValues(\.color))
        return VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Colori che indossi")
            if shares.isEmpty {
                empty
            } else {
                GeometryReader { space in
                    HStack(spacing: 2) {
                        ForEach(shares, id: \.name) { share in
                            swatch(share.name).frame(width: max(space.size.width * share.share - 2, 2))
                        }
                    }
                }
                .frame(height: 28)
                .clipShape(.capsule)
                .overlay { Capsule().strokeBorder(Color.ink.opacity(0.08)) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(shares.prefix(4).map { "\($0.name) \(percent($0.share))" }.joined(separator: ", "))
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 10) {
                    ForEach(shares.prefix(4), id: \.name) { share in
                        HStack(spacing: 8) {
                            swatch(share.name).frame(width: 14, height: 14).clipShape(.circle)
                                .overlay { Circle().strokeBorder(Color.ink.opacity(0.12)) }
                            Text(share.name).foregroundStyle(Color.ink)
                            Text(percent(share.share)).foregroundStyle(Color.inkSecondary)
                        }.font(.subheadline)
                    }
                }.accessibilityHidden(true)
            }
        }
    }

    private func favorites(_ records: [WearRecord], garments: [UUID: Garment]) -> some View {
        let top = StyleStats.mostWorn(records).compactMap { entry in garments[entry.id].map { (item: $0, days: entry.days) } }
        let most = top.first?.days ?? 1
        return VStack(alignment: .leading, spacing: 14) {
            SectionTitle("I più indossati")
            if top.isEmpty { empty }
            ForEach(top, id: \.item.uuid) { entry in
                NavigationLink { Detail(item: entry.item) } label: {
                    HStack(spacing: 14) {
                        GarmentThumb(item: entry.item, width: 52, height: 62)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.item.title).font(.serif(size: 17)).foregroundStyle(Color.ink).lineLimit(1)
                            GeometryReader { space in
                                Capsule().fill(Color.backdrop)
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(Color.loden).frame(width: max(space.size.width * Double(entry.days) / Double(most), 6))
                                    }
                            }.frame(height: 6)
                        }
                        Text(String(entry.days)).font(.serif(.title3)).foregroundStyle(Color.ink).monospacedDigit()
                            .frame(minWidth: 28, alignment: .trailing)
                    }.contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(entry.item.title), indossato \(entry.days.timesLabel)")
                .accessibilityAddTraits(.isButton)
            }
        }
    }

    private func forgottenSection(_ forgotten: [Garment]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Dimenticati da più di 30 giorni")
            if forgotten.isEmpty {
                Text("Nessuno: tutti i tuoi capi sono usciti di recente.").font(.subheadline).foregroundStyle(Color.inkSecondary)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(forgotten.prefix(12)) { item in
                            NavigationLink { Detail(item: item) } label: { GarmentThumb(item: item, width: 76, height: 92) }
                                .buttonStyle(TileButtonStyle())
                                .accessibilityLabel(item.title)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                Button { composing = true } label: {
                    Label("Componi un outfit con questi", systemImage: "arrow.right")
                        .labelStyle(TrailingIcon())
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.loden)
                        .frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("style.compose")
            }
        }
    }

    private var empty: some View {
        Text("Segna nel diario cosa indossi: qui vedrai i numeri del periodo.").font(.subheadline).foregroundStyle(Color.inkSecondary)
    }

    private func swatch(_ name: String) -> Color {
        let rgb = StyleStats.swatches[name] ?? 0xA8A29A
        return Color(red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }

    private func percent(_ share: Double) -> String { share.formatted(.percent.precision(.fractionLength(0))) }
}

/// Testo seguito dall’icona, come nei collegamenti "vai avanti".
private struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) { configuration.title; configuration.icon }
    }
}
