import Foundation
import SwiftData

/// Copia, eliminazione e ripristino su un archivio vero, in una cartella temporanea (vedi verifica-regole.sh).
@main enum BackupChecks {
    @MainActor static func main() async throws {
        precondition(Archive.root.path.contains("WARD-regole"), "Da eseguire solo con la cartella temporanea di verifica-regole.sh")
        func expect(_ value: Bool, line: UInt = #line) { precondition(value, "riga \(line)", line: line) }
        let container = try await Archive.open()
        let context = container.mainContext
        context.autosaveEnabled = false
        let photo = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }), cutout = Data("ritaglio".utf8), label = Data("etichetta".utf8)
        let shirt = UUID()
        try await Archive.insert(id: shirt, fields: Fields(name: "Camicia", brand: "COS", size: "M", category: "Camicie", color: "Blu"),
                                 original: photo, cutout: cutout, label: label, useCutout: true, container: container)
        var draft = ReceiptArticle(fields: Fields(name: "Jeans", category: "Pantaloni"))
        draft.receipt = ReceiptDetails(store: "Negozio", code: "A123", price: "29,99", page: "https://example.com/a")
        try Archive.insertDrafts([draft], context: context)
        let outfit = try Archive.saveOutfit(name: "Ufficio", garments: [shirt, draft.id], context: context)
        try Archive.logWear(garments: [shirt, draft.id], outfit: outfit.uuid, context: context)
        let profile = try context.fetch(FetchDescriptor<Profile>())[0]
        profile.name = "Prova"
        try context.save()

        let first = try await Backup.create(container: container)
        let copy = URL.temporaryDirectory.appending(path: "copia.aar")
        try? FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: first, to: copy)
        if CommandLine.arguments.count > 1 { try FileManager.default.copyItem(at: first, to: URL(filePath: CommandLine.arguments[1])) }

        // Con tutto già presente non cambia nulla.
        let same = try await Backup.restore(from: copy, container: container)
        precondition(same == .init(garments: 0, outfits: 0, days: 0, alreadyHere: 2))

        try Archive.eraseAll(context: context)
        expect(try context.fetchCount(FetchDescriptor<Garment>()) == 0 && context.fetchCount(FetchDescriptor<WearEntry>()) == 0)
        expect(try context.fetchCount(FetchDescriptor<SavedOutfit>()) == 0 && context.fetchCount(FetchDescriptor<Profile>()) == 1)
        expect(try FileManager.default.contentsOfDirectory(atPath: Archive.photos.path).isEmpty)

        let restored = try await Backup.restore(from: copy, container: container)
        precondition(restored == .init(garments: 2, outfits: 1, days: 1, alreadyHere: 0))
        let check = ModelContext(container)
        let garments = try check.fetch(FetchDescriptor<Garment>())
        let back = garments.first { $0.uuid == shirt }!, jeans = garments.first { $0.uuid == draft.id }!
        precondition(back.brand == "COS" && back.size == "M" && back.useCutout && back.lastWorn != nil)
        expect(try Data(contentsOf: Archive.photos.appending(path: back.original)) == photo)
        expect(try Data(contentsOf: Archive.photos.appending(path: back.cutout!)) == cutout)
        expect(try Data(contentsOf: Archive.photos.appending(path: back.labelPhoto!)) == label)
        precondition(!jeans.hasPhoto && jeans.receiptCode == "A123" && jeans.productPage == "https://example.com/a")
        expect(try check.fetch(FetchDescriptor<WearEntry>())[0].outfit == outfit.uuid)
        expect(try check.fetch(FetchDescriptor<Profile>())[0].name == "Prova")

        // Le foto ripristinate sopravvivono alla pulizia del prossimo avvio.
        let reopened = try await Archive.open()
        expect(try ModelContext(reopened).fetchCount(FetchDescriptor<Garment>()) == 2)
        precondition(FileManager.default.fileExists(atPath: Archive.photos.appending(path: back.original).path))

        // Una copia troncata o un file qualsiasi non lasciano tracce.
        try Archive.eraseAll(context: context)
        let whole = try Data(contentsOf: copy)
        let broken = URL.temporaryDirectory.appending(path: "rotta.aar")
        for bytes in [whole.prefix(whole.count / 2), whole.prefix(whole.count - 40), Data("ciao".utf8), Data()] {
            try Data(bytes).write(to: broken)
            do {
                _ = try await Backup.restore(from: broken, container: container)
                preconditionFailure("Un file rovinato non va accettato")
            } catch is Backup.Failure {}
            expect(try ModelContext(container).fetchCount(FetchDescriptor<Garment>()) == 0)
            expect(try FileManager.default.contentsOfDirectory(atPath: Archive.photos.path).isEmpty)
        }
        print("OK · copia completa, ripristino, nessun duplicato, eliminazione totale e file rovinati")
    }
}
