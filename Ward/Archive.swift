import Foundation
import SwiftData

@Model final class Garment {
    @Attribute(.unique) var uuid: UUID
    var created: Date
    var name: String
    var brand: String
    var size: String
    var fabric: String
    var category: String
    var color: String
    var original: String
    var cutout: String?
    var labelPhoto: String?
    var useCutout: Bool
    var lastWorn: Date?
    var receiptStore: String?
    var receiptCode: String?
    var receiptPrice: String?
    var productPage: String?

    init(id: UUID, fields: Fields, hasPhoto: Bool = true, hasCutout: Bool, hasLabel: Bool, useCutout: Bool) {
        uuid = id
        created = .now
        name = fields.name
        brand = fields.brand
        size = fields.size
        fabric = fields.fabric
        category = fields.category
        color = fields.color
        original = hasPhoto ? id.uuidString + "/originale/foto" : ""
        cutout = hasCutout ? id.uuidString + "/ritaglio/foto.png" : nil
        labelPhoto = hasLabel ? id.uuidString + "/etichetta/foto" : nil
        self.useCutout = useCutout && hasCutout
    }

    var hasPhoto: Bool { !original.isEmpty }
    /// Tutti i file fotografici a cui il capo fa riferimento, etichetta compresa.
    var photoPaths: [String] { [original, cutout, labelPhoto].compactMap { $0 }.filter { !$0.isEmpty } }
    var cover: String? { hasPhoto ? (useCutout ? cutout ?? original : original) : nil }
    var title: String {
        if !name.trimmed.isEmpty { return name.trimmed }
        if let receiptCode { return "Articolo \(receiptCode)" }
        return "Capo da nominare"
    }
    var missing: [String] {
        var result: [String] = []
        if !hasPhoto { result.append("Foto mancante") }
        if name.trimmed.isEmpty { result.append("Nome mancante") }
        if !Fields.categories.contains(category) { result.append("Categoria da scegliere") }
        return result
    }
    var receipt: ReceiptDetails {
        get { ReceiptDetails(store: receiptStore ?? "", code: receiptCode ?? "", price: receiptPrice ?? "", page: productPage ?? "") }
        set {
            receiptStore = newValue.store.trimmed.isEmpty ? nil : newValue.store.trimmed
            receiptCode = newValue.code.trimmed.isEmpty ? nil : newValue.code.trimmed
            receiptPrice = newValue.price.trimmed.isEmpty ? nil : newValue.price.trimmed
            productPage = newValue.pageURL?.absoluteString
        }
    }
    var fields: Fields { Fields(name: name, brand: brand, size: size, fabric: fabric, category: category, color: color) }
    func update(_ f: Fields) {
        name = f.name
        brand = f.brand
        size = f.size
        fabric = f.fabric
        category = f.category
        color = f.color
    }
}

@Model final class Profile {
    var name: String
    var newestFirst: Bool
    var weatherDay: Date?
    var weatherDegrees: Int?
    var weatherSky: String?
    init(name: String = "") {
        self.name = name
        newestFirst = true
    }
}

@Model final class SavedOutfit {
    @Attribute(.unique) var uuid: UUID
    var created: Date
    var name: String
    var garments: [UUID]
    /// Disposizione libera dei capi nella figura (JSON di `[UUID: FigurePlacement]`); se manca, ogni capo sta al suo posto.
    var layout: Data? = nil
    init(name: String, garments: [UUID]) {
        uuid = UUID()
        created = .now
        self.name = name
        self.garments = WearHistory.unique(garments)
    }

    var placements: [UUID: FigurePlacement] { FigurePlacement.decode(layout) }
}

