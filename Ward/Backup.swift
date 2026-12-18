import AppleArchive
import Foundation
import SwiftData
import System

/// Copia completa del guardaroba in un solo file Apple Archive (.aar), che il Mac apre con un doppio clic.
/// Dentro ci sono `archivio.json` e la cartella `Immagini`, con gli stessi percorsi usati dall’app.
enum Backup {
    enum Failure: Error { case notABackup, newerVersion, unreadable, writing }

    struct Summary: Equatable {
        var garments = 0
        var outfits = 0
        var days = 0
        /// Capi della copia che erano già nel guardaroba e sono rimasti com’erano.
        var alreadyHere = 0
    }

    struct Manifest: Codable {
        static let kind = "WARD"
        static let current = 1
        var kind = Self.kind
        var version = Self.current
        var created = Date.now
        var ownerName = ""
        var newestFirst = true
        var garments: [Item] = []
        var outfits: [Outfit] = []
        var days: [Day] = []

        struct Item: Codable {
            var id: UUID
            var created: Date
            var name, brand, size, fabric, category, color: String
            var original: String
            var cutout: String?
            var label: String?
            var useCutout: Bool
            var lastWorn: Date?
            var store, code, price, page: String?
            var photoPaths: [String] { [original, cutout, label].compactMap { $0 }.filter { !$0.isEmpty } }
        }
        struct Outfit: Codable {
            var id: UUID
            var created: Date
            var name: String
            var garments: [UUID]
            /// Disposizione libera dei capi; manca nelle copie fatte prima che esistesse.
            var layout: Data?
        }
        struct Day: Codable {
            var id: UUID
            var day: Date
            var logged: Date
            var garments: [UUID]
            var outfit: UUID?
        }
    }

    static let folder = URL.temporaryDirectory.appending(path: "Copie WARD")
    private static let manifestName = "archivio.json"
    private static let imagesName = "Immagini"
    /// Nessuna foto dell’app si avvicina a questa misura: oltre, il file è rovinato o non è nostro.
    private static let largestEntry: UInt64 = 300_000_000

    private static let type = ArchiveHeader.FieldKey("TYP")
    private static let path = ArchiveHeader.FieldKey("PAT")
    private static let data = ArchiveHeader.FieldKey("DAT")

    // MARK: Creazione

    @concurrent static func create(container: ModelContainer, now: Date = .now) async throws -> URL {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let manifest = try manifest(context: context, now: now)
        discardTemporaryFiles()
        try Archive.protectedDirectory(folder)
        let day = now.formatted(.iso8601.year().month().day())
        let file = folder.appending(path: "Guardaroba WARD \(day).aar")
        do {
            try write(manifest, to: file)
        } catch {
            discardTemporaryFiles()
            throw error
        }
        return file
    }

    static func discardTemporaryFiles() { try? Archive.fm.removeItem(at: folder) }

    private static func manifest(context: ModelContext, now: Date) throws -> Manifest {
        var result = Manifest(created: now)
        if let profile = try context.fetch(FetchDescriptor<Profile>()).first {
            result.ownerName = profile.name
            result.newestFirst = profile.newestFirst
        }
        result.garments = try context.fetch(FetchDescriptor<Garment>(sortBy: [SortDescriptor(\.created)])).map {
            .init(id: $0.uuid, created: $0.created, name: $0.name, brand: $0.brand, size: $0.size, fabric: $0.fabric,
                  category: $0.category, color: $0.color, original: $0.original, cutout: $0.cutout, label: $0.labelPhoto,
                  useCutout: $0.useCutout, lastWorn: $0.lastWorn, store: $0.receiptStore, code: $0.receiptCode,
                  price: $0.receiptPrice, page: $0.productPage)
        }
        result.outfits = try context.fetch(FetchDescriptor<SavedOutfit>(sortBy: [SortDescriptor(\.created)])).map {
            .init(id: $0.uuid, created: $0.created, name: $0.name, garments: $0.garments, layout: $0.layout)
        }
        result.days = try context.fetch(FetchDescriptor<WearEntry>(sortBy: [SortDescriptor(\.day)])).map {
            .init(id: $0.uuid, day: $0.day, logged: $0.logged, garments: $0.garments, outfit: $0.outfit)
        }
        return result
    }

