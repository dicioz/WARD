import SwiftUI
import SwiftData

/// Editor degli outfit: in alto la figura con l’outfit intero, sotto le fasce da scorrere fino al capo voluto.
/// Serve sia per comporre un outfit nuovo sia per modificarne uno salvato.
struct OutfitBuilder: View {
    /// L’outfit da modificare; se manca se ne compone uno nuovo.
    var outfit: SavedOutfit?
    /// Capi da cui partire per un outfit nuovo, per esempio dalla scheda di un capo: uno per fascia, gli altri restano fuori.
    var starting: [UUID] = []
    @Query(sort: \Garment.created, order: .reverse) private var items: [Garment]
    @Query private var outfits: [SavedOutfit]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    /// Fasce accese: un outfit nuovo parte vuoto e i capi si aggiungono toccandoli.
    @State private var on = Set<OutfitBand>()
    /// Tipo scelto nel filtro di ogni fascia: se manca, "Tutti".
    @State private var filter: [OutfitBand: String] = [:]
    /// Il capo al centro di ogni fascia: se manca, il primo.
    @State private var chosen: [OutfitBand: UUID] = [:]
    /// Capi dell’outfit modificato che non stanno in nessuna fascia (abiti, accessori): restano com’erano.
    @State private var extras: [UUID] = []
    /// La fascia toccata nella figura.
    @State private var focus: OutfitBand?
    /// Capi spostati a mano nella figura.
    @State private var layout: [UUID: FigurePlacement] = [:]
    @State private var arranging = false
    @State private var loaded = false
    @State private var width: CGFloat = 390
    @State private var failure: String?
    @ScaledMetric(relativeTo: .footnote) private var cardSize = 72.0

    /// La composizione lasciata a metà: resta finché l’app è aperta.
    private struct Draft {
        var on: Set<OutfitBand>
        var filter: [OutfitBand: String]
        var chosen: [OutfitBand: UUID]
        var layout: [UUID: FigurePlacement]
    }
    @MainActor private static var draft: Draft?

