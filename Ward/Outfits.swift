import SwiftUI
import SwiftData

// MARK: - Elementi condivisi

extension Array where Element == Garment {
    func resolving(_ ids: [UUID]) -> [Garment] { ids.isEmpty ? [] : byID.resolving(ids) }

    /// Da preparare una volta sola quando si cercano molti capi di seguito, come nel calendario.
    var byID: [UUID: Garment] { Dictionary(map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first }) }

    /// Dal capo più grande all’accessorio: è l’ordine in cui si compone l’outfit.
    var composed: [Garment] {
        let order = ["Capispalla", "Abiti", "Maglieria", "Camicie", "Magliette", "Pantaloni", "Gonne", "Scarpe", "Accessori"]
        return enumerated().sorted { a, b in
            let first = order.firstIndex(of: a.element.category) ?? order.count
            let second = order.firstIndex(of: b.element.category) ?? order.count
            return first == second ? a.offset < b.offset : first < second
        }.map(\.element)
    }
}

extension Dictionary where Key == UUID, Value == Garment {
    func resolving(_ ids: [UUID]) -> [Garment] { ids.compactMap { self[$0] } }
}

extension Int {
    var timesLabel: String { self == 1 ? "1 volta" : "\(self) volte" }
}

/// Dove sta un capo nella figura a manichino: dall’esterno verso l’interno, poi in basso.
enum FigureSlot: Int, Hashable, Comparable {
    case outer, top, layer, dress, legs, shoes, extra

    static func < (a: FigureSlot, b: FigureSlot) -> Bool { a.rawValue < b.rawValue }

    /// Larghezza sulla altezza della figura.
    static let aspect: CGFloat = 0.8

    init(_ band: OutfitBand) {
        switch band {
        case .outer: self = .outer
        case .layer: self = .layer
        case .top: self = .top
        case .legs: self = .legs
        case .shoes: self = .shoes
        }
    }

    init(_ item: Garment) {
        if let band = OutfitBand.band(name: item.name, category: item.category) { self.init(band) }
        else { self = item.category == "Abiti" ? .dress : .extra }
    }

    var band: OutfitBand? {
        switch self {
        case .outer: .outer
        case .layer: .layer
        case .top, .dress: .top
        case .legs: .legs
        case .shoes: .shoes
        case .extra: nil
        }
    }

    var title: String { self == .dress ? "Abito" : band?.title ?? "Altro" }

    /// Il riquadro del posto, in frazioni della figura: cambia secondo quali altri posti sono occupati.
    func frame(with used: Set<FigureSlot>) -> CGRect {
        let outer = used.contains(.outer)
        switch self {
        case .outer: return CGRect(x: 0.02, y: 0.05, width: 0.54, height: 0.56)
        case .layer:
            if outer { return CGRect(x: 0.40, y: 0.06, width: 0.48, height: 0.44) }
            return used.contains(.top) ? CGRect(x: 0.14, y: 0.07, width: 0.52, height: 0.44)
                                       : CGRect(x: 0.22, y: 0.05, width: 0.56, height: 0.44)
        case .top:
            if used.contains(.layer) { return CGRect(x: 0.52, y: 0.04, width: 0.44, height: 0.40) }
            return outer ? CGRect(x: 0.40, y: 0.06, width: 0.48, height: 0.44)
                         : CGRect(x: 0.22, y: 0.05, width: 0.56, height: 0.44)
        case .dress:
            return outer ? CGRect(x: 0.36, y: 0.06, width: 0.56, height: 0.76) : CGRect(x: 0.20, y: 0.05, width: 0.60, height: 0.78)
        case .legs: return CGRect(x: outer ? 0.38 : 0.30, y: 0.43, width: 0.40, height: 0.46)
        case .shoes: return CGRect(x: 0.54, y: 0.80, width: 0.40, height: 0.16)
        case .extra: return CGRect(x: 0.04, y: 0.76, width: 0.30, height: 0.20)
        }
    }

    /// Ordine di sovrapposizione: le gambe coprono l’orlo della maglia, le scarpe l’orlo dei pantaloni.
    var layer: Double {
        switch self {
        case .outer: 0
        case .top: 1
        case .layer, .dress: 2
        case .legs: 3
        case .shoes: 4
        case .extra: 5
        }
    }
}

extension FigurePlacement {
    /// La posizione di partenza di un capo lasciato nel suo posto automatico.
    init(slot frame: CGRect, z: Double) {
        x = frame.midX
        y = frame.midY
        width = frame.width
        ratio = frame.width > 0 ? frame.height / (frame.width * FigureSlot.aspect) : 1
        rotation = 0
        self.z = z
    }
}

/// L’outfit composto come una persona vestita: ogni capo al suo posto, sullo stesso fondale.
struct OutfitFigure: View {
    let items: [Garment]
    /// Posti vuoti da mostrare tratteggiati, per esempio le fasce spente del costruttore.
    var placeholders: [FigureSlot] = []
    var highlight: FigureSlot?
    /// Se attivo, ogni capo apre la propria scheda.
    var linked = false
    /// Capi spostati a mano: stanno dove li ha messi l’utente invece che nel loro posto.
    var custom: [UUID: FigurePlacement] = [:]
    /// Se c’è, toccare un capo o un posto vuoto lo sceglie.
    var select: ((FigureSlot) -> Void)?

