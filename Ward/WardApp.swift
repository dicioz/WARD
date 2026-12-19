import SwiftUI
import SwiftData

@main struct WardApp: App {
    @State private var container: ModelContainer?
    @State private var opening = false
    @State private var failed = false
    /// Un’email o un PDF d’ordine aperto con WARD. da un’altra app.
    @State private var file: PurchaseFile?

    init() { PaperAppearance.apply() }

    var body: some Scene {
        WindowGroup {
            Group {
                if let container { WardTabs(file: $file).modelContainer(container) }
                else if failed {
                    ContentUnavailableView {
                        Label("Archivio non disponibile", systemImage: "externaldrive.badge.exclamationmark")
                    } description: {
                        Text("WARD. non riesce ad aprire i tuoi dati, che non sono stati modificati. Controlla che l’iPhone abbia spazio libero e riprova.")
                    } actions: { Button("Riprova") { failed = false } }
                } else { ProgressView("Apertura archivio").task { await open() } }
            }.environment(\.locale, Locale(identifier: "it")).tint(.loden)
                .onOpenURL { file = PurchaseFile(opening: $0) }
        }
    }
    private func open() async {
        guard !opening, container == nil else { return }
        opening = true
        defer { opening = false }
        do {
            let ready = try await Archive.open()
            ready.mainContext.autosaveEnabled = false
            container = ready
        } catch { failed = true }
    }
}

private struct NewGarment: Identifiable {
    let id = UUID()
    var start: Acquisition.Start?
}

enum Destination { case wardrobe, outfits, advice, diary }

struct WardTabs: View {
    @Binding var file: PurchaseFile?
    @State private var opened: PurchaseFile?
    @Query(sort: \Garment.created, order: .reverse) private var items: [Garment]
    @Query private var profiles: [Profile]
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Preferences.liveWeather) private var liveWeatherEnabled = false
    @AppStorage(Preferences.welcomeSeen) private var welcomeSeen = false
    @StateObject private var seasonLocation = SeasonLocation()
    @State private var conversation = AssistantConversation()
    @State private var tab = Destination.wardrobe
    @State private var reset = UUID()
    /// Cambia solo quando si eliminano tutti i dati: le altre schede ripartono da capo.
    @State private var session = UUID()
    @State private var adding: NewGarment?
    @State private var presenting = false
    /// Resta vero finché la presentazione non è del tutto chiusa: solo allora si può aprire un’altra scheda.
    @State private var covered = false
    @State private var firstStep = FirstStep.later
    @State private var previewingSample = false
    @AppStorage(Preferences.sampleWardrobe) private var sampleWardrobe = false

    var body: some View {
        TabView(selection: $tab) {
            Tab("Guardaroba", systemImage: "hanger", value: .wardrobe) {
                NavigationStack { Wardrobe(add: add, erased: startOver, replay: present, items: items, profile: profiles.first) }.id(reset)
            }
            Tab("Outfit", systemImage: "tshirt", value: .outfits) {
                NavigationStack { SavedOutfitsView(add: add) }.id(session)
            }
            Tab("Consigli", systemImage: "text.bubble", value: .advice) {
                WardrobeAssistantView(items: items, profile: profiles.first, location: seasonLocation,
                                      liveWeatherEnabled: $liveWeatherEnabled, add: add,
                                      conversation: conversation)
            }
            Tab("Diario", systemImage: "calendar", value: .diary) {
                NavigationStack { WearDiaryView(add: add) }.id(session)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .environment(\.profileActions, ProfileActions(erased: startOver, replay: present))
        .environment(\.pairGarment, { garment in
            conversation.pair(with: garment)
            tab = .advice
        })
        .sheet(item: $adding) { new in
            NavigationStack {
                Acquisition(start: new.start) {
                    adding = nil
                    reset = UUID()
                    tab = .wardrobe
                }
            }
        }
        .sheet(item: $opened) { file in
            NavigationStack {
                PurchaseFileImport(file: file) {
                    opened = nil
                    reset = UUID()
                    tab = .wardrobe
                }
            }
        }
        .sheet(isPresented: $previewingSample) {
            ScrollView { SampleWardrobeView(preview: true) { previewingSample = false } }.background(Color.surface)
        }
        .task(id: covered ? nil : file?.id) {
            guard let file, !covered else { return }
            // Una scheda già aperta deve chiudersi prima di mostrarne un’altra.
            if adding != nil || opened != nil || previewingSample {
                adding = nil
                previewingSample = false
                opened = nil
                try? await Task.sleep(for: .seconds(0.7))
            }
            opened = file
            self.file = nil
        }
        .fullScreenCover(isPresented: $presenting, onDismiss: followFirstStep) {
            Presentation(liveWeatherEnabled: $liveWeatherEnabled, location: seasonLocation) { step in
                firstStep = step
                welcomeSeen = true
                presenting = false
            }
        }
        // Chi ha già dei capi, per esempio dopo un aggiornamento, non vede la presentazione.
        .onAppear {
            guard items.isEmpty, !welcomeSeen || Archive.isTrial else { return }
            sampleWardrobe = false
            present()
        }
        .onChange(of: items.isEmpty, initial: true) { _, empty in
            guard !empty else { return }
            welcomeSeen = true
            sampleWardrobe = false
        }
        .task(id: liveWeatherEnabled) {
            if liveWeatherEnabled { seasonLocation.request(prompt: false) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, liveWeatherEnabled { seasonLocation.request(prompt: false) }
        }
    }

    private func add() { adding = NewGarment() }

    private func present() {
        firstStep = .later
        covered = true
        presenting = true
    }

    /// Mette in pratica la scelta finale quando la presentazione è chiusa. Un file aperto con WARD. ha la precedenza.
    private func followFirstStep() {
        covered = false
        guard file == nil else { return }
        switch firstStep {
        case .purchases: adding = NewGarment(start: .purchases)
        case .photos: adding = NewGarment(start: .photos)
        case .sample:
            if items.isEmpty { sampleWardrobe = true; tab = .wardrobe } else { previewingSample = true }
        case .later: break
        }
    }

    private func startOver() {
        conversation = AssistantConversation()
        reset = UUID()
        session = UUID()
        tab = .wardrobe
    }
}
