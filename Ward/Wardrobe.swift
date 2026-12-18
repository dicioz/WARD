import SwiftUI
import SwiftData

// MARK: - Guardaroba

struct Wardrobe: View {
    let add: () -> Void
    let erased: () -> Void
    /// Riapre la presentazione del primo avvio.
    let replay: () -> Void
    let items: [Garment]
    let profile: Profile?
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var type
    @State private var search = ""
    @State private var category = ""
    @State private var color = ""
    @FocusState private var searching: Bool
    @State private var showProfile = false
    @State private var replaying = false
    @AppStorage(Preferences.sampleWardrobe) private var sampleWardrobe = false
    @State private var restoring = false
    @State private var failure: String?

    private var results: [Garment] {
        let filtered = items.filter {
            (category.isEmpty || $0.category == category) && (color.isEmpty || $0.color == color)
                && (search.trimmed.isEmpty || $0.matches(search))
        }
        return profile?.newestFirst == false ? Array(filtered.reversed()) : filtered
    }
    private var categories: [String] { Fields.categories.filter { name in items.contains { $0.category == name } } }
    private var colors: [String] { Fields.colors.filter { name in items.contains { $0.color == name } } }

    var body: some View {
        ScrollView {
            if !items.isEmpty { content }
            else if sampleWardrobe { SampleWardrobeView { withAnimation { sampleWardrobe = false } } }
            else { welcome }
        }
        .background(Color.surface)
        .scrollDismissesKeyboard(.immediately)
        .safeAreaBar(edge: .top, spacing: 0) { header }
        // Il titolo serve solo al pulsante Indietro delle schede: la testata è la riga di ricerca.
        .navigationTitle("Guardaroba")
        .toolbarVisibility(.hidden, for: .navigationBar)
        .onChange(of: items.map(\.category)) { if !category.isEmpty, !categories.contains(category) { category = "" } }
        .onChange(of: items.map(\.color)) { if !color.isEmpty, !colors.contains(color) { color = "" } }
        // La presentazione si apre solo quando il Profilo è del tutto chiuso.
        .sheet(isPresented: $showProfile, onDismiss: { if replaying { replaying = false; replay() } }) {
            NavigationStack { ProfileView(erased: erased) { replaying = true } }
        }
        .backupImporter(isPresented: $restoring)
        .failureAlert($failure)
    }