    /// Un capo per posto, nell’ordine in cui arrivano; gli altri restano fuori dalla figura.
    struct Placement: Identifiable {
        let slot: FigureSlot
        let item: Garment
        var id: UUID { item.uuid }
    }

    static func arrange(_ items: [Garment]) -> [Placement] {
        var taken = Set<FigureSlot>()
        return items.compactMap { item in
            let slot = FigureSlot(item)
            return taken.insert(slot).inserted ? Placement(slot: slot, item: item) : nil
        }
    }

    /// La posizione di ogni capo come appare ora: quella scelta a mano se c’è, altrimenti il posto automatico.
    /// I capi senza posto (due nello stesso) partono in basso a sinistra, un po’ sfalsati, per poterli spostare.
    static func layout(of items: [Garment], placeholders: [FigureSlot] = [], custom: [UUID: FigurePlacement] = [:]) -> [UUID: FigurePlacement] {
        let placed = arrange(items)
        let used = Set(placed.map(\.slot)).union(placeholders)
        var result: [UUID: FigurePlacement] = [:]
        for entry in placed { result[entry.id] = FigurePlacement(slot: entry.slot.frame(with: used), z: entry.slot.layer) }
        var spare = 0.0
        for item in items where result[item.uuid] == nil {
            var start = FigurePlacement(slot: FigureSlot.extra.frame(with: used), z: FigureSlot.extra.layer + 1 + spare)
            start.x += 0.05 * spare
            start.y -= 0.05 * spare
            result[item.uuid] = start
            spare += 1
        }
        for (id, placement) in custom where result[id] != nil { result[id] = placement }
        return result
    }

    var body: some View {
        let all = Self.arrange(items)
        let moved = items.filter { custom[$0.uuid] != nil }
        let placed = all.filter { custom[$0.id] == nil }
        let empty = placeholders.filter { slot in !all.contains { $0.slot == slot } }
        let used = Set(all.map(\.slot)).union(empty)
        let left = items.count - placed.count - moved.count
        // Il contorno va sul capo spostato, se il posto evidenziato è il suo.
        let movedHighlight = moved.first { FigureSlot($0) == highlight }?.uuid
        Color.clear
            .aspectRatio(FigureSlot.aspect, contentMode: .fit)
            .overlay {
                GeometryReader { space in
                    let size = space.size
                    ZStack {
                        if items.isEmpty, empty.isEmpty {
                            Image(systemName: "hanger").font(.largeTitle).foregroundStyle(Color.inkSecondary)
                                .accessibilityHidden(true)
                        }
                        ForEach(empty, id: \.self) { slot in
                            place(blank(slot), slot.frame(with: used), in: size).zIndex(slot.layer)
                        }
                        ForEach(placed) { entry in
                            place(piece(entry.item, slot: entry.slot), entry.slot.frame(with: used), in: size).zIndex(entry.slot.layer)
                        }
                        ForEach(moved) { item in
                            if let spot = custom[item.uuid] {
                                let box = spot.size(in: size)
                                piece(item, slot: FigureSlot(item))
                                    .frame(width: box.width, height: box.height)
                                    .overlay {
                                        if item.uuid == movedHighlight {
                                            RoundedRectangle(cornerRadius: 12).strokeBorder(Color.loden, lineWidth: 2.5)
                                                .padding(-4).allowsHitTesting(false).accessibilityHidden(true)
                                        }
                                    }
                                    .rotationEffect(.degrees(spot.rotation))
                                    .position(x: spot.x * size.width, y: spot.y * size.height)
                                    .zIndex(spot.z)
                            }
                        }
                        if let highlight, movedHighlight == nil, used.contains(highlight), placed.contains(where: { $0.slot == highlight }) || empty.contains(highlight) {
                            place(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.loden, lineWidth: 2.5),
                                  highlight.frame(with: used).insetBy(dx: -0.01, dy: -0.01), in: size)
                                .zIndex(100).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }.frame(width: size.width, height: size.height)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if left > 0 {
                    Text("+\(left)").font(.subheadline.weight(.semibold)).foregroundStyle(Color.inkSecondary)
                        .padding(4).accessibilityLabel("e altri \(left) capi")
                }
            }
            .accessibilityElement(children: linked || select != nil ? .contain : .ignore)
            .accessibilityLabel(items.map(\.title).joined(separator: ", "))
    }

    private func place(_ content: some View, _ unit: CGRect, in size: CGSize) -> some View {
        content
            .frame(width: unit.width * size.width, height: unit.height * size.height)
            .position(x: unit.midX * size.width, y: unit.midY * size.height)
    }

    @ViewBuilder private func piece(_ item: Garment, slot: FigureSlot) -> some View {
        if linked {
            NavigationLink { Detail(item: item) } label: { FigurePhoto(item: item) }
                .buttonStyle(TileButtonStyle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(.isButton)
        } else if let select {
            Button { select(slot) } label: { FigurePhoto(item: item) }
                .buttonStyle(TileButtonStyle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(slot.title): \(item.title)")
                .accessibilityAddTraits(slot == highlight ? [.isButton, .isSelected] : .isButton)
        } else { FigurePhoto(item: item) }
    }

    private func blank(_ slot: FigureSlot) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14)
        let label = VStack(spacing: 4) {
            Image(systemName: "plus").font(.body.weight(.semibold))
            Text(slot.title).font(.caption.weight(.semibold)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
        }
        .foregroundStyle(Color.inkSecondary).padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.surface.opacity(0.35), in: shape)
        .overlay { shape.strokeBorder(Color.inkSecondary.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])) }
        return Group {
            if let select {
                Button { select(slot) } label: { label.contentShape(shape) }
                    .buttonStyle(TileButtonStyle())
                    .accessibilityLabel("Aggiungi \(slot.title.lowercased())")
            } else { label.accessibilityHidden(true) }
        }
    }
}

