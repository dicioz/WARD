import AVFoundation
import PhotosUI
import SwiftData
import SwiftUI
import VisionKit

struct ReceiptCapture: View {
    let saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var documentCamera = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var busy = false
    @State private var issue: String?
    @State private var articles: [ReceiptArticle] = []
    @State private var reviewing = false

    var body: some View {
        Group {
            if reviewing {
                DraftReview(articles: articles, isReceipt: true, saved: saved)
            } else {
                Form {
                    Section {
                        if VNDocumentCameraViewController.isSupported {
                            Button("Scansiona con la fotocamera", systemImage: "doc.viewfinder") {
                                Task { await openCamera() }
                            }
                        }
                        PhotosPicker(selection: $selectedPhoto, matching: .images, preferredItemEncoding: .current) {
                            Label("Scegli una foto dello scontrino", systemImage: "photo.on.rectangle")
                        }
                        Button("Inserisci righe a mano", systemImage: "pencil") {
                            articles = [ReceiptArticle()]
                            reviewing = true
                        }
                    } footer: {
                        Text("Può sbagliare: controlla i capi trovati prima di salvarli.").foregroundStyle(Color.inkSecondary)
                    }
                    if busy { ProgressView("Lettura dello scontrino") }
                    if let issue { Notice(text: Text(issue)) }
                }
                .disabled(busy)
                .navigationTitle("Scontrino (Beta)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } }
                    if !type.isAccessibilitySize {
                        ToolbarItem(placement: .principal) { receiptTitle }
                    }
                }
            }
        }
        .task(id: selectedPhoto) {
            guard let selectedPhoto else { return }
            busy = true
            defer { self.selectedPhoto = nil; busy = false }
            guard let data = try? await selectedPhoto.loadTransferable(type: Data.self) else {
                if !Task.isCancelled { issue = "Impossibile leggere la foto. Prova con un’altra immagine." }
                return
            }
            await read([data])
        }
        .fullScreenCover(isPresented: $documentCamera) {
            ReceiptCamera { result in
                documentCamera = false
                switch result {
                case .success(let pages):
                    if let pages {
                        busy = true
                        Task {
                            defer { busy = false }
                            let data = await encode(pages)
                            await read(data)
                        }
                    }
                case .failure:
                    issue = "Scansione non riuscita. Riprova o scegli una foto."
                }
            }.ignoresSafeArea()
        }
    }

    private var receiptTitle: some View {
        HStack(spacing: 6) {
            Text("Scontrino").font(.headline)
            BetaBadge()
        }
        .foregroundStyle(Color.ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scontrino (Beta)")
        .accessibilityAddTraits(.isHeader)
    }

    private func openCamera() async {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        let allowed = status == .notDetermined ? await AVCaptureDevice.requestAccess(for: .video) : status == .authorized
        if allowed { issue = nil; documentCamera = true }
        else { issue = "Fotocamera non autorizzata. Puoi scegliere una foto dalla libreria." }
    }

    @concurrent private func encode(_ pages: [UIImage]) async -> [Data] {
        pages.compactMap { $0.jpegData(compressionQuality: 0.94) }
    }

    private func read(_ pages: [Data]) async {
        let found = await ReceiptOCR.read(pages)
        guard !Task.isCancelled else { return }
        if found.isEmpty { issue = "Nessun articolo riconosciuto. Riprova oppure inserisci le righe a mano." }
        else { articles = found; reviewing = true }
    }
}

private struct ReceiptCamera: UIViewControllerRepresentable {
    let finish: (Result<[UIImage]?, Error>) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController()
        camera.delegate = context.coordinator
        return camera
    }
    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let finish: (Result<[UIImage]?, Error>) -> Void
        init(finish: @escaping (Result<[UIImage]?, Error>) -> Void) { self.finish = finish }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            finish(.success((0..<scan.pageCount).map { scan.imageOfPage(at: $0) }))
        }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { finish(.success(nil)) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: any Error) {
            finish(.failure(error))
        }
    }
}

