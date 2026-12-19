import SwiftUI
import SwiftData

@MainActor @Observable
final class AssistantConversation {
    fileprivate var draft = ""
    fileprivate var turns: [Turn] = []
    fileprivate var dialogue = OutfitDialogue()
    fileprivate var pending: UUID?
    /// Il capo scelto dalla sua scheda: resta in ogni proposta finché non si chiede altro.
    fileprivate var focus: [GarmentFact] = []

    fileprivate enum Reply {
        case question(OutfitDialogue.Question)
        case outfits(Recommendation)
        case text(String)
        case garments(String, [UUID])
    }

    fileprivate struct Recommendation {
        let query: OutfitQueryContext
        let weather: WeatherSlotSummary
        let outfits: [AskedOutfit]
        let calendar: Calendar
        /// Capi di cui la persona ha chiesto l’abbinamento.
        var paired: [GarmentFact] = []
    }

    fileprivate struct Turn: Identifiable {
        let id = UUID()
        let message: String
        var reply: Reply?
        /// Il capo da abbinare, quando la richiesta arriva dal pulsante nella sua scheda.
        var pairing: UUID? = nil
    }

    fileprivate var lastRecommendation: Recommendation? {
        turns.reversed().lazy.compactMap { if case .outfits(let value) = $0.reply { value } else { nil } }.first
    }

    fileprivate var shownOutfits: Set<Set<UUID>> {
        Set(turns.flatMap { turn -> [Set<UUID>] in
            if case .outfits(let value) = turn.reply { value.outfits.map { Set($0.id) } } else { [] }
        })
    }

    /// Chiede gli abbinamenti per un capo preciso. Una risposta ancora in corso viene lasciata.
    func pair(with garment: Garment) {
        if let pending, let index = turns.firstIndex(where: { $0.id == pending }), turns[index].reply == nil {
            turns[index].reply = .text("Richiesta interrotta.")
        }
        let name = garment.title.prefix(1).lowercased() + garment.title.dropFirst()
        let turn = Turn(message: "Cosa abbino a \(name)?", pairing: garment.uuid)
        turns.append(turn)
        draft = ""
        pending = turn.id
    }

    /// Gli ultimi scambi in forma di testo, per le domande che continuano il discorso.
    fileprivate var history: [WardrobeChat.Exchange] {
        turns.compactMap { turn in
            let text: String
            switch turn.reply {
            case .question(let question): text = question.text
            case .outfits(let value): text = "Ho proposto: " + value.outfits.map(\.title).joined(separator: "; ")
            case .text(let value), .garments(let value, _): text = value
            case nil: return nil
            }
            return .init(message: turn.message, reply: text)
        }
    }
}