/// La foto di un capo nella figura: il ritaglio con l’ombra, altrimenti la foto arrotondata.
struct FigurePhoto: View {
    let item: Garment
    var thumbnail = true

    var body: some View {
        if item.hasPhoto {
            StoredPhoto(path: item.cover, thumbnail: thumbnail, fill: !item.showsCutout)
                .clipShape(.rect(cornerRadius: item.showsCutout ? 0 : 10))
                .garmentShadow(item.showsCutout, radius: 5)
        } else {
            Image(systemName: "hanger").font(.title2).foregroundStyle(Color.inkSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.surface.opacity(0.6), in: .rect(cornerRadius: 10))
        }
    }
}

/// La figura su un fondale largo quanto lo schermo, per diario, consigli e scheda dell’outfit.
struct OutfitCollage: View {
    let items: [Garment]
    var linked = false
    var height: CGFloat = 340
    var custom: [UUID: FigurePlacement] = [:]

    var body: some View {
        OutfitFigure(items: items, linked: linked, custom: custom)
            .frame(maxHeight: height)
            .padding(.horizontal, 24).padding(.vertical, 16)
            .frame(maxWidth: .infinity)
            .background(Color.backdrop)
    }
}

/// Pulsanti "Salva outfit" e "Lo indosso oggi" per un insieme di capi.
struct OutfitActions: View {
    let garments: [UUID]
    let suggestedName: String
    var layout: [UUID: FigurePlacement] = [:]
    @Query private var outfits: [SavedOutfit]
    @Query private var entries: [WearEntry]
    @Environment(\.modelContext) private var context
    @State private var naming = false
    @State private var name = ""
    @State private var failure: String?

    private var saved: SavedOutfit? { outfits.first { WearHistory.sameOutfit($0.garments, garments) } }
    private var wornToday: Bool { WearHistory.covers(garments, on: .now, in: entries.map(\.record)) }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { buttons }
            VStack(alignment: .leading, spacing: 10) { buttons }
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .font(.subheadline.weight(.semibold))
        .sensoryFeedback(.success, trigger: wornToday) { _, worn in worn }
        .alert("Nome dell’outfit", isPresented: $naming) {
            TextField("Nome", text: $name)
            Button("Annulla", role: .cancel) {}
            Button("Salva") {
                do { try Archive.saveOutfit(name: name, garments: garments, layout: layout, context: context) }
                catch { failure = "Outfit non salvato" }
            }
        }
        .failureAlert($failure)
    }

    @ViewBuilder private var buttons: some View {
        Button(wornToday ? "Indossato oggi" : "Lo indosso oggi", systemImage: "checkmark") {
            do { try Archive.logWear(garments: garments, outfit: saved?.uuid, context: context) }
            catch { failure = "Utilizzo non salvato" }
        }.disabled(wornToday)
            .accessibilityIdentifier("outfit.wear")
        Button(saved == nil ? "Salva" : "Salvato", systemImage: saved == nil ? "bookmark" : "bookmark.fill") {
            name = suggestedName
            naming = true
        }.disabled(saved != nil)
            .accessibilityLabel(saved == nil ? "Salva outfit" : "Outfit salvato")
            .accessibilityIdentifier("outfit.save")
    }
}

// MARK: - Outfit salvati

struct SavedOutfitsView: View {
    /// Filtri a capsula, calcolati dal diario: nessun dato nuovo sugli outfit.
    private enum Filter: String, CaseIterable {
        case all = "Tutti", recent = "Indossati di recente", favorites = "I più indossati", never = "Mai indossati"
    }

    let add: () -> Void
    @Query(sort: \SavedOutfit.created, order: .reverse) private var outfits: [SavedOutfit]
    @Query(sort: \Garment.created, order: .reverse) private var items: [Garment]
    @Query private var entries: [WearEntry]
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var type
    @State private var composing = false
    @State private var filter = Filter.all
    @State private var newestFirst = true
    @State private var search = ""
    @FocusState private var searching: Bool
    @State private var failure: String?
    @Namespace private var zoom