struct DraftReview: View {
    @State var articles: [ReceiptArticle]
    let isReceipt: Bool
    let saved: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var failed = false

    private var selected: [ReceiptArticle] { articles.filter(\.selected) }

    var body: some View {
        Form {
            if isReceipt {
                BetaNote(text: "Può sbagliare: controlla nomi, taglie e prezzi.")
                Section {
                    ForEach($articles) { $article in
                        Toggle(isOn: $article.selected) {
                            Text(article.title).foregroundStyle(Color.ink)
                            let details = [article.receipt.code, article.fields.size, article.receipt.price].filter { !$0.trimmed.isEmpty }
                            if !details.isEmpty {
                                Text(details.joined(separator: " · ")).font(.footnote).foregroundStyle(Color.inkSecondary)
                            }
                        }
                        NavigationLink("Modifica e cerca online") {
                            Form {
                                Section {
                                    MetadataFields(fields: $article.fields)
                                } header: {
                                    Text("Dati del capo")
                                }
                                Section {
                                    ReceiptFields(receipt: $article.receipt, fields: article.fields)
                                } header: {
                                    Text("Scontrino e scheda online")
                                }
                            }
                                .navigationTitle(article.title)
                        }.accessibilityLabel("Modifica \(article.title) e cerca online")
                    }
                    Button("Aggiungi una riga", systemImage: "plus") {
                        articles.append(ReceiptArticle(receipt: ReceiptDetails(store: articles.first?.receipt.store ?? "")))
                    }
                } header: {
                    Text("Articoli da salvare")
                } footer: {
                    Text(articles.contains(where: \.selected)
                         ? "Controlla i capi riconosciuti e deseleziona quelli che non vuoi salvare. Se ne manca uno, aggiungi una riga."
                         : "Nessun capo riconosciuto con certezza. Seleziona solo le righe che sono davvero capi.")
                        .foregroundStyle(Color.inkSecondary)
                }
            } else {
                Section {
                    if let article = $articles.first { MetadataFields(fields: article.fields) }
                } header: {
                    Text("Dati del capo")
                }
            }
            Section {
                Button("Salva e completa dopo", systemImage: "tray.and.arrow.down") {
                    do { try Archive.insertDrafts(selected, context: context); saved() }
                    catch { failed = true }
                }.disabled(selected.isEmpty || !selected.allSatisfy(\.canSave))
            } footer: {
                Text("Potrai aggiungere foto e dati dal Guardaroba, nella lista Da completare.")
                    .foregroundStyle(Color.inkSecondary)
            }
        }
        .navigationTitle(isReceipt ? "Rivedi scontrino" : "Nuovo capo senza foto")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } } }
        .alert("Salvataggio non riuscito", isPresented: $failed) { Button("OK") {} }
    }
}

struct ReceiptFields: View {
    @Binding var receipt: ReceiptDetails
    let fields: Fields

    var body: some View {
        TextField("Negozio", text: $receipt.store).foregroundStyle(Color.ink)
        TextField("Codice articolo", text: $receipt.code).autocorrectionDisabled().foregroundStyle(Color.ink)
        TextField("Prezzo sullo scontrino", text: $receipt.price).foregroundStyle(Color.ink)
        if let search = receipt.searchURL(name: fields.name, brand: fields.brand) {
            Link(destination: search) { Label("Cerca online", systemImage: "magnifyingglass") }
        }
        TextField("Link della scheda prodotto", text: $receipt.page)
            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            .foregroundStyle(Color.ink)
        if !receipt.page.trimmed.isEmpty && receipt.pageURL == nil {
            Notice(text: Text("Incolla un indirizzo web completo."))
        } else if let page = receipt.pageURL {
            Link(destination: page) { Label("Apri la scheda prodotto", systemImage: "arrow.up.right") }
        }
    }
}
