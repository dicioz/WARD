import SwiftUI
import SwiftData
import PhotosUI
import AVFoundation

struct PhotoSource: View {
    /// Quante foto si possono scegliere insieme dalla libreria.
    var limit = 1
    /// Apre subito la libreria, per chi ha scelto «Scegli foto» nella presentazione.
    var opensLibrary = false
    let receive: ([Data]) async -> Void
    @Environment(\.dynamicTypeSize) private var type
    @State private var selection: [PhotosPickerItem] = []
    @State private var camera = false
    @State private var library = false
    @State private var busy = false
    @State private var issue: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Button { Task { await openCamera() } } label: {
                    PhotoSourceTile(title: "Scatta una foto", systemImage: "camera.fill", prominent: true)
                }
                PhotosPicker(selection: $selection, maxSelectionCount: limit, selectionBehavior: limit > 1 ? .ordered : .default,
                             matching: .images, preferredItemEncoding: .current) {
                    PhotoSourceTile(title: "Scegli dalla libreria", systemImage: "photo.on.rectangle", prominent: false)
                }
            }.buttonStyle(TileButtonStyle())
            if busy { ProgressView("Caricamento foto") }
            if let issue { Notice(text: Text(issue)) }
        }.disabled(busy)
        .photosPicker(isPresented: $library, selection: $selection, maxSelectionCount: limit,
                      selectionBehavior: limit > 1 ? .ordered : .default, matching: .images, preferredItemEncoding: .current)
        .task {
            guard opensLibrary else { return }
            // La scheda deve finire di salire prima di aprirne un’altra.
            try? await Task.sleep(for: .seconds(0.6))
            if !Task.isCancelled { library = true }
        }
        .onChange(of: selection) { _, items in
            guard !items.isEmpty else { return }
            Task {
                busy = true
                defer { selection = []; busy = false }
                var photos: [Data] = []
                for item in items { if let data = try? await item.loadTransferable(type: Data.self) { photos.append(data) } }
                issue = photos.count == items.count ? nil : items.count == 1
                    ? "Impossibile leggere la foto. Scegli un’immagine disponibile su questo iPhone."
                    : "\(items.count - photos.count) foto non leggibili: forse non sono ancora su questo iPhone."
                if !photos.isEmpty { await receive(photos) }
            }
        }
        .fullScreenCover(isPresented: $camera) {
            Camera { image in
                camera = false
                guard let image else { return }
                busy = true
                Task {
                    defer { busy = false }
                    guard let data = await jpegData(for: image) else {
                        issue = "Impossibile elaborare lo scatto. Riprova."
                        return
                    }
                    issue = nil
                    await receive([data])
                }
            }.ignoresSafeArea()
        }
    }

    @concurrent private func jpegData(for image: UIImage) async -> Data? {
        image.jpegData(compressionQuality: 0.96)
    }

    private func openCamera() async {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            issue = "Fotocamera non disponibile. Puoi scegliere una foto dalla libreria."
            return
        }
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        let allowed: Bool
        if status == .notDetermined { allowed = await AVCaptureDevice.requestAccess(for: .video) }
        else { allowed = status == .authorized }
        if allowed { issue = nil; camera = true }
        else { issue = "Accesso alla fotocamera negato. Scegli una foto dalla libreria o abilita la fotocamera in Impostazioni." }
    }
}

private struct PhotoSourceTile: View {
    let title: String
    let systemImage: String
    let prominent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: systemImage).font(.title).frame(height: 34).accessibilityHidden(true)
            Spacer(minLength: 16)
            Text(title).font(.headline).multilineTextAlignment(.leading)
        }
        .foregroundStyle(prominent ? Color.onLoden : Color.ink)
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 138, alignment: .leading)
        .background(prominent ? Color.loden : Color.backdrop, in: .rect(cornerRadius: 24))
    }
}

struct Camera: UIViewControllerRepresentable {
    let finish: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(finish) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let finish: (UIImage?) -> Void
        init(_ finish: @escaping (UIImage?) -> Void) { self.finish = finish }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(nil) }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            finish(info[.originalImage] as? UIImage)
        }
    }
}