    private var columns: [GridItem] {
        // Con il testo molto grande ogni outfit prende tutta la larghezza, come i capi.
        type.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.adaptive(minimum: 145), spacing: 12, alignment: .top)]
    }

    /// Gli outfit da mostrare con il filtro, la ricerca e l’ordine scelti.
    private func shown(_ records: [WearRecord]) -> [SavedOutfit] {
        let month = Calendar.current.date(byAdding: .day, value: -30, to: Calendar.current.startOfDay(for: .now)) ?? .now
        let counts = Dictionary(uniqueKeysWithValues: outfits.map { ($0.uuid, WearHistory.count(outfit: $0.uuid, in: records)) })
        var result = outfits.filter { search.trimmed.isEmpty || $0.name.localizedStandardContains(search.trimmed) }
        switch filter {
        case .all: break
        case .recent: result = result.filter { id in records.contains { $0.outfit == id.uuid && $0.day >= month } }
        case .favorites: result = result.filter { (counts[$0.uuid] ?? 0) > 0 }.sorted { (counts[$0.uuid] ?? 0) > (counts[$1.uuid] ?? 0) }
        case .never: result = result.filter { (counts[$0.uuid] ?? 0) == 0 }
        }
        return newestFirst || filter == .favorites ? result : result.reversed()
    }

    var body: some View {
        ScrollView {
            if !outfits.isEmpty { content }
            else { empty }
        }
        .background(Color.surface)
        .scrollDismissesKeyboard(.immediately)
        .safeAreaBar(edge: .top, spacing: 0) { header }
        // Il titolo serve solo al pulsante Indietro delle schede: la testata è quella del Guardaroba.
        .navigationTitle("Outfit")
        .toolbarVisibility(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $composing) { OutfitBuilder() }
        .failureAlert($failure)
    }

    private var header: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                if outfits.isEmpty { Spacer() } else {
                    searchField
                    Menu {
                        Picker("Ordine", selection: $newestFirst) {
                            Text("Più recenti").tag(true)
                            Text("Meno recenti").tag(false)
                        }
                    } label: { HeaderIcon(systemImage: "line.3.horizontal.decrease") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Ordine")
                }
                Button { composing = true } label: { HeaderIcon(systemImage: "plus", tinted: true) }
                    .buttonStyle(.plain)
                    .disabled(items.isEmpty)
                    .accessibilityLabel("Componi un outfit")
                    .accessibilityIdentifier("outfits.builder")
            }
        }
        .padding(.horizontal, Metrics.gridGap * 2).padding(.vertical, 6)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.inkSecondary).accessibilityHidden(true)
            TextField("Cerca tra gli outfit", text: $search)
                .focused($searching).submitLabel(.search).autocorrectionDisabled()
                .accessibilityIdentifier("outfits.search")
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.inkSecondary)
                        .frame(width: 30, height: 44).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel("Cancella la ricerca")
            }
        }
        .padding(.leading, 16).padding(.trailing, search.isEmpty ? 16 : 8)
        .frame(minHeight: 46)
        .contentShape(.capsule)
        .onTapGesture { searching = true }
        .glassEffect(.paper.interactive(), in: .capsule)
    }

    private var content: some View {
        let records = entries.map(\.record)
        let garments = items.byID
        let visible = shown(records)
        return VStack(alignment: .leading, spacing: 0) {
            PageTitle("Outfit").padding(.horizontal, Metrics.margin).padding(.top, 6)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(Filter.allCases, id: \.self) { value in
                        FilterChip(title: value.rawValue, selected: filter == value) { withAnimation(.snappy) { filter = value } }
                    }
                }.padding(.horizontal, Metrics.margin)
            }
            .scrollIndicators(.hidden)
            .padding(.top, 10)
            if visible.isEmpty {
                ContentUnavailableView {
                    Label("Nessun outfit trovato", systemImage: "tshirt")
                } actions: { Button("Mostra tutti") { filter = .all; search = "" } }
                    .padding(.top, 60)
            } else {
                LazyVGrid(columns: columns, spacing: 22) {
                    ForEach(visible) { outfit in
                        NavigationLink {
                            SavedOutfitDetail(outfit: outfit).navigationTransition(.zoom(sourceID: outfit.uuid, in: zoom))
                        } label: {
                            OutfitCard(name: outfit.name, pieces: garments.resolving(outfit.garments),
                                       worn: WearHistory.count(outfit: outfit.uuid, in: records), custom: outfit.placements)
                        }
                        .buttonStyle(TileButtonStyle())
                        .matchedTransitionSource(id: outfit.uuid, in: zoom)
                        .contextMenu {
                            Button("Elimina outfit", systemImage: "trash", role: .destructive) {
                                do { try Archive.deleteOutfit(outfit, context: context) } catch { failure = "Eliminazione non riuscita" }
                            }
                        }
                    }
                }
                .padding(.horizontal, Metrics.margin - 4)
                .padding(.top, 10).padding(.bottom, 20)
            }
        }
    }

    /// Nessun outfit: due righe e il + in alto, niente pulsanti grandi.
    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageTitle("Outfit").padding(.top, 6)
            Text(items.isEmpty
                 ? "Aggiungi qualche capo al guardaroba, poi abbinali qui."
                 : "Ancora nessun outfit salvato. Tocca + per comporne uno, oppure salva una proposta in Consigli.")
                .foregroundStyle(Color.inkSecondary)
            if items.isEmpty {
                Button("Aggiungi un capo", action: add).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Metrics.margin)
    }
}

