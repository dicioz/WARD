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

/// I capi dell’outfit composti sullo stesso fondale.
struct OutfitCollage: View {
    let items: [Garment]
    /// Se attivo, ogni capo apre la propria scheda.
    var linked = false

    var body: some View {
        let pieces = items.composed
        GeometryReader { space in
            let wide = space.size.width * 0.54
            let half = space.size.height / 2
            HStack(spacing: 0) {
                switch pieces.count {
                case 0:
                    Image(systemName: "hanger").font(.largeTitle).foregroundStyle(Color.inkSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case 1:
                    piece(pieces[0])
                case 2:
                    piece(pieces[0])
                    piece(pieces[1])
                default:
                    piece(pieces[0]).frame(width: wide)
                    VStack(spacing: 0) {
                        piece(pieces[1]).frame(height: half)
                        HStack(spacing: 0) {
                            piece(pieces[2])
                            if pieces.count > 3 { piece(pieces[3]) }
                        }.frame(height: half)
                    }
                }
            }
        }
        .padding(12)
        .aspectRatio(1.22, contentMode: .fit)
        .overlay(alignment: .bottomTrailing) {
            if pieces.count > 4 {
                Text("+\(pieces.count - 4)").font(.subheadline.weight(.semibold)).foregroundStyle(Color.inkSecondary)
                    .padding(14).accessibilityLabel("e altri \(pieces.count - 4) capi")
            }
        }
        .background(Color.backdrop)
        .accessibilityElement(children: linked ? .contain : .ignore)
    }

    @ViewBuilder private func piece(_ item: Garment) -> some View {
        if linked {
            NavigationLink { Detail(item: item) } label: { photo(item) }
                .buttonStyle(TileButtonStyle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(.isButton)
        } else { photo(item) }
    }

    private func photo(_ item: Garment) -> some View {
        StoredPhoto(path: item.cover, thumbnail: true, fill: !item.showsCutout)
            .clipShape(.rect(cornerRadius: item.showsCutout ? 0 : 14))
            .padding(7)
    }
}

/// Pulsanti "Salva outfit" e "Lo indosso oggi" per un insieme di capi.
struct OutfitActions: View {
    let garments: [UUID]
    let suggestedName: String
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
                do { try Archive.saveOutfit(name: name, garments: garments, context: context) }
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
    let add: () -> Void
    @Query(sort: \SavedOutfit.created, order: .reverse) private var outfits: [SavedOutfit]
    @Query(sort: \Garment.created, order: .reverse) private var items: [Garment]
    @Query private var entries: [WearEntry]
    @Environment(\.modelContext) private var context
    @State private var creating = false
    @State private var failure: String?
    @Namespace private var zoom

    var body: some View {
        ScrollView {
            let records = entries.map(\.record)
            let garments = items.byID
            LazyVStack(alignment: .leading, spacing: 28) {
                ForEach(outfits) { outfit in
                    NavigationLink {
                        SavedOutfitDetail(outfit: outfit).navigationTransition(.zoom(sourceID: outfit.uuid, in: zoom))
                    } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            OutfitCollage(items: garments.resolving(outfit.garments))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(outfit.name).font(.title3.weight(.semibold)).foregroundStyle(Color.ink)
                                let worn = WearHistory.count(outfit: outfit.uuid, in: records)
                                Text(worn == 0 ? "Mai indossato" : "Indossato \(worn.timesLabel)")
                                    .font(.subheadline).foregroundStyle(Color.inkSecondary)
                            }
                            .multilineTextAlignment(.leading)
                            .padding(.horizontal, Metrics.margin).padding(.top, 12)
                        }.accessibilityElement(children: .combine)
                    }
                    .buttonStyle(TileButtonStyle())
                    .matchedTransitionSource(id: outfit.uuid, in: zoom)
                    .contextMenu {
                        Button("Elimina outfit", systemImage: "trash", role: .destructive) {
                            do { try Archive.deleteOutfit(outfit, context: context) } catch { failure = "Eliminazione non riuscita" }
                        }
                    }
                }
            }.padding(.top, 8).padding(.bottom, 24)
        }
        .background(Color.surface)
        .overlay {
            if outfits.isEmpty {
                ContentUnavailableView {
                    Label("Nessun outfit salvato", systemImage: "tshirt")
                } description: {
                    Text(items.isEmpty
                         ? "Aggiungi qualche capo, poi abbinali qui."
                         : "Abbina i tuoi capi, oppure salva un outfit proposto in Consigli.")
                } actions: {
                    if items.isEmpty { Button("Aggiungi un capo", action: add).buttonStyle(.bordered) }
                    else { Button("Crea un outfit") { creating = true }.buttonStyle(.bordered) }
                }
            }
        }
        .navigationTitle("Outfit")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Crea outfit", systemImage: "plus") { creating = true }.disabled(items.isEmpty)
            }
        }
        .sheet(isPresented: $creating) { OutfitEditor(outfit: nil) }
        .failureAlert($failure)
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
                OutfitCollage(items: pieces).padding(.top, 96).background(Color.backdrop)
                VStack(alignment: .leading, spacing: 0) {
                    Text(outfit.name).font(.title.bold()).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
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
                        Text("Quando l’hai indossato").font(.title3.bold()).foregroundStyle(Color.ink)
                            .padding(.top, 30).padding(.bottom, 10).accessibilityAddTraits(.isHeader)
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
        .sheet(isPresented: $editing) { OutfitEditor(outfit: outfit) }
        .alert("Eliminare questo outfit?", isPresented: $confirm) {
            Button("Elimina", role: .destructive) {
                do { try Archive.deleteOutfit(outfit, context: context); dismiss() } catch { failure = "Eliminazione non riuscita" }
            }
            Button("Annulla", role: .cancel) {}
        } message: { Text("I capi e le giornate del diario restano.") }
        .failureAlert($failure)
    }
}