    var body: some View {
        let bands = grouped
        let pieces = OutfitBand.allCases.compactMap { current($0, in: bands) }
        let kept = items.resolving(extras)
        let empty = placeholders(in: bands)
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                OutfitFigure(items: pieces + kept, placeholders: empty,
                             highlight: focus.map { FigureSlot($0) }, custom: layout) { slot in
                    guard let band = slot.band else { return }
                    focus = band
                    withAnimation(.snappy) { proxy.scrollTo(band, anchor: .top) }
                }
                .padding(12)
                .frame(maxWidth: .infinity)
                .frame(height: min(width * 0.62, 280))
                .background(Color.backdrop, in: .rect(cornerRadius: 18))
                .overlay(alignment: .topTrailing) {
                    if !(pieces + kept).isEmpty {
                        Button { arranging = true } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink)
                                .frame(width: 44, height: 44).contentShape(.circle)
                        }
                        .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle)
                        .padding(8)
                        .accessibilityLabel("Disponi i capi")
                        .accessibilityIdentifier("builder.arrange")
                    }
                }
                .padding(.horizontal, Metrics.margin).padding(.bottom, 10)
                .accessibilityIdentifier("builder.figure")
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(OutfitBand.allCases) { band in strip(band, garments: bands[band] ?? []).id(band) }
                    }.padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(Color.surface)
        .overlay {
            if bands.isEmpty, kept.isEmpty {
                ContentUnavailableView("Nessun capo da abbinare", systemImage: "tshirt",
                                       description: Text("Aggiungi magliette, felpe, pantaloni, giubbotti o scarpe al guardaroba."))
                    .background(Color.surface)
            }
        }
        .navigationTitle(outfit == nil ? "Nuovo outfit" : "Modifica outfit").navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .toolbar {
            if outfit != nil {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
            }
        }
        .safeAreaBar(edge: .bottom) { bottomBar(pieces: pieces, bands: bands) }
        .fullScreenCover(isPresented: $arranging) {
            OutfitCanvas(items: pieces + kept,
                         start: OutfitFigure.layout(of: pieces + kept, placeholders: empty, custom: layout),
                         automatic: OutfitFigure.layout(of: pieces + kept, placeholders: empty)) { layout = $0 }
        }
        .onChange(of: worn(in: bands)) { old, new in follow(old, new) }
        .onAppear(perform: load)
        .onDisappear { keepDraft(pieces.map(\.uuid)) }
        .failureAlert($failure)
    }

    @ViewBuilder private func bottomBar(pieces: [Garment], bands: [OutfitBand: [Garment]]) -> some View {
        Group {
            if let outfit {
                PrimaryAction(title: "Salva modifiche", systemImage: "checkmark") {
                    do {
                        try Archive.updateOutfit(outfit, name: outfit.name, garments: pieces.map(\.uuid) + extras, layout: layout, context: context)
                        dismiss()
                    } catch { failure = "Outfit non salvato" }
                }
                .disabled(pieces.isEmpty && extras.isEmpty)
            } else if pieces.isEmpty, extras.isEmpty {
                Text(bands.isEmpty ? "" : "Tocca un capo per aggiungerlo.").font(.subheadline).foregroundStyle(Color.inkSecondary)
            } else {
                let all = pieces + items.resolving(extras)
                OutfitActions(garments: all.map(\.uuid), suggestedName: WearHistory.suggestedName(all.map(\.title)), layout: layout)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Metrics.margin).padding(.vertical, 8)
    }

    /// Prepara le fasce una volta sola: dall’outfit da modificare, altrimenti dalla bozza lasciata.
    private func load() {
        guard !loaded else { return }
        loaded = true
        if let outfit {
            var bands = Set<OutfitBand>()
            for item in items.resolving(outfit.garments) {
                if let band = OutfitBand.band(name: item.name, category: item.category), chosen[band] == nil {
                    chosen[band] = item.uuid
                    bands.insert(band)
                } else {
                    extras.append(item.uuid)
                }
            }
            on = bands
            layout = outfit.placements
        } else if !starting.isEmpty {
            for item in items.resolving(starting) {
                if let band = OutfitBand.band(name: item.name, category: item.category) {
                    guard chosen[band] == nil else { continue }
                    chosen[band] = item.uuid
                    on.insert(band)
                } else if extras.isEmpty {
                    extras.append(item.uuid)
                }
            }
        } else if let draft = Self.draft {
            on = draft.on
            filter = draft.filter
            chosen = draft.chosen
            layout = draft.layout
        }
    }

    /// Il capo mostrato da ogni fascia accesa.
    private func worn(in bands: [OutfitBand: [Garment]]) -> [OutfitBand: UUID] {
        Dictionary(uniqueKeysWithValues: OutfitBand.allCases.compactMap { band in current(band, in: bands).map { (band, $0.uuid) } })
    }

    /// Cambiando capo in una fascia, il nuovo prende il posto scelto a mano per il vecchio.
    private func follow(_ old: [OutfitBand: UUID], _ new: [OutfitBand: UUID]) {
        for (band, id) in new {
            guard let previous = old[band], previous != id, let spot = layout[previous], layout[id] == nil else { continue }
            layout[id] = spot
            layout[previous] = nil
        }
    }

    /// Uscendo, un outfit nuovo non ancora salvato resta come bozza.
    private func keepDraft(_ garments: [UUID]) {
        // Un outfit partito da un capo non sostituisce la bozza lasciata nel costruttore.
        guard outfit == nil, starting.isEmpty else { return }
        let saved = outfits.contains { WearHistory.sameOutfit($0.garments, garments) }
        Self.draft = saved || garments.isEmpty ? nil : Draft(on: on, filter: filter, chosen: chosen, layout: layout)
    }

    /// I capi del guardaroba divisi per fascia; quelli che non rientrano in nessuna restano fuori.
    private var grouped: [OutfitBand: [Garment]] {
        Dictionary(grouping: items.compactMap { item in
            OutfitBand.band(name: item.name, category: item.category).map { (band: $0, item: item) }
        }, by: { $0.band }).mapValues { $0.map(\.item) }
    }

    /// Posti vuoti tratteggiati nella figura: fasce spente o senza capi.
    private func placeholders(in bands: [OutfitBand: [Garment]]) -> [FigureSlot] {
        let missing = Set(OutfitBand.allCases.filter { current($0, in: bands) == nil })
        var slots = [FigureSlot]()
        if missing.contains(.outer) { slots.append(.outer) }
        // Maglia e strato sopra si sovrappongono: il posto vuoto compare solo se mancano entrambi.
        if missing.contains(.layer), missing.contains(.top), !extras.contains(where: { id in items.first { $0.uuid == id }?.category == "Abiti" }) {
            slots.append(.top)
        }
        if missing.contains(.legs) { slots.append(.legs) }
        if missing.contains(.shoes) { slots.append(.shoes) }
        return slots
    }

    private func visible(_ band: OutfitBand, in garments: [Garment]) -> [Garment] {
        guard let kind = filter[band] else { return garments }
        return garments.filter { band.kind(name: $0.name, category: $0.category) == kind }
    }

    private func current(_ band: OutfitBand, in bands: [OutfitBand: [Garment]]) -> Garment? {
        guard on.contains(band) else { return nil }
        let shown = visible(band, in: bands[band] ?? [])
        return shown.first { $0.uuid == chosen[band] } ?? shown.first
    }

    private func strip(_ band: OutfitBand, garments: [Garment]) -> some View {
        let active = on.contains(band)
        let kinds = OutfitBand.kinds(in: band, of: garments.map { (name: $0.name, category: $0.category) })
        let shown = visible(band, in: garments)
        let center = shown.first { $0.uuid == chosen[band] } ?? shown.first
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text(band.title).font(.headline)
                    .foregroundStyle(active ? Color.ink : Color.inkSecondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if kinds.count > 1 {
                    Menu {
                        Picker("Tipo di capo", selection: kindBinding(band)) {
                            Text("Tutti").tag(String?.none)
                            ForEach(kinds, id: \.self) { Text($0).tag($0) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(filter[band] ?? "Tutti")
                            Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold))
                        }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.loden)
                        .frame(minHeight: 44).contentShape(.rect)
                    }
                    .accessibilityLabel("Tipo di capo per \(band.title.lowercased())")
                    .accessibilityValue(filter[band] ?? "Tutti")
                }
                Toggle(band.title, isOn: onBinding(band)).labelsHidden().tint(Color.loden)
                    .accessibilityLabel("Usa la fascia \(band.title.lowercased())")
            }
            .frame(minHeight: 44)
            .padding(.horizontal, Metrics.margin)
            if shown.isEmpty {
                Text("Nessun capo in questa fascia.").font(.subheadline).foregroundStyle(Color.inkSecondary)
                    .padding(.horizontal, Metrics.margin)
            } else {
                carousel(band, garments: shown)
                if active, let center {
                    Text(center.title).font(.footnote).foregroundStyle(Color.inkSecondary).lineLimit(1)
                        .frame(maxWidth: .infinity).padding(.horizontal, Metrics.margin)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.vertical, 6)
        .background(focus == band ? Color.loden.opacity(0.07) : .clear)
        .animation(.snappy, value: active)
    }

    private func carousel(_ band: OutfitBand, garments: [Garment]) -> some View {
        let active = on.contains(band)
        // Il capo scelto conta solo con la fascia accesa: a fascia spenta il carosello si sfoglia e basta.
        let center = active ? (garments.first { $0.uuid == chosen[band] } ?? garments.first)?.uuid : nil
        return ScrollView(.horizontal) {
            LazyHStack(spacing: 10) {
                ForEach(garments) { item in
                    Button {
                        withAnimation(.snappy) {
                            focus = band
                            if item.uuid == center {
                                on.remove(band)
                            } else {
                                chosen[band] = item.uuid
                                on.insert(band)
                            }
                        }
                    } label: {
                        GarmentPhoto(item: item, inset: 6)
                            .frame(width: cardSize, height: cardSize)
                            .background(Color.backdrop)
                            .clipShape(.rect(cornerRadius: 12))
                            .overlay {
                                if item.uuid == center {
                                    RoundedRectangle(cornerRadius: 12).strokeBorder(Color.loden, lineWidth: 2.5)
                                }
                            }
                    }
                    .buttonStyle(TileButtonStyle())
                    .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                        content.opacity(phase.isIdentity ? 1 : 0.5).scaleEffect(phase.isIdentity ? 1 : 0.86)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(item.uuid == center ? [.isButton, .isSelected] : .isButton)
                    .accessibilityHint(item.uuid == center ? "Tocca per togliere" : "Tocca per aggiungere")
                }
            }.scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned(anchor: .center))
        .scrollPosition(id: positionBinding(band), anchor: .center)
        .contentMargins(.horizontal, max((width - cardSize) / 2, 0), for: .scrollContent)
        .frame(height: cardSize + 4)
        // Cambiando filtro la fascia riparte dal primo capo.
        .id(filter[band] ?? "")
    }

    private func onBinding(_ band: OutfitBand) -> Binding<Bool> {
        Binding(get: { on.contains(band) }, set: { if $0 { on.insert(band) } else { on.remove(band) } })
    }

    private func kindBinding(_ band: OutfitBand) -> Binding<String?> {
        Binding(get: { filter[band] }, set: { filter[band] = $0; chosen[band] = nil })
    }

    private func positionBinding(_ band: OutfitBand) -> Binding<UUID?> {
        Binding(get: { chosen[band] }, set: { if let id = $0 { chosen[band] = id } })
    }
}