/// Scheda arrotondata di un outfit salvato, gemella di quella dei capi.
struct OutfitCard: View {
    let name: String
    let pieces: [Garment]
    let worn: Int
    var custom: [UUID: FigurePlacement] = [:]
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(type.isAccessibilitySize ? 1 : 0.78, contentMode: .fit)
                .overlay { OutfitFigure(items: pieces, custom: custom).padding(14) }
                .background(Color.backdrop)
                .clipShape(.rect(cornerRadius: 24))
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.serif(size: 17)).foregroundStyle(Color.ink)
                Text(worn == 0 ? "Mai indossato" : "Indossato \(worn.timesLabel)")
                    .font(.system(size: 13)).foregroundStyle(Color.inkSecondary)
            }
            .lineLimit(type.isAccessibilitySize ? nil : 1)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 4)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Scheda tratteggiata per comporre un outfit nuovo, accanto alle schede degli outfit.
struct NewOutfitCard: View {
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(type.isAccessibilitySize ? 1 : 0.78, contentMode: .fit)
                .overlay {
                    VStack(spacing: 8) {
                        Image(systemName: "plus").font(.title2.weight(.semibold))
                        Text("Nuovo").font(.subheadline.weight(.semibold))
                    }.foregroundStyle(Color.loden)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 24)
                        .strokeBorder(Color.inkSecondary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [7, 6]))
                }
            Text("Componi un outfit").font(.system(size: 13)).foregroundStyle(Color.inkSecondary).padding(.horizontal, 4)
        }
    }
}

struct SavedOutfitDetail: View {
    let outfit: SavedOutfit
    @Query(sort: \Garment.created, order: .reverse) private var items: [Garment]
    @Query(sort: \WearEntry.day, order: .reverse) private var entries: [WearEntry]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var confirm = false
    @State private var failure: String?

    var body: some View {
        Group {
            if outfit.modelContext != nil, !outfit.isDeleted { content } else { Color.surface }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
    }

    private var content: some View {
        let pieces = items.resolving(outfit.garments)
        let days = WearHistory.uniqueDays(entries.filter { $0.outfit == outfit.uuid }.map(\.day))
        let wornToday = WearHistory.covers(outfit.garments, on: .now, in: entries.map(\.record))
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                OutfitCollage(items: pieces, height: 420, custom: outfit.placements).padding(.top, 96).background(Color.backdrop)
                VStack(alignment: .leading, spacing: 0) {
                    Text(outfit.name).font(.serif(.title)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                    Text(days.isEmpty ? "Mai indossato" : "Indossato \(days.count.timesLabel)")
                        .foregroundStyle(Color.inkSecondary).padding(.top, 3)
                    VStack(spacing: 0) {
                        ForEach(pieces) { item in
                            NavigationLink { Detail(item: item) } label: { GarmentRow(item: item).padding(.vertical, 10) }
                                .buttonStyle(.plain)
                            Divider()
                        }
                    }.padding(.top, 14)
                    if !days.isEmpty {
                        SectionTitle("Quando l’hai indossato").padding(.top, 30).padding(.bottom, 10)
                        ForEach(days, id: \.self) { day in
                            Text(day, format: .dateTime.weekday(.wide).day().month(.wide).year())
                                .foregroundStyle(Color.ink).padding(.vertical, 5)
                        }
                    }
                }.padding(.horizontal, Metrics.margin).padding(.vertical, 22)
            }
        }
        .heroScroll()
        .background(Color.surface)
        .safeAreaBar(edge: .bottom) {
            WearBar(wornToday: wornToday) {
                do { try Archive.logWear(garments: outfit.garments, outfit: outfit.uuid, context: context) }
                catch { failure = "Utilizzo non salvato" }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Altro", systemImage: "ellipsis") {
                    Button("Modifica", systemImage: "pencil") { editing = true }
                    Divider()
                    Button("Elimina outfit", systemImage: "trash", role: .destructive) { confirm = true }
                }
            }
        }
        .sheet(isPresented: $editing) { NavigationStack { OutfitBuilder(outfit: outfit) } }
        .alert("Eliminare questo outfit?", isPresented: $confirm) {
            Button("Elimina", role: .destructive) {
                do { try Archive.deleteOutfit(outfit, context: context); dismiss() } catch { failure = "Eliminazione non riuscita" }
            }
            Button("Annulla", role: .cancel) {}
        } message: { Text("I capi e le giornate del diario restano.") }
        .failureAlert($failure)
    }
}

/// Capi per categoria, in strisce orizzontali, con selezione multipla nell'ordine di scelta.
struct GarmentChoice: View {
    let items: [Garment]
    @Binding var selection: [UUID]
    @ScaledMetric(relativeTo: .footnote) private var width = 104.0