struct WardrobeAssistantView: View {
    let items: [Garment]
    var profile: Profile? = nil
    @ObservedObject var location: SeasonLocation
    @Binding var liveWeatherEnabled: Bool
    let add: () -> Void
    @Bindable var conversation: AssistantConversation

    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var composing: Bool
    @State private var showWeatherSettings = false
    private var prompts: [String] {
        ["Domani mattina in ufficio, qualcosa di comodo",
         "Stasera cena fuori alle 20:30",
         "Cosa non indosso da più tempo?",
         LocalOutfitModel.isAvailable ? "Come si lava un maglione di lana?" : "Quali capi indosso di più?"]
    }

    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        header.padding(.horizontal, -Metrics.margin)
                        title
                        Text("Aggiungi un capo per ricevere un primo abbinamento.").foregroundStyle(Color.inkSecondary)
                        Button("Aggiungi un capo", action: add).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Metrics.margin)
                } else {
                    transcript.safeAreaBar(edge: .bottom, spacing: 0) { composer }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.surface)
            // Il titolo serve solo al pulsante Indietro: la testata è quella delle altre pagine.
            .navigationTitle("Consigli")
            .toolbarVisibility(.hidden, for: .navigationBar)
            .sheet(isPresented: $showWeatherSettings) {
                WeatherEditor(profile: profile, location: location, liveWeatherEnabled: $liveWeatherEnabled)
            }
            .onDisappear { composing = false }
            .task(id: conversation.pending) {
                guard let pending = conversation.pending, let turn = conversation.turns.last, turn.id == pending else { return }
                await answer(turn)
            }
        }
        .environment(\.pairClosesDetail, true)
    }

    /// Testata della rivista, come nelle altre pagine: meteo a sinistra, Profilo a destra.
    private var header: some View {
        Masthead {
            Button { showWeatherSettings = true } label: { MastheadIcon(systemImage: "cloud.sun") }
                .buttonStyle(.plain)
                .accessibilityLabel("Impostazioni meteo")
        } trailing: {
            ProfileCircle()
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle("Consigli").accessibilityIdentifier("assistant.title")
            Overline("Beta · può sbagliare").frame(minHeight: 44, alignment: .leading)
        }.padding(.top, 6)
    }

    private var transcript: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 30) {
                    VStack(alignment: .leading, spacing: 0) {
                        header
                        title.padding(.horizontal, Metrics.margin)
                    }.padding(.bottom, -24)
                    if conversation.turns.isEmpty { introduction }
                    ForEach(conversation.turns) { turn in
                        VStack(alignment: .leading, spacing: 18) {
                            Text(turn.message)
                                .foregroundStyle(Color.ink)
                                .padding(.horizontal, 16).padding(.vertical, 11)
                                .background(Color.backdrop, in: .rect(cornerRadius: 20))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .padding(.leading, 60).padding(.trailing, Metrics.margin)
                            switch turn.reply {
                            case .question(let question):
                                clarification(question, isLatest: turn.id == conversation.turns.last?.id)
                                    .padding(.horizontal, Metrics.margin)
                            case .outfits(let recommendation):
                                replyView(recommendation)
                            case .text(let text):
                                answerText(text).padding(.horizontal, Metrics.margin)
                            case .garments(let text, let ids):
                                garmentList(text, ids: ids).padding(.horizontal, Metrics.margin)
                            case nil:
                                ProgressView("Leggo la richiesta").padding(.horizontal, Metrics.margin)
                            }
                        }
                        // Il punto a cui scorrere sta più in alto del messaggio: così la testata fissa non lo copre.
                        .background(alignment: .top) {
                            Color.clear.frame(height: 1).alignmentGuide(.top) { _ in 64 }.id(turn.id)
                        }
                    }
                }.padding(.bottom, 12)
            }
            .pinnedMasthead { header }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.top)
            .onChange(of: conversation.pending) { _, value in
                if let id = value ?? conversation.turns.last?.id {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { reader.scrollTo(id, anchor: .top) }
                }
            }
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(introductionText).foregroundStyle(Color.inkSecondary).padding(.bottom, 12)
            if let limit { Notice(text: Text(limit)).padding(.bottom, 18) }
            SectionTitle("Prova a chiedere").padding(.top, 12).padding(.bottom, 12)
            VStack(spacing: 8) {
                ForEach(prompts, id: \.self) { example in
                    Button { submit(example) } label: {
                        HStack(spacing: 12) {
                            Text(example).foregroundStyle(Color.ink).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.inkSecondary).accessibilityHidden(true)
                        }
                        .padding(.horizontal, 16).frame(minHeight: 56)
                        .background(Color.backdrop, in: .rect(cornerRadius: 18))
                        .contentShape(.rect(cornerRadius: 18))
                    }.buttonStyle(TileButtonStyle())
                }
            }.padding(.bottom, 8)
            if !liveWeatherEnabled {
                Button("Usa il meteo in tempo reale", systemImage: "cloud.sun") { showWeatherSettings = true }
                    .frame(minHeight: 54)
            }
        }.padding(.horizontal, Metrics.margin)
    }

    private var introductionText: String {
        "Dimmi dove vai, quando e cosa preferisci: ti propongo un outfit con i tuoi capi. "
            + (LocalOutfitModel.isAvailable ? "Puoi anche chiedermi del tuo guardaroba o di qualsiasi altro argomento. " : "Puoi anche chiedermi del tuo guardaroba. ")
            + "I messaggi restano su questo iPhone."
    }

    /// Perché la chat libera non è disponibile, e che cosa può fare la persona.
    private var limit: String? {
        switch LocalOutfitModel.status {
        case .ready: nil
        case .turnedOff: "Per le domande libere attiva Apple Intelligence in Impostazioni. Outfit e ricerche tra i capi funzionano già."
        case .preparing: "Apple Intelligence si sta ancora preparando su questo iPhone. Intanto puoi chiedere outfit e cercare tra i capi."
        case .unsupported: "Questo iPhone non supporta le domande libere con Apple Intelligence. Outfit e ricerche tra i capi funzionano comunque."
        }
    }

    private var composer: some View {
        let empty = conversation.draft.trimmed.isEmpty
        return HStack(alignment: .bottom, spacing: 8) {
            TextField("Chiedi o scrivi dove vai", text: $conversation.draft, axis: .vertical)
                .lineLimit(1...4)
                .focused($composing)
                .padding(.leading, 18).padding(.vertical, 13)
                .accessibilityIdentifier("wardrobe.assistant.message")
            Button { submit(conversation.draft) } label: {
                Image(systemName: "arrow.up").font(.body.weight(.semibold))
                    .foregroundStyle(empty ? Color.inkSecondary : Color.onLoden)
                    .frame(width: 38, height: 38)
                    .background(empty ? Color.ink.opacity(0.08) : Color.loden, in: .circle)
                    .padding(5)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Invia")
            .disabled(conversation.pending != nil || empty)
            .accessibilityIdentifier("wardrobe.assistant.send")
        }
        .glassEffect(.paper.interactive(), in: .rect(cornerRadius: 25))
        .padding(.horizontal, Metrics.margin)
        .padding(.vertical, 8)
    }

    private func clarification(_ question: OutfitDialogue.Question, isLatest: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(question.text)
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("wardrobe.assistant.clarification")
            if isLatest {
                Button("Fai tu") { submit("Fai tu") }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
                    .accessibilityHint("Ricevi gli abbinamenti con i dettagli già forniti")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func answerText(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(Color.ink)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("wardrobe.assistant.answer")
    }

    private func garmentList(_ text: String, ids: [UUID]) -> some View {
        let found = items.resolving(ids)
        return VStack(alignment: .leading, spacing: 12) {
            answerText(text)
            VStack(spacing: 0) {
                ForEach(found.prefix(6)) { item in
                    NavigationLink { Detail(item: item) } label: { GarmentRow(item: item).padding(.vertical, 10) }
                        .buttonStyle(.plain)
                    Divider()
                }
            }
            if found.count > 6 {
                Text(found.count == 7 ? "E un altro capo." : "E altri \(found.count - 6) capi.").font(.subheadline).foregroundStyle(Color.inkSecondary)
            }
        }
    }

    private func replyView(_ reply: AssistantConversation.Recommendation) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(reply.query.timeLabel(calendar: reply.calendar).capitalizedFirst).font(.serif(.title3)).foregroundStyle(Color.ink)
                    if !reply.paired.isEmpty {
                        Text("Con " + reply.paired.map(\.title).joined(separator: ", ")).foregroundStyle(Color.ink)
                    }
                    Text(reply.weather.description(for: reply.query.window, calendar: reply.calendar)).foregroundStyle(Color.ink)
                    Text(reply.weather.source.rawValue).font(.footnote).foregroundStyle(Color.inkSecondary)
                    if reply.query.destination != nil, reply.weather.source == .seasonal {
                        Text("Stima stagionale di riferimento per la destinazione. Gli orari seguono il fuso dell’iPhone.")
                            .font(.footnote).foregroundStyle(Color.inkSecondary)
                    }
                    if let note = reply.query.timeNote {
                        Text(note).font(.footnote).foregroundStyle(Color.inkSecondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("wardrobe.assistant.weather")
                if reply.weather.source.usesLiveWeather { LiveWeatherCredit() }
                if reply.outfits.isEmpty {
                    Text("Con queste preferenze non ho trovato capi da abbinare. Prova a cambiare colore o a togliere un vincolo.")
                        .foregroundStyle(Color.ink)
                }
            }.padding(.horizontal, Metrics.margin)
            ForEach(reply.outfits) { AssistantOutfitCard(option: $0, items: items) }
        }
    }

    private func submit(_ message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, conversation.pending == nil else { return }
        let turn = AssistantConversation.Turn(message: trimmed)
        conversation.turns.append(turn)
        conversation.draft = ""
        composing = false
        conversation.pending = turn.id
    }

    private func answer(_ turn: AssistantConversation.Turn) async {
        let reply: AssistantConversation.Reply
        if let garment = turn.pairing { reply = await pairingReply(garment) } else { reply = await self.reply(to: turn.message) }
        guard !Task.isCancelled, conversation.pending == turn.id else { return }
        conversation.turns[conversation.turns.count - 1].reply = reply
        conversation.pending = nil
    }

    private func reply(to message: String) async -> AssistantConversation.Reply {
        if let result = WardrobeChat.arithmetic(message) { return .text(result) }
        let history = conversation.history
        let last = conversation.lastRecommendation
        // «Fai tu» è il pulsante della chat. Senza modello restano le regole per gli outfit.
        let guess = message == "Fai tu" ? .outfit : await WardrobeChat.classify(
            message, openQuestion: conversation.dialogue.question?.text, hasOutfits: last != nil, history: history) ?? .outfit
        let facts = garmentFacts
        let intent = ChatIntent(kind: guess, message: message, facts: facts)
        let kind = intent.kind
        let filtered = intent.category != nil || intent.color != nil || intent.word != nil
        let found = GarmentAnswers.matches(intent, in: facts)

        if kind == .garments || OutfitLanguage.has(["nuovo outfit", "nuova richiesta", "altra occasione", "cambio programma"],
                                                   in: OutfitLanguage.normalize(message)) {
            conversation.focus = []
        }
        switch kind {
        case .garments:
            return .garments(GarmentAnswers.text(intent, found: found), found.map(\.id))
        case .pairing where filtered && !found.isEmpty:
            let query = OutfitQueryContext(requestedAt: .now, window: .now, occasion: .everyday, style: .casual,
                                           colors: [], excludedColors: [], practical: [], timeNote: nil)
            let recommendation = await recommend(query, pairing: found)
            if !recommendation.outfits.isEmpty {
                conversation.focus = found
                return .outfits(recommendation)
            }
        case .explainOutfit:
            guard let last, !last.outfits.isEmpty else {
                return .text("Non ti ho ancora proposto un outfit. Dimmi dove vai e quando, e ne preparo qualcuno.")
            }
            return .text(await WardrobeChat.reply(to: message, about: kind, garments: [], outfits: summary(of: last),
                                                  history: [], now: .now))
        case .moreOutfits:
            guard let last else { return await outfitReply(to: message, interpreting: true) }
            let shown = conversation.shownOutfits
            if !last.paired.isEmpty {
                let recommendation = await recommend(last.query, pairing: last.paired, excluding: shown)
                return recommendation.outfits.isEmpty ? .text(noMoreOutfits) : .outfits(recommendation)
            }
            return await outfitReply(to: message, interpreting: false, excluding: shown)
        case .news:
            return .text(WardrobeChat.needsInternet)
        case .outfit:
            return await outfitReply(to: message, interpreting: message != "Fai tu")
        case .pairing, .styleAdvice, .general:
            break
        }
        return .text(await WardrobeChat.reply(to: message, about: kind == .general ? .general : .styleAdvice,
                                              garments: filtered ? found : [], outfits: nil, history: history, now: .now))
    }

    /// Proposte con il capo scelto dalla sua scheda: per adesso e in stile libero, finché la persona non aggiunge dettagli.
    private func pairingReply(_ id: UUID) async -> AssistantConversation.Reply {
        guard let garment = garmentFacts.first(where: { $0.id == id }) else {
            return .text("Non trovo più questo capo nel guardaroba.")
        }
        conversation.dialogue = OutfitDialogue()
        conversation.focus = [garment]
        let query = OutfitQueryContext(requestedAt: .now, window: .now, occasion: .everyday, style: .casual,
                                       colors: [], excludedColors: [], practical: [], timeNote: nil)
        let recommendation = await recommend(query, pairing: [garment])
        return recommendation.outfits.isEmpty
            ? .text("Per questo capo non ho ancora capi di altre categorie da abbinare.") : .outfits(recommendation)
    }

    private let noMoreOutfits = "Non ho altre combinazioni con queste richieste. Prova a cambiare colore, stile o occasione."

    private func outfitReply(to message: String, interpreting: Bool,
                             excluding shown: Set<Set<UUID>> = []) async -> AssistantConversation.Reply {
        let calendar = Calendar.current
        let now = Date.now
        var dialogue = conversation.dialogue
        let interpreted = interpreting
            ? await LocalOutfitModel.interpret(message, knownDetails: dialogue.knownDetails, now: now, calendar: calendar) : nil
        let outcome = dialogue.receive(message, interpreted: interpreted, now: now, calendar: calendar)
        let reply: AssistantConversation.Reply
        switch outcome {
        case .clarify(let question):
            reply = .question(question)
        case .recommend(let query):
            // Occasione e orario aggiunti dopo il pulsante «Abbina questo capo» tengono quel capo.
            let recommendation = await recommend(query, pairing: conversation.focus, excluding: shown)
            reply = recommendation.outfits.isEmpty && !shown.isEmpty ? .text(noMoreOutfits) : .outfits(recommendation)
        }
        if !Task.isCancelled { conversation.dialogue = dialogue }
        return reply
    }

    private func recommend(_ query: OutfitQueryContext, pairing paired: [GarmentFact] = [],
                           excluding shown: Set<Set<UUID>> = []) async -> AssistantConversation.Recommendation {
        let calendar = Calendar.current
        let useLocalPosition = query.destination == nil
        let provider = OpenMeteoWeatherSlotProvider(
            coordinates: liveWeatherEnabled && useLocalPosition ? location.coordinates : nil,
            local: .init(manual: profile?.manualWeather, latitude: useLocalPosition ? location.latitude : nil, calendar: calendar)
        )
        let weather = await provider.weather(for: query)
        var pieces = items.map(\.outfitPiece)
        if !paired.isEmpty {
            let pool = GarmentAnswers.pairingPool(paired, in: garmentFacts)
            pieces.removeAll { !pool.contains($0.id) }
        }
        var outfits = AskedOutfits.suggest(pieces, query: query, weather: weather, excluding: shown, calendar: calendar)
        if !paired.isEmpty {
            let wanted = Set(paired.map(\.id))
            outfits.removeAll { wanted.isDisjoint(with: $0.id) }
        }
        return .init(query: query, weather: weather, outfits: outfits, calendar: calendar, paired: paired)
    }

    private var garmentFacts: [GarmentFact] {
        let records = ((try? context.fetch(FetchDescriptor<WearEntry>())) ?? []).map(\.record)
        return items.map {
            GarmentFact(id: $0.uuid, title: $0.title, category: $0.category, color: $0.color, fabric: $0.fabric, brand: $0.brand,
                        size: $0.size, lastWorn: $0.lastWorn, timesWorn: WearHistory.count($0.uuid, in: records))
        }
    }

    private func summary(of recommendation: AssistantConversation.Recommendation) -> String {
        let query = recommendation.query
        let request = [query.occasionName ?? query.occasion.rawValue, query.venue, query.destination,
                       query.timeLabel(calendar: recommendation.calendar), "stile \(query.style.rawValue.lowercased())"].compactMap { $0 }
        let outfits = recommendation.outfits.enumerated().map { index, option in
            "Proposta \(index + 1): " + items.resolving(option.id).map { item in
                let details = [item.color == "Non specificato" ? "" : item.color.lowercased(), item.fabric].filter { !$0.isEmpty }
                return details.isEmpty ? item.title : "\(item.title) (\(details.joined(separator: ", ")))"
            }.joined(separator: ", ")
        }
        return (["Richiesta: " + request.joined(separator: ", "),
                 "Meteo: " + recommendation.weather.description(for: query.window, calendar: recommendation.calendar)] + outfits
                + ["Criteri: adatti al meteo e allo stile, colori che non si contrastano, precedenza ai capi usati meno di recente."])
            .joined(separator: "\n")
    }
}

private struct AssistantOutfitCard: View {
    let option: AskedOutfit
    let items: [Garment]

    var body: some View {
        let pieces = items.resolving(option.id)
        VStack(alignment: .leading, spacing: 14) {
            OutfitCollage(items: pieces, linked: true)
                .clipShape(.rect(cornerRadius: 28))
                .padding(.horizontal, Metrics.margin - 4)
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(option.title).font(.serif(.title3)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                    Text(option.reason.capitalizedFirst).font(.subheadline).foregroundStyle(Color.inkSecondary)
                }
                if !option.outfit.missing.isEmpty {
                    Notice(text: Text("Da completare con " + option.outfit.missing.joined(separator: ", ") + "."))
                }
                if !pieces.isEmpty {
                    OutfitActions(garments: pieces.map(\.uuid), suggestedName: WearHistory.suggestedName(pieces.map(\.title)))
                }
            }.padding(.horizontal, Metrics.margin)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 10)
    }
}

#Preview("Consigli") {
    let items = [
        Fields(name: "Camicia in cotone", category: "Camicie", color: "Bianco"),
        Fields(name: "Jeans dritti", category: "Pantaloni", color: "Blu")
    ].map { Garment(id: UUID(), fields: $0, hasCutout: false, hasLabel: false, useCutout: false) }
    WardrobeAssistantView(items: items, location: SeasonLocation(), liveWeatherEnabled: .constant(false),
                          add: {}, conversation: AssistantConversation())
}

#Preview("Guardaroba vuoto") {
    WardrobeAssistantView(items: [], location: SeasonLocation(), liveWeatherEnabled: .constant(false),
                          add: {}, conversation: AssistantConversation())
}