struct ReviewDraft: Identifiable {
    let id = UUID()
    let original: Data
    let preview: UIImage
    private(set) var cutout: Foreground.Proposal?
    private(set) var clipped: UIImage?
    var analysisFailed = false
    /// Nome, categoria e colore proposti guardando la foto.
    var suggested = Fields()

    /// Un elemento per ogni capo trovato. Se non ce n’è nessuno resta la foto intera; vuoto solo se la foto è illeggibile.
    @concurrent static func prepare(_ data: Data) async -> [Self] {
        guard let preview = Foreground.preview(data, pixels: 1250) else { return [] }
        do {
            let drafts = try await GarmentFinder.find(in: data).compactMap { found -> Self? in
                guard let photo = found.original == data ? preview : Foreground.preview(found.original, pixels: 1250) else { return nil }
                return Self(original: found.original, preview: photo, cutout: found.cutout,
                            clipped: Foreground.preview(found.cutout.png, pixels: 1250), suggested: found.fields)
            }
            return drafts.isEmpty ? [Self(original: data, preview: preview)] : drafts
        } catch {
            return [Self(original: data, preview: preview, analysisFailed: true)]
        }
    }

    /// La foto di un negozio: se qualcuno indossa il capo si ritaglia solo quello, non la persona.
    @concurrent static func prepare(_ data: Data, worn category: String) async -> [Self] {
        if let found = await GarmentFinder.worn(category, in: data), let preview = Foreground.preview(data, pixels: 1250) {
            return [Self(original: data, preview: preview, cutout: found.cutout, clipped: Foreground.preview(found.cutout.png, pixels: 1250), suggested: found.fields)]
        }
        return await prepare(data)
    }

    /// La bozza con il ritaglio ritoccato o girato. Nil se non si riesce a rifarlo.
    @concurrent func updated(mask: CGImage? = nil, quarterTurns: Int = 0) async -> Self? {
        guard let cutout, let next = cutout.rendered(from: original, mask: mask, rotation: cutout.rotation - Double(quarterTurns) * .pi / 2),
              let image = Foreground.preview(next.png, pixels: 1250) else { return nil }
        var draft = self
        draft.cutout = next
        draft.clipped = image
        return draft
    }

    func canSave(useCutout: Bool, confirmed: Bool) -> Bool {
        !useCutout || (clipped != nil && (cutout?.confidence != .needsReview || confirmed))
    }
}

