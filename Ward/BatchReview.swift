import SwiftData
import SwiftUI

/// Una foto ancora da leggere: scelta dalla libreria, oppure da scaricare dal negozio insieme a ciò che si sa già dell’acquisto.
struct IncomingPhoto {
    var data: Data?
    var purchase: Purchase?
    var agent: String?

    func load() async -> Data? {
        if let data { return data }
        guard let purchase else { return nil }
        return await PurchaseReader.photo(of: purchase, agent: agent)
    }
}

/// Tutti i capi trovati in una o più foto: si controllano, si scelgono e si salvano insieme.
struct BatchReview: View {
    struct Entry: Identifiable {
        var photo: ReviewDraft
        var fields: Fields
        var useCutout: Bool
        var confirmed = false
        var selected: Bool
        var receipt = ReceiptDetails()
        var id: UUID { photo.id }

        init(_ photo: ReviewDraft) {
            self.photo = photo
            fields = photo.suggested
            useCutout = photo.clipped != nil
            // Una foto in cui non si è trovato nessun capo si salva solo se la scegli tu.
            selected = photo.clipped != nil
        }

        /// Il negozio sa nome, taglia e marca meglio della foto, che completa ciò che manca.
        init(_ photo: ReviewDraft, purchase: Purchase) {
            self.init(photo)
            let known = purchase.fields
            if known.valid { fields.name = known.name }
            if !known.category.isEmpty { fields.category = known.category }
            if known.color != "Non specificato" { fields.color = known.color }
            fields.brand = known.brand
            fields.size = known.size
            receipt = purchase.receipt
        }
        var uncertain: Bool { useCutout && photo.cutout?.confidence == .needsReview && !confirmed }
    }

    let saved: () -> Void
    @State private var entries: [Entry]
    @State private var waiting: [IncomingPhoto]
    private let total: Int
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var editing: UUID?
    @State private var discard = false
    @State private var saving = false
    @State private var unreadable = 0
    /// Acquisti di cui il negozio non ha dato la foto.
    @State private var missing: [String] = []
    @State private var failure: String?

    init(drafts: [ReviewDraft], waiting: [IncomingPhoto], saved: @escaping () -> Void) {
        self.saved = saved
        total = waiting.count
        _entries = State(initialValue: drafts.map { Entry($0) })
        _waiting = State(initialValue: waiting)
    }