    /// Una sola riga fissa in alto: ricerca, filtri e aggiunta.
    private var header: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                if items.isEmpty {
                    Spacer()
                    Button { showProfile = true } label: { headerIcon("person.crop.circle") }
                        .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle)
                        .accessibilityLabel("Profilo")
                } else {
                    profileButton
                    searchField
                    filterMenu
                }
                Button(action: add) { headerIcon("plus").foregroundStyle(Color.onLoden) }
                    .buttonStyle(.plain).glassEffect(.regular.tint(.loden).interactive(), in: .circle)
                    .accessibilityLabel("Aggiungi")
            }
        }
        .padding(.horizontal, Metrics.gridGap * 2).padding(.vertical, 6)
    }

    private func headerIcon(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 19, weight: .medium)).frame(width: 46, height: 46).contentShape(.circle)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.inkSecondary).accessibilityHidden(true)
            TextField("Cerca tra i capi", text: $search)
                .focused($searching)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .accessibilityIdentifier("wardrobe.search")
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
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            categoryStrip
            let pending = items.count { !$0.missing.isEmpty }
            if pending > 0, search.trimmed.isEmpty {
                NavigationLink { IncompleteWardrobe() } label: {
                    HStack(spacing: 10) {
                        Circle().fill(Color.signal).frame(width: 8, height: 8).accessibilityHidden(true)
                        Text(pending == 1 ? "1 capo da completare" : "\(pending) capi da completare").foregroundStyle(Color.ink)
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.inkSecondary).accessibilityHidden(true)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, Metrics.margin)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("wardrobe.incomplete")
            }
            if !color.isEmpty {
                Button { color = "" } label: {
                    Label("Solo \(color.lowercased())", systemImage: "xmark").font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, Metrics.margin).frame(minHeight: 44)
                .accessibilityLabel("Togli il filtro colore \(color)")
            }
            if results.isEmpty {
                ContentUnavailableView {
                    Label("Nessun capo trovato", systemImage: "hanger")
                } actions: { Button("Azzera ricerca e filtri") { search = ""; category = ""; color = "" } }
                    .padding(.top, 60)
            } else {
                GarmentGrid(items: results).padding(.top, 4)
            }
        }
    }

    private var categoryStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 22) {
                ForEach([""] + categories, id: \.self) { value in
                    let selected = category == value
                    Button { category = value } label: {
                        Text(value.isEmpty ? "Tutti \(items.count)" : value)
                            .fontWeight(selected ? .semibold : .regular)
                            .foregroundStyle(selected ? Color.ink : Color.inkSecondary)
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.padding(.horizontal, Metrics.margin)
        }.scrollIndicators(.hidden)
    }

    private var filterMenu: some View {
        Menu {
            Picker("Ordine", selection: Binding(get: { profile?.newestFirst ?? true }, set: sort)) {
                Text("Più recenti").tag(true)
                Text("Meno recenti").tag(false)
            }
            Picker("Colore", selection: $color) {
                Text("Tutti i colori").tag("")
                ForEach(colors, id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.menu)
        } label: { headerIcon("line.3.horizontal.decrease").foregroundStyle(Color.ink) }
            .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("Filtri e ordine")
    }

    /// Cerchio con l’iniziale del nome che apre il Profilo; senza nome mostra la sagoma.
    private var profileButton: some View {
        Button { showProfile = true } label: {
            Group {
                if let initial = profile?.name.trimmed.first {
                    Text(String(initial).uppercased()).font(.system(size: 17, weight: .semibold))
                } else {
                    Image(systemName: "person").font(.system(size: 17, weight: .medium))
                }
            }
            .foregroundStyle(Color.loden)
            .frame(width: 46, height: 46)
            .background(Color.loden.opacity(0.18), in: .circle)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Profilo")
    }

    private var welcome: some View {
        VStack(spacing: 0) {
            if !type.isAccessibilitySize {
                Image(.wardCover).resizable().scaledToFit().accessibilityHidden(true)
            }
            VStack(spacing: 10) {
                Text("Il tuo guardaroba è vuoto").font(.title2.bold()).foregroundStyle(Color.ink)
                Text("Fotografa un capo: WARD. lo ritaglia e lo mette in ordine.").foregroundStyle(Color.inkSecondary)
                PrimaryAction(title: "Aggiungi il primo capo", systemImage: "plus", action: add).padding(.top, 14)
                Button("Vedi un armadio di esempio") { withAnimation { sampleWardrobe = true } }.frame(minHeight: 44)
                Button("Ripristina da una copia") { restoring = true }.frame(minHeight: 44)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, Metrics.margin).padding(.vertical, 32)
        }
    }

    private func sort(_ newest: Bool) {
        profile?.newestFirst = newest
        do { try context.save() } catch { context.rollback(); failure = "Preferenza non salvata" }
    }
}

/// Due colonne di foto verticali, con i dettagli del capo sotto.
struct GarmentGrid: View {
    let items: [Garment]
    @Environment(\.dynamicTypeSize) private var type
    @Namespace private var zoom

    private var columns: [GridItem] {
        // Con il testo molto grande ogni capo prende tutta la larghezza.
        type.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.adaptive(minimum: 145), spacing: Metrics.gridGap, alignment: .top)]
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 20) {
            ForEach(items) { item in
                NavigationLink {
                    Detail(item: item).navigationTransition(.zoom(sourceID: item.uuid, in: zoom))
                } label: {
                    GarmentTile(item: item)
                }
                .buttonStyle(TileButtonStyle())
                .matchedTransitionSource(id: item.uuid, in: zoom)
            }
        }
        .padding(.horizontal, Metrics.gridGap)
        .padding(.bottom, 20)
    }
}

struct GarmentTile: View {
    let item: Garment
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(type.isAccessibilitySize ? 0.8 : 0.64, contentMode: .fit)
                .overlay { photo }
                .background(Color.backdrop)
                .clipShape(.rect(cornerRadius: 12))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    let lines = item.tileLines
                    Text(lines.heading).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                    if let name = lines.name { Text(name).font(.subheadline).foregroundStyle(Color.ink) }
                    ForEach(lines.details, id: \.self) {
                        Text($0).font(.footnote).foregroundStyle(Color.inkSecondary)
                    }
                }.lineLimit(type.isAccessibilitySize ? nil : 1)
                Spacer(minLength: 0)
                if !item.missing.isEmpty {
                    Circle().fill(Color.signal).frame(width: 8, height: 8)
                        .accessibilityLabel("Da completare: " + item.missing.joined(separator: ", "))
                }
            }.padding(.horizontal, 4)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var photo: some View {
        if item.hasPhoto {
            GarmentPhoto(item: item)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "hanger").font(.largeTitle).accessibilityHidden(true)
                Text("Senza foto").font(.footnote)
            }.foregroundStyle(Color.inkSecondary)
        }
    }
}