struct Acquisition: View {
    /// Da dove cominciare subito, senza passare dall’elenco.
    enum Start { case photos, purchases }
    private enum Sheet: Identifiable {
        case photo(ReviewDraft), several(drafts: [ReviewDraft], waiting: [IncomingPhoto]), purchases, receipt, withoutPhoto
        var id: String {
            switch self {
            case .photo(let photo): return photo.id.uuidString
            case .several: return "several"
            case .purchases: return "purchases"
            case .receipt: return "receipt"
            case .withoutPhoto: return "draft"
            }
        }
    }
    var start: Start?
    let saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var started = false
    @State private var processing = false
    @State private var issue: String?
    @State private var sheet: Sheet?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PhotoSource(limit: 20, opensLibrary: start == .photos && !started) { photos in
                    // Più foto: i capi compaiono man mano nella schermata di revisione.
                    guard photos.count == 1, let photo = photos.first else {
                        issue = nil
                        sheet = .several(drafts: [], waiting: photos.map { IncomingPhoto(data: $0) })
                        return
                    }
                    processing = true
                    defer { processing = false }
                    let found = await ReviewDraft.prepare(photo)
                    issue = found.isEmpty ? "Formato non leggibile. Scegli un’altra immagine." : nil
                    if found.count == 1 { sheet = .photo(found[0]) }
                    else if !found.isEmpty { sheet = .several(drafts: found, waiting: []) }
                }
                Text("Puoi scegliere più foto, e in ogni foto possono esserci più capi: WARD. li separa, li ritaglia e propone nome, categoria e colore.")
                    .font(.footnote).foregroundStyle(Color.inkSecondary).fixedSize(horizontal: false, vertical: true)
                if processing { ProgressView("Cerco i capi nella foto").frame(maxWidth: .infinity) }
                if let issue { Notice(text: Text(issue)) }
                VStack(spacing: 0) {
                    row("Importa acquisti online", systemImage: "bag", beta: true) { sheet = .purchases }
                    Divider()
                    row("Scansiona scontrino", systemImage: "doc.viewfinder", beta: true) { sheet = .receipt }
                    Divider()
                    row("Aggiungi senza foto", systemImage: "hanger") { sheet = .withoutPhoto }
                }
            }.disabled(processing).padding(Metrics.margin)
        }
        // Il modello di Apple si scarica una volta sola: prima si comincia, prima è pronto.
        .task { await GarmentFinder.prepare() }
        .task {
            guard !started else { return }
            try? await Task.sleep(for: .seconds(0.7))
            guard !Task.isCancelled else { return }
            started = true
            if start == .purchases { sheet = .purchases }
        }
        .navigationTitle("Nuovo capo").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Chiudi", systemImage: "xmark") { dismiss() }.disabled(processing) }
        }
        .interactiveDismissDisabled(processing)
        .presentationDetents([.medium, .large])
        .sheet(item: $sheet) { destination in
            NavigationStack {
                switch destination {
                case .photo(let photo): Review(photo: photo, saved: finish)
                case .several(let drafts, let waiting): BatchReview(drafts: drafts, waiting: waiting, saved: finish)
                case .purchases: PurchaseSources(saved: finish)
                case .receipt: ReceiptCapture(saved: finish)
                case .withoutPhoto: DraftReview(articles: [ReceiptArticle()], isReceipt: false, saved: finish)
                }
            }
        }
    }

    private func row(_ title: String, systemImage: String, beta: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: systemImage).frame(width: 28).foregroundStyle(Color.loden).accessibilityHidden(true)
                Text(title).foregroundStyle(Color.ink)
                if beta { BetaBadge() }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.inkSecondary).accessibilityHidden(true)
            }.frame(minHeight: 56).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(beta ? title + " (Beta)" : title)
    }

    private func finish() { sheet = nil; saved() }
}

struct CropChoice: View {
    @Binding var photo: ReviewDraft
    @Binding var useCutout: Bool
    @Binding var confirmed: Bool
    @State private var retouching = false
    @State private var turning = false

    var body: some View {
        Picker("Foto da mostrare", selection: $useCutout) {
            Text("Originale").tag(false)
            Text("Ritaglio (Beta)").accessibilityLabel("Ritaglio automatico, beta").tag(true)
        }.pickerStyle(.segmented)
        if !useCutout {
            preview(photo.preview)
        } else if let cutout = photo.clipped {
            preview(cutout, floating: true)
            if photo.cutout?.mask != nil {
                HStack(spacing: 10) {
                    Button { retouching = true } label: {
                        Label("Ritocca", systemImage: "paintbrush.pointed").frame(maxWidth: .infinity, minHeight: 30)
                    }.accessibilityHint("Corregge a mano il bordo del ritaglio")
                    Button(action: turn) {
                        Label("Ruota", systemImage: "rotate.right").frame(maxWidth: .infinity, minHeight: 30)
                    }.disabled(turning)
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                .fullScreenCover(isPresented: $retouching) {
                    NavigationStack { CutoutEditor(draft: photo) { photo = $0; confirmed = true } }
                }
            }
            if photo.cutout?.confidence == .needsReview {
                Text("Il ritaglio è incerto. Controlla che mostri il capo oppure scegli Originale.")
                    .font(.callout)
                Toggle("Confermo il ritaglio", isOn: $confirmed)
            }
        } else {
            Text(photo.analysisFailed
                 ? "Analisi non riuscita. Scegli Originale per salvare la foto."
                 : "Nessun capo trovato. Per salvare questa foto, scegli Originale.")
                .font(.callout)
        }
    }

    private func turn() {
        turning = true
        Task {
            if let turned = await photo.updated(quarterTurns: 1) { photo = turned }
            turning = false
        }
    }

    private func preview(_ image: UIImage, floating: Bool = false) -> some View {
        Image(uiImage: image).resizable().scaledToFit()
            .garmentShadow(floating)
            .padding(floating ? 22 : 10).frame(maxWidth: .infinity, maxHeight: 340)
            .background(Color.backdrop, in: .rect(cornerRadius: 14)).accessibilityLabel("Anteprima fotografica")
    }
}

struct PhotoCompletion: View {
    let item: Garment
    /// Sostituisce la foto esistente invece di aggiungerne una al capo che non ce l’ha.
    var replacing = false
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    /// Riparte dalla foto già salvata e rifà solo il ritaglio.
    var recutting = false
    /// I capi trovati nella foto: di solito uno, altrimenti si sceglie quello giusto.
    @State private var found: [ReviewDraft] = []
    @State private var draft: ReviewDraft?
    @State private var useCutout = true
    @State private var confirmed = false
    @State private var busy = false
    @State private var issue: String?

