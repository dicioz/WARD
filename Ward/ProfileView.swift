import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct ProfileView: View {
    /// Chiamata dopo l’eliminazione di tutti i dati, per riportare l’app all’inizio.
    let erased: () -> Void
    /// Chiamata prima di chiudere il Profilo per rivedere la presentazione.
    let replay: () -> Void
    @Query private var profiles: [Profile]
    @Query private var items: [Garment]
    @Query private var outfits: [SavedOutfit]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Preferences.lastBackup) private var lastBackup = 0.0
    @State private var editing = false
    @State private var name = ""
    @State private var preparing = false
    @State private var copy: BackupFile?
    @State private var restoring = false
    @State private var confirmErase = false
    @State private var failure: String?

    var body: some View {
        Form {
            Section {
                if let profile = profiles.first {
                    Button { name = profile.name; editing = true } label: {
                        LabeledContent("Nome") {
                            Text(profile.name.isEmpty ? "Aggiungi" : profile.name)
                        }.foregroundStyle(Color.ink)
                    }.accessibilityHint("Modifica il nome")
                }
                LabeledContent("Capi", value: String(items.count))
                LabeledContent("Outfit salvati", value: String(outfits.count))
            } header: {
                Wordmark().textCase(nil).frame(maxWidth: .infinity).padding(.bottom, 16)
            }
            Section {
                NavigationLink { StyleView() } label: { Label("Il tuo stile", systemImage: "chart.bar.xaxis") }
                    .disabled(preparing)
                    .accessibilityIdentifier("profile.style")
            }
            Section {
                Button(action: makeCopy) {
                    HStack {
                        Label("Crea una copia", systemImage: "square.and.arrow.up")
                        Spacer()
                        if preparing { ProgressView() }
                    }
                }.disabled(preparing || items.isEmpty)
                Button("Ripristina da una copia", systemImage: "arrow.counterclockwise") { restoring = true }
                    .disabled(preparing)
            } header: {
                Text("I tuoi dati")
            } footer: {
                Text("Capi e foto stanno solo su questo iPhone e non entrano nel backup di iCloud. Salva ogni tanto una copia in File o sul computer: contiene capi, foto, outfit e diario.\n\(lastCopy)")
            }
            Section {
                DisclosureGroup("Cosa esce dall’iPhone") {
                    Text("Niente account e nessun tracciamento. Foto, capi, diario e messaggi della chat restano qui, anche quando WARD. cerca i capi nelle tue foto. La prima volta iOS scarica da Apple il modello che li ritaglia: scarica soltanto, non invia foto.\n\nSe attivi il meteo in tempo reale, la posizione approssimativa va a Open-Meteo per ricevere le previsioni. Se tocchi Cerca online, si apre il browser con marca, negozio e codice del capo.\n\nSe importi gli acquisti online, WARD. apre il sito del negozio come farebbe Safari e scarica le foto dei capi che scegli. Se colleghi Gmail, le email d’ordine si leggono direttamente da Google su questo iPhone, in sola lettura: la password per le app resta nel Portachiavi.")
                        .font(.subheadline).foregroundStyle(Color.inkSecondary)
                }
                Button("Rivedi la presentazione", systemImage: "play.rectangle") { replay(); dismiss() }
                    .disabled(preparing).accessibilityIdentifier("profile.replay")
                LabeledContent("Versione", value: Bundle.main.version)
            }
            Section {
                Button("Elimina tutti i miei dati", role: .destructive) { confirmErase = true }.disabled(preparing)
            }
        }
        .navigationTitle("Profilo").navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(preparing)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Chiudi", systemImage: "xmark") { dismiss() }.disabled(preparing) }
        }
        .alert("Il tuo nome", isPresented: $editing) {
            TextField("Nome", text: $name).textContentType(.givenName)
            Button("Annulla", role: .cancel) {}
            Button("Salva") {
                profiles.first?.name = name.trimmed
                do { try context.save() } catch { context.rollback(); failure = "Salvataggio non riuscito" }
            }
        }
        .alert("Eliminare tutti i tuoi dati?", isPresented: $confirmErase) {
            Button("Elimina tutto", role: .destructive, action: erase)
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Capi, foto, outfit e diario saranno eliminati da questo iPhone. Non si può annullare: se vuoi conservarli, crea prima una copia.")
        }
        .sheet(item: $copy, onDismiss: Backup.discardTemporaryFiles) { file in
            ShareSheet(file: file.url) { saved in
                if saved { lastBackup = Date.now.timeIntervalSince1970 }
                copy = nil
            }.presentationDetents([.medium, .large]).ignoresSafeArea()
        }
        .backupImporter(isPresented: $restoring)
        .failureAlert($failure)
    }

    private var lastCopy: String {
        guard lastBackup > 0 else { return "Non hai ancora creato una copia." }
        let day = Date(timeIntervalSince1970: lastBackup).formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "it")))
        return "Ultima copia: \(day)."
    }

    private func makeCopy() {
        preparing = true
        Task {
            defer { preparing = false }
            do { copy = BackupFile(url: try await Backup.create(container: context.container)) }
            catch { failure = "Copia non riuscita. Controlla che l’iPhone abbia spazio libero." }
        }
    }

    private func erase() {
        do {
            try Archive.eraseAll(context: context)
            Imaging.forgetAll()
            // Nella prova del primo avvio l’archivio è separato: accessi e preferenze veri non si toccano.
            if !Archive.isTrial {
                MailAccount.forget()
                ShopBrowser.forgetVisits()
                for key in [Preferences.lastBackup, Preferences.liveWeather] { UserDefaults.standard.removeObject(forKey: key) }
            }
            dismiss()
            erased()
        } catch { failure = "Eliminazione non riuscita" }
    }
}