/// Dove l’utente ha messo un capo nella figura, in frazioni della figura stessa.
struct FigurePlacement: Codable, Hashable {
    /// Centro del capo: 0–1 da sinistra e dall’alto.
    var x: Double
    var y: Double
    /// Larghezza del riquadro del capo sulla larghezza della figura; la foto ci sta dentro intera.
    var width: Double
    /// Altezza del riquadro sulla sua larghezza, in punti: resta quella del posto da cui il capo è partito.
    var ratio: Double = 1
    /// Rotazione in gradi.
    var rotation: Double = 0
    /// Ordine di sovrapposizione: più alto sta davanti.
    var z: Double = 0

    static let widths: ClosedRange<Double> = 0.15...1.2

    init(x: Double, y: Double, width: Double, ratio: Double = 1, rotation: Double = 0, z: Double = 0) {
        self.x = x; self.y = y; self.width = width; self.ratio = ratio; self.rotation = rotation; self.z = z
    }

    /// Il riquadro in punti in una figura di questa misura, prima della rotazione.
    func size(in figure: CGSize) -> CGSize {
        let width = self.width * figure.width
        return CGSize(width: width, height: width * ratio)
    }

    static func decode(_ data: Data?) -> [UUID: FigurePlacement] {
        guard let data, let raw = try? JSONDecoder().decode([String: FigurePlacement].self, from: data) else { return [:] }
        return Dictionary(raw.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } }, uniquingKeysWith: { first, _ in first })
    }

    /// Solo i capi dell’outfit; senza posizioni resta vuoto.
    static func encode(_ layout: [UUID: FigurePlacement], keeping ids: [UUID]) -> Data? {
        let kept = Set(ids)
        let raw = Dictionary(uniqueKeysWithValues: layout.filter { kept.contains($0.key) }.map { ($0.key.uuidString, $0.value) })
        return raw.isEmpty ? nil : try? JSONEncoder().encode(raw)
    }
}

/// Una giornata del diario: i capi indossati quel giorno e, se c'è, l'outfit salvato da cui vengono.
@Model final class WearEntry {
    @Attribute(.unique) var uuid: UUID
    var day: Date
    var logged: Date
    var garments: [UUID]
    var outfit: UUID?
    init(day: Date, garments: [UUID], outfit: UUID? = nil) {
        uuid = UUID()
        self.day = WearHistory.day(day)
        logged = .now
        self.garments = WearHistory.unique(garments)
        self.outfit = outfit
    }
    var record: WearRecord { WearRecord(day: day, garments: garments, outfit: outfit) }
}