    var body: some View {
        let groups = Dictionary(grouping: items) { Fields.categories.contains($0.category) ? $0.category : "Altro" }
        VStack(alignment: .leading, spacing: 24) {
            ForEach(Fields.categories.filter { groups[$0] != nil }, id: \.self) { category in
                VStack(alignment: .leading, spacing: 10) {
                    Text(category).font(.headline).foregroundStyle(Color.ink)
                        .padding(.horizontal, Metrics.margin).accessibilityAddTraits(.isHeader)
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 10) {
                            ForEach(groups[category] ?? []) { choice($0) }
                        }.padding(.horizontal, Metrics.margin)
                    }.scrollIndicators(.hidden)
                }
            }
        }.padding(.vertical, 12)
    }

    private func choice(_ item: Garment) -> some View {
        let chosen = selection.contains(item.uuid)
        return Button {
            if chosen { selection.removeAll { $0 == item.uuid } } else { selection.append(item.uuid) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                GarmentThumb(item: item, width: width, height: width * 1.2)
                    .overlay { if chosen { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.loden, lineWidth: 2.5) } }
                    .overlay(alignment: .bottomTrailing) {
                        if chosen {
                            Image(systemName: "checkmark.circle.fill").font(.title3)
                                .symbolRenderingMode(.palette).foregroundStyle(Color.onLoden, Color.loden).padding(8)
                        }
                    }
                Text(item.title).font(.footnote).foregroundStyle(Color.ink).lineLimit(2)
                    .multilineTextAlignment(.leading).frame(width: width, alignment: .leading)
            }
        }
        .buttonStyle(TileButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Diario

struct WearDiaryView: View {
    private enum Mode: String, CaseIterable { case month = "Mese", list = "Lista" }

    /// Un giorno per cui aprire l’editor del diario.
    private struct NewDay: Identifiable {
        let day: Date
        var id: Date { day }
    }

    let add: () -> Void
    @Query(sort: \WearEntry.day, order: .reverse) private var entries: [WearEntry]
    @Query(sort: \Garment.created, order: .reverse) private var items: [Garment]
    @Query private var outfits: [SavedOutfit]
    @State private var mode = Mode.month
    @State private var month = Date.now
    @State private var adding: NewDay?
    @State private var opened: Date?
    @State private var showingStyle = false

    /// Il calendario del diario parte sempre dal lunedì.
    private var calendar: Calendar {
        var calendar = Calendar.current
        calendar.locale = Locale(identifier: "it")
        calendar.firstWeekday = 2
        return calendar
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Picker("Vista", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Metrics.margin).padding(.bottom, 14)
                .accessibilityIdentifier("diary.mode")
                switch mode {
                case .month: monthView
                case .list: listView
                }
            }.padding(.bottom, 24)
        }
        .background(Color.surface)
        .navigationTitle("Diario")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Aggiungi giornata", systemImage: "plus") { adding = NewDay(day: calendar.startOfDay(for: .now)) }
                    .disabled(items.isEmpty)
            }
        }
        .sheet(item: $adding) { WearEntryEditor(day: $0.day) }
        .navigationDestination(item: $opened) { DiaryDayView(day: $0) }
        .navigationDestination(isPresented: $showingStyle) { StyleView() }
    }

    // MARK: Mese

    private var monthView: some View {
        VStack(alignment: .leading, spacing: 0) {
            monthHeader
            monthGrid.padding(.horizontal, 12)
            if items.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Aggiungi un capo al guardaroba per iniziare il diario.").foregroundStyle(Color.inkSecondary)
                    Button("Aggiungi un capo", systemImage: "plus", action: add)
                        .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
                }.padding(.horizontal, Metrics.margin).padding(.top, 24)
            } else {
                monthSummary.padding(.top, 28)
            }
        }
    }

    private var monthHeader: some View {
        HStack(spacing: 4) {
            Text(month.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "it"))).capitalizedFirst)
                .font(.serif(.title2)).foregroundStyle(Color.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Mese precedente", systemImage: "chevron.left") { move(-1) }.frame(width: 44, height: 44).contentShape(.rect)
            Button("Mese successivo", systemImage: "chevron.right") { move(1) }.frame(width: 44, height: 44).contentShape(.rect)
                .disabled(calendar.isDate(month, equalTo: .now, toGranularity: .month))
        }
        .labelStyle(.iconOnly).fontWeight(.semibold)
        .padding(.leading, Metrics.margin).padding(.trailing, 8)
    }

    private var monthGrid: some View {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        let worn = Dictionary(grouping: entries) { calendar.startOfDay(for: $0.day) }
        let garments = items.byID
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 10) {
            ForEach(0..<7, id: \.self) { index in
                Text(symbols[(index + first) % 7].uppercased()).font(.caption.weight(.semibold)).foregroundStyle(Color.inkSecondary)
                    .frame(height: 24).accessibilityHidden(true)
            }
            ForEach(Array(MonthGrid.days(of: month, calendar: calendar).enumerated()), id: \.offset) { _, day in
                if let day {
                    let pieces = garments.resolving(WearHistory.unique((worn[day] ?? []).flatMap(\.garments)))
                    dayCell(day, pieces: pieces)
                } else { Color.clear }
            }
        }.dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// Il capo sopra e le gambe: quanto basta a riconoscere l’outfit in una casella piccola.
    private func miniature(_ pieces: [Garment]) -> [Garment] {
        let upper: Set<FigureSlot> = [.outer, .top, .layer, .dress]
        let top = pieces.composed.first { upper.contains(FigureSlot($0)) }
        let legs = pieces.first { FigureSlot($0) == .legs }
        let chosen = [top, legs].compactMap { $0 }
        return chosen.isEmpty ? Array(pieces.composed.prefix(1)) : chosen
    }

    private func dayCell(_ day: Date, pieces: [Garment]) -> some View {
        let today = calendar.isDateInToday(day)
        let future = day > .now
        let number = String(calendar.component(.day, from: day))
        let shape = RoundedRectangle(cornerRadius: 12)
        return Button {
            if !pieces.isEmpty { opened = day } else if !items.isEmpty { adding = NewDay(day: day) }
        } label: {
            VStack(spacing: 4) {
                Color.clear
                    .aspectRatio(0.8, contentMode: .fit)
                    .overlay {
                        if !pieces.isEmpty {
                            OutfitFigure(items: miniature(pieces)).padding(3)
                        } else if today {
                            Image(systemName: "plus").font(.body.weight(.semibold)).foregroundStyle(Color.loden)
                        }
                    }
                    .background(pieces.isEmpty ? Color.backdrop.opacity(today ? 0 : 0.45) : Color.backdrop, in: shape)
                    .overlay { if today, pieces.isEmpty { shape.strokeBorder(Color.loden, lineWidth: 1.5) } }
                Text(number)
                    .font(.caption.weight(today ? .bold : .medium))
                    .foregroundStyle(today ? Color.onLoden : (pieces.isEmpty ? Color.inkSecondary : Color.ink))
                    .padding(.horizontal, 6).frame(minWidth: 24, minHeight: 18)
                    .background(today ? Color.loden : .clear, in: .capsule)
            }
            .opacity(future ? 0.35 : 1)
            .contentShape(.rect)
        }
        .buttonStyle(TileButtonStyle())
        .disabled(future || (pieces.isEmpty && items.isEmpty))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "it"))))
        .accessibilityValue(pieces.isEmpty ? (today ? "Registra l’outfit di oggi" : "Nessun capo") : pieces.map(\.title).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(today ? "diary.today" : "")
    }

    private var monthSummary: some View {
        let stats = StyleStats.month(of: month, records: entries.map(\.record), garments: items.map(\.uuid), calendar: calendar)
        let favorite = stats.favorite.flatMap { id in items.first { $0.uuid == id } }
        let current = calendar.isDate(month, equalTo: .now, toGranularity: .month)
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle(current ? "Questo mese" : "A " + month.formatted(.dateTime.month(.wide).locale(Locale(identifier: "it"))))
                .padding(.horizontal, Metrics.margin)
            HStack(alignment: .top, spacing: 10) {
                summaryTile(label: stats.loggedDays == 1 ? "giorno registrato" : "giorni registrati") {
                    Text(String(stats.loggedDays)).font(.serif(.largeTitle)).foregroundStyle(Color.ink)
                }
                summaryTile(label: favorite.map { "\($0.title), il più indossato" } ?? "più indossato") {
                    if let favorite { GarmentThumb(item: favorite, width: 48, height: 52) }
                    else { Text("–").font(.serif(.largeTitle)).foregroundStyle(Color.inkSecondary) }
                }
                summaryTile(label: stats.unworn == 1 ? "capo mai messo" : "capi mai messi") {
                    Text(String(stats.unworn)).font(.serif(.largeTitle)).foregroundStyle(Color.ink)
                }
            }
            .padding(.horizontal, Metrics.margin)
            .accessibilityIdentifier("diary.summary")
        }
    }

    private func summaryTile(label: String, @ViewBuilder value: () -> some View) -> some View {
        Button { showingStyle = true } label: {
            VStack(alignment: .leading, spacing: 6) {
                value().frame(height: 52, alignment: .leading)
                Text(label).font(.footnote).foregroundStyle(Color.inkSecondary)
                    .lineLimit(3).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .background(Color.backdrop, in: .rect(cornerRadius: 18))
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(TileButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Apre Il tuo stile")
    }

    // MARK: Lista

    @ViewBuilder private var listView: some View {
        let days = WearHistory.uniqueDays(entries.map { calendar.startOfDay(for: $0.day) })
        if days.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(items.isEmpty ? "Aggiungi un capo al guardaroba per iniziare il diario." : "Nessuna giornata nel diario.")
                    .foregroundStyle(Color.inkSecondary)
                if items.isEmpty {
                    Button("Aggiungi un capo", systemImage: "plus", action: add)
                        .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
                } else {
                    Button("Segna cosa hai indossato", systemImage: "plus") { adding = NewDay(day: calendar.startOfDay(for: .now)) }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
                }
            }.padding(.horizontal, Metrics.margin)
        } else {
            let garments = items.byID
            LazyVStack(alignment: .leading, spacing: 28) {
                ForEach(days, id: \.self) { day in
                    VStack(alignment: .leading, spacing: 12) {
                        SectionTitle(DiaryDayView.title(day, calendar: calendar)).padding(.horizontal, Metrics.margin)
                        ForEach(entries.filter { calendar.isDate($0.day, inSameDayAs: day) }) { entry in
                            DiaryEntryBlock(entry: entry, garments: garments, outfits: outfits)
                        }
                    }
                }
            }
        }
    }

    private func move(_ value: Int) {
        guard let next = calendar.date(byAdding: .month, value: value, to: month) else { return }
        withAnimation(.snappy) { month = next }
    }
}