enum Preferences {
    static let lastBackup = "lastBackup"
    static let liveWeather = "liveWeatherEnabled"
    static let welcomeSeen = "welcomeSeen"
    /// L’armadio di esempio è solo questo interruttore: i suoi capi non sono mai salvati.
    static let sampleWardrobe = "sampleWardrobe"
}

private struct BackupFile: Identifiable {
    let url: URL
    var id: URL { url }
}

private extension Bundle {
    var version: String {
        let version = infoDictionary?["CFBundleShortVersionString"] as? String ?? "–"
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "–"
        return "\(version) (\(build))"
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let file: URL
    let finish: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, completed, _, _ in
            // Chiudere un’azione interna lascia aperto il foglio: si esce solo a copia salvata.
            if completed { finish(true) }
        }
        return sheet
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Scelta del file, ripristino e messaggio con il risultato.
private struct BackupImporter: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(\.modelContext) private var context
    @State private var working = false
    @State private var result: String?

    func body(content: Content) -> some View {
        content
            .disabled(working)
            .interactiveDismissDisabled(working)
            .overlay {
                if working {
                    ProgressView("Ripristino in corso").padding(24).glassEffect(.regular, in: .rect(cornerRadius: 24))
                }
            }
            .fileImporter(isPresented: $isPresented, allowedContentTypes: [.appleArchive]) { choice in
                switch choice {
                case .success(let file): restore(file)
                case .failure: result = "Impossibile aprire il file."
                }
            }
            .failureAlert($result)
    }

    private func restore(_ file: URL) {
        working = true
        Task {
            defer { working = false }
            do { result = describe(try await Backup.restore(from: file, container: context.container)) }
            catch Backup.Failure.notABackup { result = "Questo file non è una copia di WARD." }
            catch Backup.Failure.newerVersion { result = "La copia viene da una versione più recente di WARD. Aggiorna l’app e riprova." }
            catch { result = "Ripristino non riuscito: il file è rovinato o manca spazio. Il tuo guardaroba non è cambiato." }
        }
    }

    private func describe(_ summary: Backup.Summary) -> String {
        guard summary.garments + summary.outfits + summary.days > 0 else { return "Tutto il contenuto della copia è già nel guardaroba." }
        var parts: [String] = []
        if summary.garments > 0 { parts.append(summary.garments == 1 ? "1 capo" : "\(summary.garments) capi") }
        if summary.outfits > 0 { parts.append("\(summary.outfits) outfit") }
        if summary.days > 0 { parts.append(summary.days == 1 ? "1 voce del diario" : "\(summary.days) voci del diario") }
        return "Ripristino completato: " + parts.formatted(.list(type: .and).locale(Locale(identifier: "it"))) + "."
    }
}

extension View {
    func backupImporter(isPresented: Binding<Bool>) -> some View { modifier(BackupImporter(isPresented: isPresented)) }
}