struct OutfitEditor: View {
    let outfit: SavedOutfit?
    @Query(sort: \Garment.created, order: .reverse) private var items: [Garment]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var selection: [UUID]
    @State private var failure: String?

    init(outfit: SavedOutfit?) {
        self.outfit = outfit
        _name = State(initialValue: outfit?.name ?? "")
        _selection = State(initialValue: outfit?.garments ?? [])
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !selection.isEmpty { OutfitCollage(items: items.resolving(selection)) }
                    TextField("Nome dell’outfit", text: $name)
                        .font(.title3.weight(.semibold)).submitLabel(.done)
                        .padding(.horizontal, Metrics.margin).frame(minHeight: 56)
                    GarmentChoice(items: items, selection: $selection)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .animation(.snappy, value: selection)
            .navigationTitle(outfit == nil ? "Nuovo outfit" : "Modifica outfit").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Salva", action: save).disabled(selection.isEmpty) }
            }
            .failureAlert($failure)
        }
    }

    private func save() {
        let title = name.trimmed.isEmpty ? WearHistory.suggestedName(items.resolving(selection).map(\.title)) : name
        do {
            if let outfit {
                try Archive.updateOutfit(outfit, name: title, garments: selection, context: context)
            } else {
                try Archive.saveOutfit(name: title, garments: selection, context: context)
            }
            dismiss()
        } catch { failure = "Outfit non salvato" }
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
    let add: () -> Void
    @Query(sort: \WearEntry.day, order: .reverse) private var entries: [WearEntry]
    @Query(sort: \Garment.created, order: .reverse) private var items: [Garment]
    @Query private var outfits: [SavedOutfit]
    @Environment(\.modelContext) private var context
    @State private var month = Date.now
    @State private var selected = Calendar.current.startOfDay(for: .now)
    @State private var adding = false
    @State private var removing: WearEntry?
    @State private var failure: String?

    private var calendar: Calendar {
        var calendar = Calendar.current
        calendar.locale = Locale(identifier: "it")
        return calendar
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                monthHeader
                monthGrid.padding(.horizontal, 10)
                Divider().padding(.top, 8)
                dayDetail.padding(.top, 20).padding(.bottom, 24)
            }
        }
        .background(Color.surface)
        .navigationTitle("Diario")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Aggiungi giornata", systemImage: "plus") { adding = true }.disabled(items.isEmpty)
            }
        }
        .sheet(isPresented: $adding) { WearEntryEditor(day: selected) }
        .alert("Togliere dal diario?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { entry in
            Button("Togli", role: .destructive) {
                do { try Archive.deleteWear(entry, context: context) } catch { failure = "Eliminazione non riuscita" }
            }
            Button("Annulla", role: .cancel) {}
        } message: { _ in Text("I capi restano nel guardaroba.") }
        .failureAlert($failure)
    }

    private var monthHeader: some View {
        HStack(spacing: 4) {
            Text(month.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "it"))).capitalizedFirst)
                .font(.title3.weight(.semibold)).foregroundStyle(Color.ink)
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
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
            ForEach(0..<7, id: \.self) { index in
                Text(symbols[(index + first) % 7]).font(.caption.weight(.semibold)).foregroundStyle(Color.inkSecondary)
                    .frame(height: 26).accessibilityHidden(true)
            }
            ForEach(Array(MonthGrid.days(of: month, calendar: calendar).enumerated()), id: \.offset) { _, day in
                if let day {
                    let pieces = garments.resolving(WearHistory.unique((worn[day] ?? []).flatMap(\.garments)))
                    dayCell(day, pieces: pieces)
                } else { Color.clear.frame(height: 68) }
            }
        }.dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func dayCell(_ day: Date, pieces: [Garment]) -> some View {
        let isSelected = calendar.isDate(day, inSameDayAs: selected)
        let future = day > .now
        return Button { selected = day } label: {
            VStack(spacing: 2) {
                Text(String(calendar.component(.day, from: day)))
                    .font(.caption.weight(calendar.isDateInToday(day) ? .bold : .regular))
                    .foregroundStyle(calendar.isDateInToday(day) ? Color.loden : Color.inkSecondary)
                Color.clear.frame(height: 44).overlay {
                    if let main = pieces.composed.first {
                        StoredPhoto(path: main.cover, thumbnail: true, fill: !main.showsCutout)
                            .frame(width: 38, height: 44).clipShape(.rect(cornerRadius: main.showsCutout ? 0 : 7))
                    }
                }
            }
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity, minHeight: 68)
            .background(isSelected ? Color.backdrop : .clear, in: .rect(cornerRadius: 12))
            .opacity(future ? 0.4 : 1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(future)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "it"))))
        .accessibilityValue(pieces.isEmpty ? "Nessun capo" : pieces.map(\.title).joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private var dayDetail: some View {
        let today = entries.filter { calendar.isDate($0.day, inSameDayAs: selected) }
        VStack(alignment: .leading, spacing: 18) {
            Text(calendar.isDateInToday(selected) ? "Oggi"
                 : selected.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "it"))).capitalizedFirst)
                .font(.title3.bold()).foregroundStyle(Color.ink)
                .padding(.horizontal, Metrics.margin).accessibilityAddTraits(.isHeader)
            if today.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text(items.isEmpty ? "Aggiungi un capo al guardaroba per iniziare il diario." : "Nessun capo segnato in questa giornata.")
                        .foregroundStyle(Color.inkSecondary)
                    if items.isEmpty {
                        Button("Aggiungi un capo", systemImage: "plus", action: add)
                            .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
                    } else {
                        Button("Segna cosa hai indossato", systemImage: "plus") { adding = true }
                            .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
                    }
                }.padding(.horizontal, Metrics.margin)
            }
            ForEach(today) { entry in
                let pieces = items.resolving(entry.garments)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            if let name = outfits.first(where: { $0.uuid == entry.outfit })?.name {
                                Text(name).font(.headline).foregroundStyle(Color.ink)
                            }
                            Text(pieces.map(\.title).joined(separator: ", ")).font(.subheadline).foregroundStyle(Color.inkSecondary)
                        }
                        Spacer()
                        Button("Togli dal diario", systemImage: "trash") { removing = entry }
                            .labelStyle(.iconOnly).foregroundStyle(Color.inkSecondary).frame(width: 44, height: 44).contentShape(.rect)
                    }.padding(.leading, Metrics.margin).padding(.trailing, 8)
                    OutfitCollage(items: pieces, linked: true)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func move(_ value: Int) {
        guard let next = calendar.date(byAdding: .month, value: value, to: month) else { return }
        month = next
        // Seleziona l’ultima giornata segnata del mese, se c’è.
        if calendar.isDate(next, equalTo: .now, toGranularity: .month) {
            selected = calendar.startOfDay(for: .now)
        } else if let last = entries.first(where: { calendar.isDate($0.day, equalTo: next, toGranularity: .month) }) {
            selected = calendar.startOfDay(for: last.day)
        } else if let first = calendar.dateInterval(of: .month, for: next)?.start {
            selected = first
        }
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