    var body: some View {
        Form {
            if let draft {
                Section {
                    if found.count > 1 { garmentStrip }
                    CropChoice(photo: Binding(get: { self.draft ?? draft }, set: { self.draft = $0 }), useCutout: $useCutout, confirmed: $confirmed)
                } header: {
                    Text(found.count > 1 ? "Quale capo?" : "Foto del capo")
                }
                if !recutting { Button("Scegli un’altra foto") { self.draft = nil; found = []; issue = nil } }
                Button("Salva foto") {
                    busy = true
                    Task {
                        defer { busy = false }
                        do {
                            try await Archive.attachPhoto(to: item, original: draft.original, cutout: draft.cutout?.png,
                                                          useCutout: useCutout, replacing: replacing, context: context)
                            dismiss()
                        } catch { issue = "Impossibile salvare la foto. Riprova." }
                    }
                }.disabled(!draft.canSave(useCutout: useCutout, confirmed: confirmed))
            } else if !recutting {
                if replacing {
                    Text("La foto attuale resta finché non salvi quella nuova. L’etichetta non cambia.")
                        .font(.footnote).foregroundStyle(Color.inkSecondary).listRowBackground(Color.clear)
                }
                PhotoSource { photos in if let photo = photos.first { await analyze(photo) } }
            }
            if busy { ProgressView(draft == nil ? "Cerco il capo nella foto" : "Salvataggio") }
            if let issue { Notice(text: Text(issue)) }
        }
        .disabled(busy)
        .interactiveDismissDisabled(busy)
        .task {
            guard recutting, draft == nil, !busy else { return }
            let url = Archive.photos.appending(path: item.original)
            guard let photo = await Task.detached(operation: { try? Data(contentsOf: url) }).value else {
                issue = "La foto originale non è disponibile."
                return
            }
            await analyze(photo)
        }
        .navigationTitle(recutting ? "Rifai il ritaglio" : replacing ? "Sostituisci foto" : "Aggiungi foto")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() }.disabled(busy && draft != nil) } }
    }

    private var garmentStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(found) { option in
                    let selected = option.id == draft?.id
                    Button { draft = option; useCutout = true; confirmed = false } label: {
                        Image(uiImage: option.clipped ?? option.preview).resizable().scaledToFit().padding(8)
                            .frame(width: 76, height: 92).background(Color.backdrop, in: .rect(cornerRadius: 12))
                            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Color.loden : .clear, lineWidth: 2) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.suggested.name.isEmpty ? "Capo" : option.suggested.name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }.scrollIndicators(.hidden)
    }

    private func analyze(_ photo: Data) async {
        busy = true
        defer { busy = false }
        found = await ReviewDraft.prepare(photo)
        // Se la foto mostra più capi si parte da quello della stessa categoria.
        draft = found.first { !item.category.isEmpty && $0.suggested.category == item.category } ?? found.first
        useCutout = true
        confirmed = false
        issue = draft == nil ? "Foto illeggibile. Scegline un’altra." : nil
    }
}

struct Review: View {
    @State var photo: ReviewDraft
    let saved: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var fields: Fields
    @State private var useCutout = true
    @State private var confirmedCutout = false
    @State private var label: Data?
    @State private var labelPreview: UIImage?
    @State private var reading = false
    @State private var labelMessage: String?
    /// Ultimi dati compilati da soli: l’etichetta può sostituirli, quelli scritti a mano no.
    @State private var previousScan: Fields
    @State private var failed = false
    @State private var scanning = false
    @State private var discard = false
    @State private var saving = false