/// Una voce del diario: nome dell’outfit, capi, figura e pulsante per toglierla.
struct DiaryEntryBlock: View {
    let entry: WearEntry
    let garments: [UUID: Garment]
    let outfits: [SavedOutfit]
    @Environment(\.modelContext) private var context
    @State private var removing = false
    @State private var failure: String?

    var body: some View {
        let pieces = garments.resolving(entry.garments)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    if let name = outfits.first(where: { $0.uuid == entry.outfit })?.name {
                        Text(name).font(.serif(.headline)).foregroundStyle(Color.ink)
                    }
                    Text(pieces.map(\.title).joined(separator: ", ")).font(.subheadline).foregroundStyle(Color.inkSecondary)
                }
                Spacer()
                Button("Togli dal diario", systemImage: "trash") { removing = true }
                    .labelStyle(.iconOnly).foregroundStyle(Color.inkSecondary).frame(width: 44, height: 44).contentShape(.rect)
            }.padding(.leading, Metrics.margin).padding(.trailing, 8)
            OutfitCollage(items: pieces, linked: true,
                          custom: outfits.first { $0.uuid == entry.outfit && WearHistory.sameOutfit($0.garments, entry.garments) }?.placements ?? [:])
                .clipShape(.rect(cornerRadius: 24))
                .padding(.horizontal, Metrics.margin - 4)
        }
        .alert("Togliere dal diario?", isPresented: $removing) {
            Button("Togli", role: .destructive) {
                do { try Archive.deleteWear(entry, context: context) } catch { failure = "Eliminazione non riuscita" }
            }
            Button("Annulla", role: .cancel) {}
        } message: { Text("I capi restano nel guardaroba.") }
        .failureAlert($failure)
    }
}