    private static func write(_ manifest: Manifest, to file: URL) throws {
        guard let output = ArchiveByteStream.fileStream(path: FilePath(file.path), mode: .writeOnly, options: [.create, .truncate],
                                                        permissions: FilePermissions(rawValue: 0o600)),
              let compressed = ArchiveByteStream.compressionStream(using: .lzfse, writingTo: output),
              let archive = ArchiveStream.encodeStream(writingTo: compressed) else { throw Failure.writing }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try append(try encoder.encode(manifest), as: manifestName, to: archive)
            try appendFolder(imagesName, to: archive)
            var folders = Set<String>()
            for item in manifest.garments {
                for relative in item.photoPaths where isSafe(relative, garment: item.id) {
                    // Una foto che manca sul telefono non deve impedire di salvare tutto il resto.
                    guard let bytes = Archive.imageFileLock.withLock({ try? Data(contentsOf: Archive.photos.appending(path: relative)) })
                    else { continue }
                    let parts = relative.split(separator: "/")
                    for depth in 1..<parts.count {
                        let name = imagesName + "/" + parts.prefix(depth).joined(separator: "/")
                        if folders.insert(name).inserted { try appendFolder(name, to: archive) }
                    }
                    try append(bytes, as: imagesName + "/" + relative, to: archive)
                }
            }
        } catch {
            try? archive.close(); try? compressed.close(); try? output.close()
            throw error
        }
        // L’ultimo blocco si scrive alla chiusura: se fallisce, per esempio a memoria piena, la copia non è valida.
        try archive.close()
        try compressed.close()
        try output.close()
    }

    private static func appendFolder(_ name: String, to archive: ArchiveStream) throws {
        let header = ArchiveHeader()
        header.append(.uint(key: type, value: UInt64(ArchiveHeader.EntryType.directory.rawValue)))
        header.append(.string(key: path, value: name))
        try archive.writeHeader(header)
    }

    private static func append(_ bytes: Data, as name: String, to archive: ArchiveStream) throws {
        let header = ArchiveHeader()
        header.append(.uint(key: type, value: UInt64(ArchiveHeader.EntryType.regularFile.rawValue)))
        header.append(.string(key: path, value: name))
        header.append(.blob(key: data, size: UInt64(bytes.count)))
        try archive.writeHeader(header)
        if !bytes.isEmpty { try bytes.withUnsafeBytes { try archive.writeBlob(key: data, from: $0) } }
    }

    // MARK: Ripristino

    /// Aggiunge ciò che manca, senza toccare né eliminare quello che c’è già.
    /// Le foto si scrivono prima dei dati: se qualcosa va storto il guardaroba resta com’era.
    @concurrent static func restore(from file: URL, container: ModelContainer) async throws -> Summary {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        guard let input = ArchiveByteStream.fileStream(path: FilePath(file.path), mode: .readOnly, options: [], permissions: []),
              let plain = ArchiveByteStream.decompressionStream(readingFrom: input),
              let archive = ArchiveStream.decodeStream(readingFrom: plain) else { throw Failure.notABackup }
        defer { try? archive.close(); try? plain.close(); try? input.close() }

        let manifest = try readManifest(archive)
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let present = Set(try context.fetch(FetchDescriptor<Garment>()).map(\.uuid))
        var seen = present
        let added = manifest.garments.filter { seen.insert($0.id).inserted }
        let folders = added.map { Archive.photos.appending(path: $0.id.uuidString) }
        do {
            let written = try readPhotos(archive, for: added)
            var summary = Summary(garments: added.count, alreadyHere: Set(manifest.garments.map(\.id)).intersection(present).count)
            for item in added { context.insert(garment(item, files: written)) }
            try insertHistory(of: manifest, garments: seen, context: context, summary: &summary)
            if let profile = try context.fetch(FetchDescriptor<Profile>()).first, profile.name.trimmed.isEmpty {
                profile.name = manifest.ownerName
                profile.newestFirst = manifest.newestFirst
            }
            try context.save()
            return summary
        } catch {
            context.rollback()
            Archive.imageFileLock.withLock { for folder in folders { try? Archive.fm.removeItem(at: folder) } }
            throw error as? Failure ?? Failure.unreadable
        }
    }

    private static func readManifest(_ archive: ArchiveStream) throws -> Manifest {
        guard let first = try? next(in: archive), first.path == manifestName, let bytes = first.bytes else { throw Failure.notABackup }
        struct Stamp: Decodable { let kind: String; let version: Int }
        let decoder = JSONDecoder()
        guard let stamp = try? decoder.decode(Stamp.self, from: bytes), stamp.kind == Manifest.kind else { throw Failure.notABackup }
        guard stamp.version <= Manifest.current else { throw Failure.newerVersion }
        guard let manifest = try? decoder.decode(Manifest.self, from: bytes) else { throw Failure.unreadable }
        return manifest
    }

    /// Scrive solo i file che la copia dichiara per i capi da aggiungere; ogni altro percorso viene ignorato.
    private static func readPhotos(_ archive: ArchiveStream, for items: [Manifest.Item]) throws -> Set<String> {
        let expected = Set(items.flatMap { item in item.photoPaths.filter { isSafe($0, garment: item.id) } })
        var written = Set<String>()
        while let entry = try next(in: archive) {
            guard let bytes = entry.bytes, entry.path.hasPrefix(imagesName + "/") else { continue }
            let relative = String(entry.path.dropFirst(imagesName.count + 1))
            guard expected.contains(relative), written.insert(relative).inserted else { continue }
            let url = Archive.photos.appending(path: relative)
            try Archive.imageFileLock.withLock {
                try Archive.protectedDirectory(url.deletingLastPathComponent().deletingLastPathComponent())
                try Archive.protectedDirectory(url.deletingLastPathComponent())
                try bytes.write(to: url, options: .atomic)
            }
        }
        return written
    }

    private static func next(in archive: ArchiveStream) throws -> (path: String, bytes: Data?)? {
        guard let header = try archive.readHeader() else { return nil }
        guard case .string(_, let name)? = header.field(forKey: path) else { throw Failure.unreadable }
        guard case .blob(_, let size, _)? = header.field(forKey: data) else { return (name, nil) }
        guard size <= largestEntry else { throw Failure.unreadable }
        var bytes = Data(count: Int(size))
        if size > 0 { try bytes.withUnsafeMutableBytes { try archive.readBlob(key: data, into: $0) } }
        return (name, bytes)
    }

    private static func isSafe(_ relative: String, garment id: UUID) -> Bool {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 3 && parts[0] == id.uuidString && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    private static func garment(_ item: Manifest.Item, files: Set<String>) -> Garment {
        let fields = Fields(name: item.name, brand: item.brand, size: item.size, fabric: item.fabric,
                            category: item.category, color: item.color)
        let garment = Garment(id: item.id, fields: fields, hasPhoto: false, hasCutout: false, hasLabel: false, useCutout: false)
        garment.created = item.created
        garment.original = files.contains(item.original) ? item.original : ""
        garment.cutout = garment.hasPhoto ? item.cutout.flatMap { files.contains($0) ? $0 : nil } : nil
        garment.labelPhoto = item.label.flatMap { files.contains($0) ? $0 : nil }
        garment.useCutout = item.useCutout && garment.cutout != nil
        garment.lastWorn = item.lastWorn
        garment.receipt = ReceiptDetails(store: item.store ?? "", code: item.code ?? "", price: item.price ?? "", page: item.page ?? "")
        return garment
    }

    private static func insertHistory(of manifest: Manifest, garments: Set<UUID>, context: ModelContext, summary: inout Summary) throws {
        var outfits = Set(try context.fetch(FetchDescriptor<SavedOutfit>()).map(\.uuid))
        for saved in manifest.outfits {
            let pieces = saved.garments.filter(garments.contains)
            guard !pieces.isEmpty, outfits.insert(saved.id).inserted else { continue }
            let outfit = SavedOutfit(name: saved.name, garments: pieces)
            outfit.uuid = saved.id
            outfit.created = saved.created
            outfit.layout = FigurePlacement.encode(FigurePlacement.decode(saved.layout), keeping: pieces)
            context.insert(outfit)
            summary.outfits += 1
        }
        var entries = Set(try context.fetch(FetchDescriptor<WearEntry>()).map(\.uuid))
        for saved in manifest.days {
            let pieces = saved.garments.filter(garments.contains)
            guard !pieces.isEmpty, entries.insert(saved.id).inserted else { continue }
            let entry = WearEntry(day: saved.day, garments: pieces, outfit: saved.outfit.flatMap { outfits.contains($0) ? $0 : nil })
            entry.uuid = saved.id
            entry.logged = saved.logged
            context.insert(entry)
            summary.days += 1
        }
        try Archive.refreshLastWorn(context: context)
    }
}