    private var chosen: [Entry] { entries.filter(\.selected) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !waiting.isEmpty {
                    ProgressView(value: Double(total - waiting.count), total: Double(total)) {
                        Text("Cerco i capi: foto \(total - waiting.count + 1) di \(total)").font(.subheadline).foregroundStyle(Color.inkSecondary)
                    }
                }
                if unreadable > 0 {
                    Notice(text: Text(unreadable == 1 ? "Una foto non è leggibile." : "\(unreadable) foto non sono leggibili."))
                }
                if !missing.isEmpty {
                    Notice(text: Text("Foto non scaricata per: \(missing.joined(separator: ", ")). Riprova più tardi, oppure aggiungi una tua foto."))
                }
                if !entries.isEmpty {
                    Text("Tocca un capo per controllarlo. Nome, categoria e colore sono proposte.")
                        .font(.subheadline).foregroundStyle(Color.inkSecondary)
                }
                let columns = type.isAccessibilitySize ? [GridItem(.flexible())]
                    : [GridItem(.adaptive(minimum: 145), spacing: Metrics.gridGap, alignment: .top)]
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach($entries) { $entry in tile($entry) }
                }
            }
            .padding(.horizontal, Metrics.gridGap * 2).padding(.vertical, 12)
        }
        .disabled(saving)
        .background(Color.surface)
        .safeAreaBar(edge: .bottom) {
            if !chosen.isEmpty {
                PrimaryAction(title: saving ? "Salvataggio" : chosen.count == 1 ? "Salva 1 capo" : "Salva \(chosen.count) capi",
                              systemImage: "checkmark", action: save)
                    .disabled(saving || !waiting.isEmpty)
                    .accessibilityIdentifier("batch.save")
                    .padding(.horizontal, Metrics.margin).padding(.vertical, 8)
            }
        }
        .navigationTitle("Capi trovati").navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Annulla") { if entries.isEmpty { dismiss() } else { discard = true } }.disabled(saving)
            }
        }
        .confirmationDialog("Abbandonare i capi trovati?", isPresented: $discard, titleVisibility: .visible) {
            Button("Scarta tutto", role: .destructive) { dismiss() }
            Button("Continua", role: .cancel) {}
        }
        .navigationDestination(item: $editing) { id in
            if let index = entries.firstIndex(where: { $0.id == id }) { EntryEditor(entry: $entries[index]) }
        }
        .failureAlert($failure)
        .task { await analyze() }
    }

    private func tile(_ entry: Binding<Entry>) -> some View {
        let value = entry.wrappedValue
        let showsCutout = value.useCutout && value.photo.clipped != nil
        return VStack(alignment: .leading, spacing: 8) {
            Button { editing = value.id } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Color.clear.aspectRatio(0.8, contentMode: .fit)
                        .overlay {
                            Image(uiImage: showsCutout ? value.photo.clipped ?? value.photo.preview : value.photo.preview)
                                .resizable().aspectRatio(contentMode: showsCutout ? .fit : .fill)
                                .garmentShadow(showsCutout).padding(showsCutout ? 16 : 0)
                        }
                        .background(Color.backdrop).clipShape(.rect(cornerRadius: 12))
                        .opacity(value.selected ? 1 : 0.45)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(value.fields.name.trimmed.isEmpty ? "Capo da nominare" : value.fields.name)
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                        if value.photo.clipped == nil {
                            Text("Nessun capo riconosciuto").font(.footnote).foregroundStyle(Color.signal)
                        } else if value.uncertain {
                            Text("Ritaglio da controllare").font(.footnote).foregroundStyle(Color.signal)
                        } else {
                            let traits = [value.fields.category, value.fields.color == "Non specificato" ? "" : value.fields.color].filter { !$0.isEmpty }
                            Text(traits.joined(separator: " · ")).font(.footnote).foregroundStyle(Color.inkSecondary)
                        }
                    }.lineLimit(type.isAccessibilitySize ? nil : 1).padding(.horizontal, 4)
                }
            }
            .buttonStyle(TileButtonStyle())
            .accessibilityElement(children: .combine)
            .accessibilityHint("Controlla e modifica")
        }
        .overlay(alignment: .topTrailing) {
            Button { entry.wrappedValue.selected.toggle() } label: {
                Image(systemName: value.selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24)).symbolRenderingMode(.palette)
                    .foregroundStyle(value.selected ? Color.onLoden : Color.inkSecondary, value.selected ? Color.loden : Color.inkSecondary)
                    .frame(width: 48, height: 48).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(value.selected ? "Non salvare \(value.fields.name)" : "Salva \(value.fields.name)")
            .accessibilityAddTraits(value.selected ? .isSelected : [])
        }
    }

    private func analyze() async {
        // Con molti capi ci vuole qualche minuto: lo schermo resta acceso.
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        while let photo = waiting.first {
            let data = await photo.load()
            let found = if let data { await ReviewDraft.prepare(data, worn: photo.purchase?.fields.category ?? "") } else { [ReviewDraft]() }
            guard !Task.isCancelled else { return }
            if let purchase = photo.purchase {
                // Chi indossa il capo nella foto del negozio porta anche altro: si tiene solo quello comprato.
                let match = found.first { $0.suggested.category == purchase.fields.category }
                    ?? found.max { $0.preview.size.width * $0.preview.size.height < $1.preview.size.width * $1.preview.size.height }
                if let match { withAnimation { entries.append(Entry(match, purchase: purchase)) } }
                else { missing.append(purchase.fields.name) }
            } else {
                if found.isEmpty { unreadable += 1 }
                withAnimation { entries += found.map { Entry($0) } }
            }
            waiting.removeFirst()
        }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            for entry in chosen {
                do {
                    try await Archive.insert(id: entry.id, fields: entry.fields, original: entry.photo.original,
                                             cutout: entry.photo.cutout?.png, label: nil, useCutout: entry.useCutout, receipt: entry.receipt,
                                             container: context.container)
                    // Ciò che è già salvato esce dall’elenco: se qualcosa va storto si riprova solo con il resto.
                    entries.removeAll { $0.id == entry.id }
                } catch {
                    failure = "Alcuni capi non sono stati salvati. Sono ancora qui: riprova."
                    return
                }
            }
            saved()
        }
    }
}

private struct EntryEditor: View {
    @Binding var entry: BatchReview.Entry

    var body: some View {
        Form {
            Section {
                CropChoice(photo: $entry.photo, useCutout: $entry.useCutout, confirmed: $entry.confirmed)
            } header: {
                Text("Foto del capo")
            }
            Section {
                MetadataFields(fields: $entry.fields)
            } header: {
                Text("Dati del capo")
            } footer: {
                Text("Taglia, composizione ed etichetta si possono aggiungere anche dopo.").foregroundStyle(Color.inkSecondary)
            }
            Section { Toggle("Salva nel guardaroba", isOn: $entry.selected) }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(entry.fields.name.trimmed.isEmpty ? "Capo" : entry.fields.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