extension Garment {
    func matches(_ text: String) -> Bool {
        [name, brand, category, color, size, fabric, receiptStore ?? "", receiptCode ?? ""]
            .contains { $0.localizedStandardContains(text.trimmed) }
    }

    /// Riga secondaria: colore e taglia, altrimenti la categoria.
    var caption: String {
        let parts = [color == "Non specificato" ? "" : color, size].filter { !$0.trimmed.isEmpty }
        return parts.isEmpty ? category : parts.joined(separator: " · ")
    }

    /// Testi sotto alla foto: la marca apre, come su un cartellino. Le righe senza dati non compaiono.
    var tileLines: (heading: String, name: String?, details: [String]) {
        let maker = brand.trimmed
        let traits = [size.trimmed, color == "Non specificato" ? "" : color, category].filter { !$0.isEmpty }.joined(separator: " · ")
        return (maker.isEmpty ? title : maker, maker.isEmpty ? nil : title,
                [traits, fabric.trimmed].filter { !$0.isEmpty })
    }
}

/// Riga di elenco con miniatura.
struct GarmentRow: View {
    let item: Garment
    var showsMissing = false

    var body: some View {
        HStack(spacing: 14) {
            GarmentThumb(item: item)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.body.weight(.medium)).foregroundStyle(Color.ink)
                if showsMissing, !item.missing.isEmpty {
                    Text(item.missing.joined(separator: " · ")).font(.subheadline).foregroundStyle(Color.signal)
                        .accessibilityIdentifier("garment.missing")
                } else if !item.caption.isEmpty {
                    Text(item.caption).font(.subheadline).foregroundStyle(Color.inkSecondary)
                }
            }
            Spacer(minLength: 0)
        }.contentShape(.rect)
    }
}

private struct IncompleteWardrobe: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Garment.created, order: .reverse) private var items: [Garment]
    @State private var editing = EditMode.inactive
    @State private var selection: Set<UUID> = []
    @State private var confirm = false
    @State private var failure: String?
    private var pending: [Garment] { items.filter { !$0.missing.isEmpty } }
    private var chosen: [Garment] { pending.filter { selection.contains($0.uuid) } }

    var body: some View {
        List(pending, id: \.uuid, selection: $selection) { item in
            NavigationLink { Detail(item: item) } label: { GarmentRow(item: item, showsMissing: true) }
                .listRowBackground(Color.surface)
        }
        .listStyle(.plain)
        .background(Color.surface)
        .overlay {
            if pending.isEmpty { ContentUnavailableView("Tutti i capi sono completi", systemImage: "checkmark.circle") }
        }
        .navigationTitle("Da completare")
        .environment(\.editMode, $editing)
        .toolbar {
            if !pending.isEmpty || editing.isEditing {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(editing.isEditing ? "Fine" : "Seleziona") {
                        withAnimation { editing = editing.isEditing ? .inactive : .active }
                        selection = []
                    }
                }
            }
            if editing.isEditing {
                ToolbarItem(placement: .bottomBar) {
                    Button(selection.count == pending.count ? "Deseleziona tutti" : "Seleziona tutti") {
                        selection = selection.count == pending.count ? [] : Set(pending.map(\.uuid))
                    }
                }
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    Button("Elimina", systemImage: "trash", role: .destructive) { confirm = true }
                        .disabled(chosen.isEmpty)
                }
            }
        }
        .toolbarVisibility(editing.isEditing ? .hidden : .automatic, for: .tabBar)
        .alert(chosen.count == 1 ? "Eliminare questo capo?" : "Eliminare \(chosen.count) capi?", isPresented: $confirm) {
            Button("Elimina definitivamente", role: .destructive, action: deleteChosen)
            Button("Annulla", role: .cancel) {}
        } message: { Text("Anche le eventuali fotografie saranno eliminate da questo iPhone. Non si può annullare.") }
        .failureAlert($failure)
    }

    private func deleteChosen() {
        do {
            for item in chosen { try Archive.delete(item, context: context) }
            withAnimation { editing = .inactive }
        } catch { failure = "Eliminazione non riuscita" }
        selection = []
    }
}