/// Le voci di un giorno del diario, aperte dal calendario.
struct DiaryDayView: View {
    let day: Date
    @Query(sort: \WearEntry.day, order: .reverse) private var entries: [WearEntry]
    @Query(sort: \Garment.created, order: .reverse) private var items: [Garment]
    @Query private var outfits: [SavedOutfit]
    @State private var adding = false

    static func title(_ day: Date, calendar: Calendar = .current) -> String {
        calendar.isDateInToday(day) ? "Oggi"
            : day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "it"))).capitalizedFirst
    }

    var body: some View {
        let mine = entries.filter { Calendar.current.isDate($0.day, inSameDayAs: day) }
        let garments = items.byID
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if mine.isEmpty {
                    Text("Nessun capo segnato in questa giornata.").foregroundStyle(Color.inkSecondary)
                        .padding(.horizontal, Metrics.margin)
                }
                ForEach(mine) { DiaryEntryBlock(entry: $0, garments: garments, outfits: outfits) }
                Button("Aggiungi a questa giornata", systemImage: "plus") { adding = true }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
                    .padding(.horizontal, Metrics.margin)
                    .disabled(items.isEmpty)
            }.padding(.vertical, 12)
        }
        .background(Color.surface)
        .navigationTitle(Self.title(day))
        .navigationBarTitleDisplayMode(.large)
        .sheet(isPresented: $adding) { WearEntryEditor(day: day) }
    }
}

enum MonthGrid {
    /// I giorni del mese, preceduti da caselle vuote fino al primo giorno della settimana.
    static func days(of month: Date, calendar: Calendar) -> [Date?] {
        guard let start = calendar.dateInterval(of: .month, for: month)?.start,
              let count = calendar.range(of: .day, in: .month, for: month)?.count else { return [] }
        let leading = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        return Array(repeating: nil, count: leading)
            + (0..<count).map { calendar.date(byAdding: .day, value: $0, to: start) }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

struct WearEntryEditor: View {
    @Query(sort: \Garment.created, order: .reverse) private var items: [Garment]
    @Query(sort: \SavedOutfit.created, order: .reverse) private var outfits: [SavedOutfit]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var day: Date
    @State private var outfit: UUID?
    @State private var selection: [UUID] = []
    @State private var failure: String?

    init(day: Date = .now) { _day = State(initialValue: min(day, .now)) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(spacing: 8) {
                        DatePicker("Giorno", selection: $day, in: ...Date.now, displayedComponents: .date)
                        if !outfits.isEmpty {
                            Divider()
                            HStack {
                                Text("Outfit salvato")
                                Spacer()
                                Picker("Outfit salvato", selection: $outfit) {
                                    Text("Nessuno").tag(UUID?.none)
                                    ForEach(outfits) { Text($0.name).tag(Optional($0.uuid)) }
                                }
                            }
                        }
                    }.foregroundStyle(Color.ink).padding(.horizontal, Metrics.margin).padding(.vertical, 12)
                    GarmentChoice(items: items, selection: $selection)
                }
            }
            .navigationTitle("Cosa hai indossato").navigationBarTitleDisplayMode(.inline)
            .onChange(of: outfit) { _, id in
                if let chosen = outfits.first(where: { $0.uuid == id }) { selection = chosen.garments }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Salva", action: save).disabled(selection.isEmpty) }
            }
            .failureAlert($failure)
        }
    }

    private func save() {
        let linked = outfits.first { $0.uuid == outfit && WearHistory.sameOutfit($0.garments, selection) }
        do {
            try Archive.logWear(garments: selection, outfit: linked?.uuid, on: day, context: context)
            dismiss()
        } catch { failure = "Giornata non salvata" }
    }
}