    init(photo: ReviewDraft, saved: @escaping () -> Void) {
        self.saved = saved
        _photo = State(initialValue: photo)
        _fields = State(initialValue: photo.suggested)
        _previousScan = State(initialValue: photo.suggested)
    }

    private var canSave: Bool {
        fields.valid && !reading && !saving && photo.canSave(useCutout: useCutout, confirmed: confirmedCutout)
    }

    var body: some View {
        Form {
            Section {
                CropChoice(photo: $photo, useCutout: $useCutout, confirmed: $confirmedCutout)
            } header: {
                Text("Foto del capo")
            }
            Section {
                if let labelPreview { preview(labelPreview) }
                if reading { ProgressView("Lettura dell’etichetta") }
                else {
                    Button(label == nil ? "Scansiona etichetta" : "Sostituisci etichetta", systemImage: "text.viewfinder") { scanning = true }
                }
                if let labelMessage { Text(labelMessage).font(.footnote) }
                else { Text("Puoi compilare i dati a mano.").font(.footnote).foregroundStyle(Color.inkSecondary) }
            } header: {
                Text("Etichetta facoltativa")
            }
            Section {
                MetadataFields(fields: $fields)
            } header: {
                Text("Dati del capo")
            } footer: {
                if photo.suggested.hasDetails {
                    Text("Nome, categoria e colore sono proposti guardando la foto: controllali.").foregroundStyle(Color.inkSecondary)
                }
            }
        }.disabled(saving)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Rivedi capo").navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Annulla") { discard = true }.disabled(saving) }
            ToolbarItem(placement: .confirmationAction) {
                if saving { ProgressView("Salvataggio") }
                else { Button("Salva") { save() }.disabled(!canSave) }
            }
        }
        .confirmationDialog("Abbandonare la bozza?", isPresented: $discard, titleVisibility: .visible) {
            Button("Scarta bozza", role: .destructive) { dismiss() }
            Button("Continua a modificare", role: .cancel) {}
        }
        .alert("Salvataggio non riuscito", isPresented: $failed) {
            Button("Riprova") { save() }
            Button("Torna alla bozza", role: .cancel) {}
        } message: { Text("La foto e i dati inseriti sono ancora disponibili.") }
        .sheet(isPresented: $scanning) {
            NavigationStack {
                ScrollView { PhotoSource { photos in
                    guard let bytes = photos.first else { return }
                    scanning = false
                    reading = true
                    defer { reading = false }
                    let (image, lines) = await Task.detached {
                        (Foreground.preview(bytes, pixels: 1000), (try? GarmentLabel.read(bytes)) ?? [])
                    }.value
                    guard let image else { labelMessage = "Foto illeggibile. Riprova o compila a mano."; return }
                    label = bytes
                    labelPreview = image
                    let hints = GarmentLabel.suggestions(lines)
                    GarmentLabel.apply(hints, replacing: previousScan, to: &fields)
                    // Dove l’etichetta non dice nulla resta la proposta presa dalla foto.
                    if fields.color == "Non specificato" { fields.color = photo.suggested.color }
                    previousScan = hints
                    labelMessage = lines.isEmpty
                        ? "Testo non riconosciuto. Puoi compilare i dati a mano."
                        : "Controlla i dati dell’etichetta e completa i campi mancanti."
                }.padding(Metrics.margin) }
                .navigationTitle("Foto etichetta").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annulla") { scanning = false } } }
            }.presentationDetents([.medium, .large])
        }
    }

    private func preview(_ image: UIImage) -> some View {
        Image(uiImage: image).resizable().scaledToFit().padding(10).frame(maxWidth: .infinity, maxHeight: 320)
            .background(Color.backdrop, in: .rect(cornerRadius: 14)).accessibilityLabel("Anteprima fotografica")
    }
    private func save() {
        guard canSave else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await Archive.insert(id: photo.id, fields: fields, original: photo.original,
                                         cutout: photo.cutout?.png, label: label, useCutout: useCutout,
                                         container: context.container)
                saved()
            } catch { failed = true }
        }
    }
}