enum Archive {
    enum SaveError: Error { case missingGarmentCutout, invalidDraft, garmentUnavailable, emptyOutfit, futureDay }
    static let fm = FileManager.default
    /// Con l’argomento di lancio `-primoAvvio` WARD parte come appena installata, su un archivio a parte
    /// che si azzera a ogni avvio. L’archivio vero non viene aperto né modificato.
    static let isTrial = ProcessInfo.processInfo.arguments.contains("-primoAvvio")
    private static let trialName = "WARD prova primo avvio"
    static let root = URL.applicationSupportDirectory.appending(path: isTrial ? trialName : "WARD")
    static let photos = root.appending(path: "Immagini")
    static let imageFileLock = NSLock()
    static let cache = URL.cachesDirectory.appending(path: isTrial ? trialName : "WARD")
    static func protectedDirectory(_ url: URL) throws {
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        var folder = url
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        try verify(folder)
    }
    static func verify(_ url: URL) throws {
        var fresh = URL(fileURLWithPath: url.path)
        fresh.removeAllCachedResourceValues()
        guard try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    @concurrent static func open() async throws -> ModelContainer {
        for folder in [URL.applicationSupportDirectory, URL.cachesDirectory] {
            try? fm.removeItem(at: folder.appending(path: trialName))
        }
        let database = root.appending(path: "Archivio")
        for folder in [root, database, photos] { try protectedDirectory(folder) }
        let schema = Schema([Garment.self, Profile.self, SavedOutfit.self, WearEntry.self])
        let config = ModelConfiguration(schema: schema, url: database.appending(path: "ward.store"), cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let garments = try context.fetch(FetchDescriptor<Garment>())
        let live = Set(garments.map { $0.uuid.uuidString })
        // Publishing files precedes insertion. Deletion commits first. This also repairs interrupted operations.
        for folder in [photos, cache] where fm.fileExists(atPath: folder.path) {
            for entry in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                if !live.contains(entry.lastPathComponent) { try fm.removeItem(at: entry) }
            }
        }
        // Foto sostituite o salvataggi interrotti: restano solo i file a cui il capo fa ancora riferimento.
        imageFileLock.withLock {
            for garment in garments { pruneFiles(of: garment.uuid.uuidString, keeping: garment.photoPaths) }
        }
        Backup.discardTemporaryFiles()
        if try context.fetchCount(FetchDescriptor<Profile>()) == 0 {
            context.insert(Profile())
            try context.save()
        }
        try importLegacyWear(context: context)
        for folder in [root, database, photos] { try verify(folder) }
        return container
    }

    @concurrent static func insert(id: UUID, fields: Fields, original: Data, cutout: Data?, label: Data?,
                                   useCutout: Bool, receipt: ReceiptDetails = ReceiptDetails(), container: ModelContainer) async throws {
        guard !useCutout || cutout != nil else { throw SaveError.missingGarmentCutout }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let garment = Garment(id: id, fields: fields, hasCutout: cutout != nil, hasLabel: label != nil, useCutout: useCutout)
        garment.receipt = receipt
        let folder = photos.appending(path: garment.uuid.uuidString)
        do {
            try protectedDirectory(folder)
            let files: [(String?, Data?)] = [(garment.original, original), (garment.cutout, cutout), (garment.labelPhoto, label)]
            for (relative, bytes) in files {
                guard let relative, let bytes else { continue }
                let url = photos.appending(path: relative)
                try protectedDirectory(url.deletingLastPathComponent())
                try bytes.write(to: url, options: .atomic)
                try verify(url.deletingLastPathComponent())
            }
            try verify(folder)
            try verify(photos)
            context.insert(garment)
            try context.save()
        } catch {
            context.rollback()
            try? fm.removeItem(at: folder)
            throw error
        }
    }

    @MainActor static func insertDrafts(_ drafts: [ReceiptArticle], context: ModelContext) throws {
        guard !drafts.isEmpty, drafts.allSatisfy(\.canSave) else { throw SaveError.invalidDraft }
        for draft in drafts {
            let garment = Garment(id: draft.id, fields: draft.fields, hasPhoto: false,
                                  hasCutout: false, hasLabel: false, useCutout: false)
            garment.receipt = draft.receipt
            context.insert(garment)
        }
        do { try context.save() } catch { context.rollback(); throw error }
    }

    /// Aggiunge la foto a un capo che non ne ha, oppure, con `replacing`, sostituisce quella esistente.
    /// La foto precedente resta intatta finché il capo non è salvato con quella nuova.
    @MainActor static func attachPhoto(to item: Garment, original: Data, cutout: Data?,
                                      useCutout: Bool, replacing: Bool = false, context: ModelContext) async throws {
        guard !useCutout || cutout != nil else { throw SaveError.missingGarmentCutout }
        guard item.modelContext === context, !item.isDeleted, item.hasPhoto == replacing else { throw SaveError.garmentUnavailable }
        let revision = item.uuid.uuidString + "/foto-" + UUID().uuidString
        let originalPath = revision + "/originale"
        let cutoutPath = cutout.map { _ in revision + "/ritaglio.png" }
        do {
            try await writeAttachment(revision: revision, original: original, cutout: cutout)
            try Task.checkCancellation()
            guard item.modelContext === context, !item.isDeleted, item.hasPhoto == replacing else { throw SaveError.garmentUnavailable }
            item.original = originalPath
            item.cutout = cutoutPath
            item.useCutout = useCutout
            do { try context.save() } catch { context.rollback(); throw error }
        } catch {
            await discardAttachment(revision)
            throw error
        }
        if replacing { await discardReplaced(item.uuid.uuidString, keeping: item.photoPaths) }
    }

    @concurrent private static func discardReplaced(_ id: String, keeping paths: [String]) async {
        imageFileLock.withLock { pruneFiles(of: id, keeping: paths) }
    }

    /// Elimina dalle foto e dalla cache del capo tutto ciò che i suoi percorsi attuali non usano più.
    /// Va chiamata tenendo `imageFileLock`.
    static func pruneFiles(of id: String, keeping paths: [String]) {
        let kept = Set(paths.compactMap { path -> String? in
            let parts = path.split(separator: "/")
            return parts.count > 1 && parts[0] == id ? String(parts[1]) : nil
        })
        for root in [photos, cache] {
            guard let entries = try? fm.contentsOfDirectory(at: root.appending(path: id), includingPropertiesForKeys: nil)
            else { continue }
            for entry in entries where !kept.contains(entry.lastPathComponent) { try? fm.removeItem(at: entry) }
        }
    }

    @concurrent private static func writeAttachment(revision: String, original: Data, cutout: Data?) async throws {
        try imageFileLock.withLock {
            let folder = photos.appending(path: revision)
            try protectedDirectory(folder.deletingLastPathComponent())
            try protectedDirectory(folder)
            try original.write(to: folder.appending(path: "originale"), options: .atomic)
            if let cutout { try cutout.write(to: folder.appending(path: "ritaglio.png"), options: .atomic) }
            try verify(folder)
        }
    }

    @concurrent private static func discardAttachment(_ revision: String) async {
        imageFileLock.withLock { try? fm.removeItem(at: photos.appending(path: revision)) }
    }

    @MainActor static func delete(_ garment: Garment, context: ModelContext) throws {
        let id = garment.uuid.uuidString
        let uuid = garment.uuid
        context.delete(garment)
        do {
            // Il capo esce anche dagli outfit e dal diario; ciò che resta vuoto viene eliminato.
            for outfit in try context.fetch(FetchDescriptor<SavedOutfit>()) where outfit.garments.contains(uuid) {
                outfit.garments.removeAll { $0 == uuid }
                if outfit.garments.isEmpty { try forget(outfit: outfit.uuid, context: context); context.delete(outfit) }
            }
            for entry in try context.fetch(FetchDescriptor<WearEntry>()) where entry.garments.contains(uuid) {
                entry.garments.removeAll { $0 == uuid }
                if entry.garments.isEmpty { context.delete(entry) }
            }
            try context.save()
        } catch { context.rollback(); throw error }
        // Unreferenced directories are also collected on the next launch.
        imageFileLock.withLock {
            for root in [photos, cache] { try? fm.removeItem(at: root.appending(path: id)) }
        }
    }

    /// Elimina capi, foto, outfit, diario e profilo. Resta un profilo vuoto, come al primo avvio.
    @MainActor static func eraseAll(context: ModelContext) throws {
        do {
            for garment in try context.fetch(FetchDescriptor<Garment>()) { context.delete(garment) }
            for outfit in try context.fetch(FetchDescriptor<SavedOutfit>()) { context.delete(outfit) }
            for entry in try context.fetch(FetchDescriptor<WearEntry>()) { context.delete(entry) }
            for profile in try context.fetch(FetchDescriptor<Profile>()) { context.delete(profile) }
            context.insert(Profile())
            try context.save()
        } catch { context.rollback(); throw error }
        // Ciò che non si riesce a togliere ora viene raccolto al prossimo avvio.
        imageFileLock.withLock {
            for root in [photos, cache] {
                for entry in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: entry) }
            }
        }
        Backup.discardTemporaryFiles()
    }

    // MARK: Outfit salvati e diario

    /// Lo storico di prima del diario era solo `lastWorn`: diventa una voce per giorno, una volta sola.
    static func importLegacyWear(context: ModelContext) throws {
        let entries = try context.fetch(FetchDescriptor<WearEntry>())
        let records = entries.map(\.record)
        var days: [Date: [UUID]] = [:]
        for garment in try context.fetch(FetchDescriptor<Garment>()) {
            guard let worn = garment.lastWorn, WearHistory.lastWorn(garment.uuid, in: records) == nil else { continue }
            days[WearHistory.day(worn), default: []].append(garment.uuid)
        }
        guard !days.isEmpty else { return }
        for (day, ids) in days { context.insert(WearEntry(day: day, garments: ids)) }
        do { try context.save() } catch { context.rollback(); throw error }
    }

    @MainActor @discardableResult
    static func saveOutfit(name: String, garments: [UUID], layout: [UUID: FigurePlacement] = [:], context: ModelContext) throws -> SavedOutfit {
        let ids = WearHistory.unique(garments)
        guard !ids.isEmpty else { throw SaveError.emptyOutfit }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let outfit = SavedOutfit(name: trimmed.isEmpty ? "Outfit" : trimmed, garments: ids)
        outfit.layout = FigurePlacement.encode(layout, keeping: ids)
        context.insert(outfit)
        do { try context.save() } catch { context.rollback(); throw error }
        return outfit
    }

    @MainActor static func updateOutfit(_ outfit: SavedOutfit, name: String, garments: [UUID], layout: [UUID: FigurePlacement] = [:],
                                        context: ModelContext) throws {
        let ids = WearHistory.unique(garments)
        guard !ids.isEmpty else { throw SaveError.emptyOutfit }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        outfit.name = trimmed.isEmpty ? "Outfit" : trimmed
        outfit.garments = ids
        outfit.layout = FigurePlacement.encode(layout, keeping: ids)
        do { try context.save() } catch { context.rollback(); throw error }
    }

    /// Le voci del diario restano: perdono solo il collegamento all'outfit.
    @MainActor static func deleteOutfit(_ outfit: SavedOutfit, context: ModelContext) throws {
        do {
            try forget(outfit: outfit.uuid, context: context)
            context.delete(outfit)
            try context.save()
        } catch { context.rollback(); throw error }
    }

    private static func forget(outfit id: UUID, context: ModelContext) throws {
        for entry in try context.fetch(FetchDescriptor<WearEntry>()) where entry.outfit == id { entry.outfit = nil }
    }

    /// Segna i capi come indossati in un giorno. Se quel giorno erano già tutti segnati non aggiunge nulla.
    @MainActor static func logWear(garments: [UUID], outfit: UUID? = nil, on date: Date = .now,
                                   context: ModelContext, calendar: Calendar = .current) throws {
        guard !garments.isEmpty else { throw SaveError.emptyOutfit }
        let day = WearHistory.day(date, calendar: calendar)
        guard day <= WearHistory.day(.now, calendar: calendar) else { throw SaveError.futureDay }
        do {
            let records = try context.fetch(FetchDescriptor<WearEntry>()).map(\.record)
            guard !WearHistory.covers(garments, on: day, in: records, calendar: calendar) else { return }
            let entry = WearEntry(day: day, garments: garments, outfit: outfit)
            entry.day = day
            context.insert(entry)
            try refreshLastWorn(context: context)
            try context.save()
        } catch { context.rollback(); throw error }
    }

    @MainActor static func deleteWear(_ entry: WearEntry, context: ModelContext) throws {
        do {
            context.delete(entry)
            try refreshLastWorn(context: context)
            try context.save()
        } catch { context.rollback(); throw error }
    }

    /// `lastWorn` resta la scorciatoia usata dai suggerimenti: deriva sempre dal diario.
    static func refreshLastWorn(context: ModelContext) throws {
        let records = try context.fetch(FetchDescriptor<WearEntry>()).filter { !$0.isDeleted }.map(\.record)
        for garment in try context.fetch(FetchDescriptor<Garment>()) {
            let worn = WearHistory.lastWorn(garment.uuid, in: records)
            if garment.lastWorn != worn { garment.lastWorn = worn }
        }
    }
}