// MARK: - Scheda del capo

struct MetadataFields: View {
    @Binding var fields: Fields
    var body: some View {
        TextField("Nome del capo", text: $fields.name)
        TextField("Marca", text: $fields.brand)
        Picker("Categoria", selection: $fields.category) {
            Text("Da scegliere").tag("")
            ForEach(Fields.categories, id: \.self) { Text($0).tag($0) }
        }
        Picker("Colore", selection: $fields.color) { ForEach(Fields.colors, id: \.self) { Text($0).tag($0) } }
        TextField("Taglia", text: $fields.size)
        TextField("Composizione", text: $fields.fabric, axis: .vertical)
    }
}

struct Detail: View {
    private enum Sheet: Identifiable {
        case fields, photo, replacePhoto, recut, viewer(title: String, path: String)
        var id: String {
            switch self {
            case .fields: "fields"
            case .photo: "photo"
            case .replacePhoto: "replacePhoto"
            case .recut: "recut"
            case .viewer(_, let path): path
            }
        }
    }

    let item: Garment
    @Query(sort: \WearEntry.day, order: .reverse) private var entries: [WearEntry]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: Sheet?
    @State private var fields = Fields()
    @State private var receipt = ReceiptDetails()
    @State private var confirm = false
    @State private var failure: String?
    @State private var editFailure: String?

    var body: some View {
        Group {
            // Dopo l’eliminazione la scheda resta a schermo il tempo della transizione.
            if item.modelContext != nil { content } else { Color.surface }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
    }

    private var days: [Date] {
        WearHistory.uniqueDays(entries.filter { $0.garments.contains(item.uuid) }.map(\.day))
    }

    private var content: some View {
        let days = days
        let wornToday = days.contains { Calendar.current.isDateInToday($0) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.title).font(.title.bold()).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                    Text(wearSummary(days)).foregroundStyle(Color.inkSecondary).padding(.top, 3)
                        .accessibilityIdentifier("garment.worn")
                    if !item.missing.isEmpty {
                        Button { item.hasPhoto ? edit() : (sheet = .photo) } label: {
                            Notice(text: Text(item.missing.joined(separator: " · "))).frame(minHeight: 44)
                        }
                        .buttonStyle(.plain).padding(.top, 6)
                        .accessibilityHint("Completa il capo")
                        .accessibilityIdentifier("garment.missing")
                    }
                    facts.padding(.top, 10)
                    links
                    otherPhotos
                    if days.count > 1 { history(days) }
                }.padding(.horizontal, Metrics.margin).padding(.vertical, 22)
            }
        }
        .heroScroll()
        .background(Color.surface)
        .safeAreaBar(edge: .bottom) {
            WearBar(wornToday: wornToday) {
                do { try Archive.logWear(garments: [item.uuid], context: context) } catch { failure = "Utilizzo non salvato" }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Altro", systemImage: "ellipsis") {
                    Button("Modifica", systemImage: "pencil", action: edit)
                    if item.hasPhoto {
                        Button("Sostituisci foto", systemImage: "arrow.triangle.2.circlepath.camera") { sheet = .replacePhoto }
                        Button("Rifai il ritaglio", systemImage: "wand.and.sparkles") { sheet = .recut }
                    } else {
                        Button("Aggiungi foto", systemImage: "camera") { sheet = .photo }
                    }
                    Divider()
                    Button("Elimina capo", systemImage: "trash", role: .destructive) { confirm = true }
                }
            }
        }
        .alert("Eliminare questo capo?", isPresented: $confirm) {
            Button("Elimina definitivamente", role: .destructive) {
                do { try Archive.delete(item, context: context); dismiss() } catch { failure = "Eliminazione non riuscita" }
            }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Anche le fotografie saranno eliminate da questo iPhone.") }
        .failureAlert($failure)
        .sheet(item: $sheet) { destination in
            NavigationStack { sheetContent(destination) }
        }
    }

    private var hero: some View {
        ZStack {
            Color.backdrop
            if item.hasPhoto {
                StoredPhoto(path: item.cover, fill: !item.showsCutout)
                    .garmentShadow(item.showsCutout, radius: 14)
                    .padding(.top, item.showsCutout ? 108 : 0)
                    .padding([.horizontal, .bottom], item.showsCutout ? 28 : 0)
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "hanger").font(.system(size: 54)).foregroundStyle(Color.inkSecondary).accessibilityHidden(true)
                    Button("Aggiungi foto", systemImage: "camera") { sheet = .photo }.buttonStyle(.bordered).controlSize(.large)
                }.padding(.top, 60)
            }
        }
        .containerRelativeFrame(.vertical) { height, _ in max(320, height * (item.hasPhoto ? 0.58 : 0.42)) }
        .clipped()
    }

    private var facts: some View {
        ForEach([("Categoria", item.category), ("Colore", item.color == "Non specificato" ? "" : item.color), ("Marca", item.brand),
                 ("Taglia", item.size), ("Composizione", item.fabric), ("Negozio", item.receiptStore ?? ""),
                 ("Codice articolo", item.receiptCode ?? ""), ("Prezzo sullo scontrino", item.receiptPrice ?? "")], id: \.0) { fact in
            if !fact.1.isEmpty { FactRow(label: fact.0, value: fact.1) }
        }
    }

    @ViewBuilder private var links: some View {
        if let page = item.receipt.pageURL {
            Link(destination: page) { Label("Apri la scheda prodotto", systemImage: "arrow.up.right") }.frame(minHeight: 48)
        }
        if item.receiptCode != nil || item.receiptStore != nil,
           let search = item.receipt.searchURL(name: item.name, brand: item.brand) {
            Link(destination: search) { Label("Cerca online", systemImage: "magnifyingglass") }.frame(minHeight: 48)
        }
    }

    @ViewBuilder private var otherPhotos: some View {
        let alternate = item.showsCutout ? ("Foto originale", item.original as String?) : ("Ritaglio (Beta)", item.cutout)
        let photos = [alternate, ("Etichetta", item.labelPhoto)].compactMap { pair in pair.1.map { (pair.0, $0) } }
        if !photos.isEmpty {
            Text("Altre foto").font(.title3.bold()).foregroundStyle(Color.ink).padding(.top, 30).accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: 14) {
                ForEach(photos, id: \.1) { title, path in
                    Button { sheet = .viewer(title: title, path: path) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            StoredPhoto(path: path, thumbnail: true, fill: title != "Ritaglio (Beta)")
                                .frame(width: 104, height: 128).background(Color.backdrop).clipShape(.rect(cornerRadius: 14))
                            Text(title).font(.footnote).foregroundStyle(Color.inkSecondary)
                        }
                    }.buttonStyle(TileButtonStyle()).accessibilityElement(children: .ignore)
                        .accessibilityLabel(title).accessibilityAddTraits(.isButton)
                }
            }.padding(.top, 12)
        }
    }

    private func history(_ days: [Date]) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(days, id: \.self) { Text($0, format: .dateTime.weekday(.wide).day().month(.wide).year()) }
            }.foregroundStyle(Color.ink).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
        } label: {
            Text("Quando l’hai indossato").font(.title3.bold()).foregroundStyle(Color.ink)
        }.padding(.top, 30)
    }

    @ViewBuilder private func sheetContent(_ destination: Sheet) -> some View {
        switch destination {
        case .photo: PhotoCompletion(item: item)
        case .replacePhoto: PhotoCompletion(item: item, replacing: true)
        case .recut: PhotoCompletion(item: item, replacing: true, recutting: true)
        case .viewer(let title, let path):
            StoredPhoto(path: path).padding().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi", systemImage: "xmark") { sheet = nil } } }
        case .fields:
            Form {
                Section("Dati del capo") { MetadataFields(fields: $fields) }
                Section("Scontrino e scheda online") { ReceiptFields(receipt: $receipt, fields: fields) }
            }
            .navigationTitle("Modifica capo").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { sheet = nil } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salva") {
                        item.update(fields)
                        item.receipt = receipt
                        do { try context.save(); sheet = nil } catch { context.rollback(); editFailure = "Salvataggio non riuscito" }
                    }.disabled(!receipt.page.trimmed.isEmpty && receipt.pageURL == nil)
                }
            }.failureAlert($editFailure)
        }
    }

    private func edit() {
        fields = item.fields
        receipt = item.receipt
        sheet = .fields
    }

    private func wearSummary(_ days: [Date]) -> String {
        guard let last = days.first else { return "Mai indossato" }
        let when = Calendar.current.isDateInToday(last) ? "oggi" : "il " + last.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "it")))
        return "Indossato \(days.count.timesLabel), l’ultima \(when)"
    }
}
