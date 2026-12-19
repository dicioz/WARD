import XCTest
import SwiftData

final class WardUITests: XCTestCase {
    let empty = "Il tuo guardaroba è vuoto"
    let sample = "Maglia di prova"
    override func setUpWithError() throws { continueAfterFailure = false }

    func launch(large: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(it)", "-AppleLocale", "it_IT", "-welcomeSeen", "YES"]
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        return app
    }

    func testLabelPhotoFillsGarmentFields() throws {
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 720, height: 360)).image { canvas in
            UIColor.white.setFill()
            canvas.fill(CGRect(x: 0, y: 0, width: 720, height: 360))
            for (index, line) in ["TAGLIA: M", "COLORE: BLU", "95% COTONE", "5% ELASTAN"].enumerated() {
                (line as NSString).draw(at: CGPoint(x: 40, y: 24 + index * 75), withAttributes: [
                    .foregroundColor: UIColor.black, .font: UIFont.systemFont(ofSize: 44)
                ])
            }
        }
        let bytes = try XCTUnwrap(photo.jpegData(compressionQuality: 0.9))
        let hints = GarmentLabel.suggestions(try GarmentLabel.read(bytes))
        var fields = Fields()
        GarmentLabel.apply(hints, replacing: Fields(), to: &fields)
        XCTAssertEqual(fields.size, "M")
        XCTAssertEqual(fields.color, "Blu")
        XCTAssertTrue(fields.fabric.uppercased().contains("95% COTONE"))
        XCTAssertTrue(fields.fabric.uppercased().contains("5% ELASTAN"))
    }

    func testReplacementLabelPreservesManualFields() {
        let first = GarmentLabel.suggestions(["Size", "XL", "Colour", "Black", "100%", "Cotton"])
        var fields = Fields()
        GarmentLabel.apply(first, replacing: Fields(), to: &fields)
        XCTAssertEqual(fields.size, "XL")
        XCTAssertEqual(fields.color, "Nero")
        XCTAssertEqual(fields.fabric, "100% Cotton")
        fields.color = "Oliva"
        let second = GarmentLabel.suggestions(["TAGLIA 42", "Wash with similar colors"])
        GarmentLabel.apply(second, replacing: first, to: &fields)
        XCTAssertEqual(fields.size, "42")
        XCTAssertEqual(fields.color, "Oliva")
        XCTAssertEqual(fields.fabric, "")
    }

    @MainActor func testBackgroundSaveAndRetry() async throws {
        // This archive belongs to the test runner's sandbox.
        let container = try await Archive.open()
        let id = UUID()
        let folder = Archive.photos.appending(path: id.uuidString)
        let bytes = try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "maglia-test", withExtension: "jpg")))
        var fields = Fields()
        fields.name = "Prova di salvataggio"
        let query = FetchDescriptor<Garment>(predicate: #Predicate { $0.uuid == id })

        // Block creation of originale/ with a file. Retry the same draft after rollback.
        try Archive.protectedDirectory(folder)
        try Data().write(to: folder.appending(path: "originale"))
        do {
            try await Archive.insert(id: id, fields: fields, original: bytes, cutout: nil,
                                     label: nil, useCutout: false, container: container)
            XCTFail("Il primo tentativo deve fallire")
        } catch {
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
            XCTAssertEqual(try container.mainContext.fetchCount(query), 0)
        }

        try await Archive.insert(id: id, fields: fields, original: bytes, cutout: nil,
                                 label: bytes, useCutout: false, container: container)
        XCTAssertEqual(try container.mainContext.fetchCount(query), 1)
        let reopened = try await Archive.open()
        let item = try XCTUnwrap(reopened.mainContext.fetch(query).first)
        XCTAssertEqual(item.name, fields.name)
        XCTAssertEqual(try Data(contentsOf: Archive.photos.appending(path: XCTUnwrap(item.cover))), bytes)
        let labelPath = try XCTUnwrap(item.labelPhoto)
        XCTAssertEqual(try Data(contentsOf: Archive.photos.appending(path: labelPath)), bytes)
        try Archive.verify(folder)
        try Archive.delete(item, context: reopened.mainContext)
    }

    @MainActor func testReceiptOCR() async throws {
        let lines = ["STUDIO MODA", "DOCUMENTO COMMERCIALE", "Felpa cotone SKU FLP008 Taglia M 29,99 EUR",
                     "Jeans dritti SKU JNS-502 Taglia 42 49,90 EUR", "TOTALE 79,89", "BANCOMAT 79,89"]
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let bounds = CGRect(x: 0, y: 0, width: 1280, height: 650)
        let photo = UIGraphicsImageRenderer(bounds: bounds, format: format).image { canvas in
            UIColor.white.setFill()
            canvas.fill(bounds)
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 70, y: 60 + index * 75), withAttributes: [
                    .foregroundColor: UIColor.black, .font: UIFont.monospacedSystemFont(ofSize: 36, weight: .medium)
                ])
            }
        }
        let articles = await ReceiptOCR.read([try XCTUnwrap(photo.pngData())])
        XCTAssertEqual(articles.map(\.receipt.code), ["FLP008", "JNS-502"])
        XCTAssertEqual(articles.map(\.fields.size), ["M", "42"])
        XCTAssertEqual(articles.map(\.receipt.price), ["29,99", "49,90"])
    }

    func testReceiptEntryAndReview() throws {
        let app = launch()
        let add = app.buttons["Aggiungi"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        XCTAssertTrue(app.navigationBars["Nuovo capo"].waitForExistence(timeout: 5))
        let receipt = app.buttons["Scansiona scontrino (Beta)"]
        if !receipt.isHittable { app.swipeUp() }
        receipt.tap()
        XCTAssertTrue(app.buttons["Scegli una foto dello scontrino"].waitForExistence(timeout: 5))
        app.buttons["Inserisci righe a mano"].tap()
        let save = app.buttons["Salva e completa dopo"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)
        app.buttons["Modifica Capo da nominare e cerca online"].tap()
        let name = app.textFields["Nome del capo"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Felpa di prova")
        let back = app.navigationBars.buttons.firstMatch
        back.tap()
        XCTAssertTrue(save.isEnabled)
        app.buttons["Annulla"].tap()
        XCTAssertTrue(receipt.waitForExistence(timeout: 5))
    }

    @MainActor func testSavedOutfitsAndWearHistory() async throws {
        let container = try await Archive.open()
        let context = container.mainContext
        let calendar = Calendar.current
        func garment(_ name: String, _ category: String) -> Garment {
            var fields = Fields()
            fields.name = name
            fields.category = category
            let item = Garment(id: UUID(), fields: fields, hasPhoto: false, hasCutout: false, hasLabel: false, useCutout: false)
            context.insert(item)
            return item
        }
        let shirt = garment("Camicia del diario", "Camicie")
        let trousers = garment("Pantaloni del diario", "Pantaloni")
        try context.save()
        let ids = [shirt.uuid, trousers.uuid]
        defer {
            for item in (try? context.fetch(FetchDescriptor<Garment>())) ?? [] where ids.contains(item.uuid) {
                try? Archive.delete(item, context: context)
            }
        }
        func entries() throws -> [WearEntry] {
            try context.fetch(FetchDescriptor<WearEntry>()).filter { !Set($0.garments).isDisjoint(with: ids) }
        }

        XCTAssertThrowsError(try Archive.saveOutfit(name: "Vuoto", garments: [], context: context))
        let outfit = try Archive.saveOutfit(name: "  ", garments: [shirt.uuid, trousers.uuid, shirt.uuid], context: context)
        let outfitID = outfit.uuid
        XCTAssertEqual(outfit.name, "Outfit")
        XCTAssertEqual(outfit.garments, ids)

        let today = calendar.startOfDay(for: .now)
        let lastWeek = try XCTUnwrap(calendar.date(byAdding: .day, value: -7, to: today))
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: today))
        try Archive.logWear(garments: outfit.garments, outfit: outfitID, on: lastWeek.addingTimeInterval(3600), context: context)
        XCTAssertEqual(shirt.lastWorn, lastWeek)
        XCTAssertEqual(trousers.lastWorn, lastWeek)
        try Archive.logWear(garments: [shirt.uuid], context: context)
        try Archive.logWear(garments: [shirt.uuid], context: context)
        XCTAssertEqual(shirt.lastWorn, today)
        XCTAssertEqual(trousers.lastWorn, lastWeek)
        XCTAssertEqual(try entries().count, 2)
        XCTAssertThrowsError(try Archive.logWear(garments: [shirt.uuid], on: tomorrow, context: context))
        XCTAssertEqual(WearHistory.count(shirt.uuid, in: try entries().map(\.record)), 2)
        XCTAssertEqual(WearHistory.count(outfit: outfitID, in: try entries().map(\.record)), 1)

        try Archive.deleteWear(try XCTUnwrap(entries().first { $0.day == today }), context: context)
        XCTAssertEqual(shirt.lastWorn, lastWeek)

        let reopened = try await Archive.open()
        let saved = try XCTUnwrap(reopened.mainContext.fetch(FetchDescriptor<SavedOutfit>(predicate: #Predicate { $0.uuid == outfitID })).first)
        XCTAssertEqual(saved.garments, ids)

        try Archive.delete(shirt, context: context)
        XCTAssertEqual(outfit.garments, [trousers.uuid])
        XCTAssertEqual(try entries().map(\.garments), [[trousers.uuid]])
        XCTAssertEqual(try entries().first?.outfit, outfitID)
        try Archive.delete(trousers, context: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SavedOutfit>(predicate: #Predicate { $0.uuid == outfitID })), 0)
        XCTAssertTrue(try entries().isEmpty)
    }

    @MainActor func testReceiptDraftCompletion() async throws {
        let container = try await Archive.open()
        var draft = try XCTUnwrap(ReceiptParser.parse(pages: [
            "STUDIO MODA\n085510 39,95\nTOTALE 39,95"
        ]).first)
        draft.receipt.page = "https://example.com/prodotto/085510"
        let id = draft.id
        let query = FetchDescriptor<Garment>(predicate: #Predicate { $0.uuid == id })
        try Archive.insertDrafts([draft], context: container.mainContext)
        var needsCleanup = true
        defer {
            if needsCleanup, let item = try? container.mainContext.fetch(query).first {
                try? Archive.delete(item, context: container.mainContext)
            }
        }

        let reopened = try await Archive.open()
        let item = try XCTUnwrap(reopened.mainContext.fetch(query).first)
        XCTAssertEqual(item.missing, ["Foto mancante", "Nome mancante", "Categoria da scegliere"])
        XCTAssertNil(item.cover)
        XCTAssertEqual(item.receipt.code, "085510")
        XCTAssertEqual(item.receipt.price, "39,95")
        XCTAssertEqual(item.receipt.pageURL?.host, "example.com")

        item.name = "Felpa di prova"
        item.category = "Maglieria"
        try reopened.mainContext.save()
        XCTAssertEqual(item.missing, ["Foto mancante"])
        let photo = try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "maglia-test", withExtension: "jpg")))
        let cutout = try XCTUnwrap(Foreground.analyze(photo)?.png)
        try await Archive.attachPhoto(to: item, original: photo, cutout: cutout, useCutout: true, context: reopened.mainContext)
        XCTAssertTrue(item.missing.isEmpty)

        let finished = try await Archive.open()
        let saved = try XCTUnwrap(finished.mainContext.fetch(query).first)
        XCTAssertTrue(saved.missing.isEmpty)
        XCTAssertEqual(try Data(contentsOf: Archive.photos.appending(path: saved.original)), photo)
        XCTAssertEqual(try Data(contentsOf: Archive.photos.appending(path: XCTUnwrap(saved.cover))), cutout)
        XCTAssertEqual(saved.receipt.code, "085510")
        try Archive.delete(saved, context: finished.mainContext)
        needsCleanup = false
    }

    @MainActor func testReplacePhotoKeepsOnlyNewFiles() async throws {
        let container = try await Archive.open()
        let id = UUID()
        var fields = Fields()
        fields.name = "Foto da sostituire"
        fields.category = "Maglieria"
        let old = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 200, height: 200)).image { canvas in
            UIColor.systemRed.setFill()
            canvas.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        }.jpegData(compressionQuality: 0.9))
        let label = Data("etichetta".utf8)
        let query = FetchDescriptor<Garment>(predicate: #Predicate { $0.uuid == id })
        try await Archive.insert(id: id, fields: fields, original: old, cutout: nil, label: label,
                                 useCutout: false, container: container)
        defer {
            if let item = try? container.mainContext.fetch(query).first { try? Archive.delete(item, context: container.mainContext) }
        }
        let item = try XCTUnwrap(container.mainContext.fetch(query).first)
        let exists = { (relative: String) in Archive.fm.fileExists(atPath: Archive.photos.appending(path: relative).path) }
        let oldPath = item.original
        let labelPath = try XCTUnwrap(item.labelPhoto)
        // Miniatura come quella che Imaging scrive in cache per la foto mostrata nella griglia.
        let oldThumbnail = Archive.cache.appending(path: oldPath + ".png")
        try Archive.fm.createDirectory(at: oldThumbnail.deletingLastPathComponent(), withIntermediateDirectories: true)
        try old.write(to: oldThumbnail)

        // Senza `replacing` la foto di un capo che ne ha già una non si tocca.
        do {
            try await Archive.attachPhoto(to: item, original: old, cutout: nil, useCutout: false, context: container.mainContext)
            XCTFail("La foto esistente non doveva cambiare")
        } catch {}
        XCTAssertEqual(item.original, oldPath)

        let photo = try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "maglia-test", withExtension: "jpg")))
        let cutout = try XCTUnwrap(Foreground.analyze(photo)?.png)
        try await Archive.attachPhoto(to: item, original: photo, cutout: cutout, useCutout: true,
                                      replacing: true, context: container.mainContext)
        XCTAssertNotEqual(item.original, oldPath)
        XCTAssertEqual(try Data(contentsOf: Archive.photos.appending(path: XCTUnwrap(item.cover))), cutout)
        XCTAssertFalse(exists(oldPath))
        XCTAssertFalse(Archive.fm.fileExists(atPath: oldThumbnail.path))
        XCTAssertEqual(item.labelPhoto, labelPath)
        XCTAssertEqual(try Data(contentsOf: Archive.photos.appending(path: labelPath)), label)

        // Anche una seconda sostituzione lascia solo l’ultima foto.
        let firstReplacement = item.original
        try await Archive.attachPhoto(to: item, original: old, cutout: nil, useCutout: false,
                                      replacing: true, context: container.mainContext)
        XCTAssertFalse(exists(firstReplacement))
        XCTAssertNil(item.cutout)
        XCTAssertEqual(item.cover, item.original)

        // Un salvataggio interrotto lascia file orfani: l’avvio successivo li elimina.
        let stray = Archive.photos.appending(path: id.uuidString + "/foto-interrotta")
        try Archive.fm.createDirectory(at: stray, withIntermediateDirectories: true)
        let reopened = try await Archive.open()
        XCTAssertFalse(Archive.fm.fileExists(atPath: stray.path))
        let saved = try XCTUnwrap(reopened.mainContext.fetch(query).first)
        XCTAssertEqual(try Data(contentsOf: Archive.photos.appending(path: saved.original)), old)
        XCTAssertEqual(try Data(contentsOf: Archive.photos.appending(path: labelPath)), label)
        XCTAssertTrue(saved.missing.isEmpty)
    }

    @MainActor func testLandscapeRequiresOriginal() async throws {
        let landscape = UIGraphicsImageRenderer(size: CGSize(width: 360, height: 240)).image { canvas in
            UIColor.systemTeal.setFill()
            canvas.fill(CGRect(x: 0, y: 0, width: 360, height: 240))
            UIColor.systemYellow.setFill()
            UIBezierPath(ovalIn: CGRect(x: 250, y: 25, width: 55, height: 55)).fill()
            UIColor.systemGreen.setFill()
            let hill = UIBezierPath()
            hill.move(to: CGPoint(x: 0, y: 180))
            hill.addLine(to: CGPoint(x: 150, y: 90))
            hill.addLine(to: CGPoint(x: 360, y: 180))
            hill.addLine(to: CGPoint(x: 360, y: 240))
            hill.addLine(to: CGPoint(x: 0, y: 240))
            hill.close()
            hill.fill()
        }
        let bytes = try XCTUnwrap(landscape.jpegData(compressionQuality: 0.9))
        XCTAssertFalse(try Foreground.recognizesGarment(XCTUnwrap(landscape.cgImage)))
        let cutout = try Foreground.analyze(bytes, diagnostic: { print($0) })?.png
        XCTAssertNil(cutout)
        let container = try await Archive.open()
        let id = UUID()
        var fields = Fields()
        fields.name = "Paesaggio"
        let query = FetchDescriptor<Garment>(predicate: #Predicate { $0.uuid == id })
        do {
            try await Archive.insert(id: id, fields: fields, original: bytes, cutout: cutout,
                                     label: nil, useCutout: true, container: container)
            XCTFail("Salvataggio automatico inatteso")
        } catch { XCTAssertEqual(try container.mainContext.fetchCount(query), 0) }
        try await Archive.insert(id: id, fields: fields, original: bytes, cutout: nil,
                                 label: nil, useCutout: false, container: container)
        let item = try XCTUnwrap(container.mainContext.fetch(query).first)
        XCTAssertEqual(item.cover, item.original)
        try Archive.delete(item, context: container.mainContext)
    }

    func testTransparentShirtCutout() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "maglia-test", withExtension: "jpg"))
        let data = try XCTUnwrap(Foreground.analyze(Data(contentsOf: url), diagnostic: { print($0) })?.png)
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = "Maglia senza sfondo.png"
        attachment.lifetime = .keepAlways
        add(attachment)

        let image = try XCTUnwrap(UIImage(data: data)?.cgImage)
        let size = 64
        var rgba = [UInt8](repeating: 0, count: size * size * 4)
        try rgba.withUnsafeMutableBytes { pixels in
            let context = try XCTUnwrap(CGContext(data: pixels.baseAddress, width: size, height: size,
                bitsPerComponent: 8, bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        }
        let alpha = stride(from: 3, to: rgba.count, by: 4).map { rgba[$0] }
        XCTAssertGreaterThan(alpha.filter { $0 < 16 }.count, alpha.count / 10)
        XCTAssertGreaterThan(alpha[size / 2 * size + size / 2], 240)
    }

    func testImportOriginalWithoutOCRThroughDeletion() throws {
        let app = launch()
        XCTAssertTrue(app.staticTexts[empty].waitForExistence(timeout: 10))
        app.buttons["Aggiungi il primo capo"].tap()
        XCTAssertTrue(app.staticTexts["Nuovo capo"].waitForExistence(timeout: 5))
        app.buttons["Scegli dalla libreria"].tap()
        // The verification script installs one test photo into an empty simulator library.
        #if targetEnvironment(simulator)
        let cell = app.collectionViews.cells.firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 20), "Il selettore Foto deve contenere l’immagine di prova")
        cell.tap()
        #endif
        let save = app.buttons["Salva"]
        XCTAssertTrue(save.waitForExistence(timeout: 120))
        if app.buttons["Originale"].exists { app.buttons["Originale"].tap() }
        let name = app.textFields["Nome del capo"]
        for _ in 0..<4 where !name.isHittable { app.swipeUp() }
        name.tap()
        // Il nome arriva già proposto: va cancellato prima di scriverne un altro.
        if let proposed = name.value as? String, proposed != name.placeholderValue {
            name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: proposed.count))
        }
        name.typeText(sample)
        save.tap()
        XCTAssertTrue(app.buttons["Tutti"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["1 capo"].exists)
        app.terminate()
        app.launch()
        // La ricerca si apre dalla lente della testata.
        let toggle = app.buttons["wardrobe.searchToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 15))
        toggle.tap()
        let search = app.textFields["wardrobe.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("inesistente\n")
        XCTAssertTrue(app.staticTexts["Nessun capo trovato"].waitForExistence(timeout: 5))
        search.tap()
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "inesistente".count) + "Maglia\n")
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", sample)).firstMatch.tap()
        XCTAssertTrue(app.images["Fotografia del capo"].waitForExistence(timeout: 10))
        let detail = XCTAttachment(screenshot: app.screenshot())
        detail.name = "Foto dopo il riavvio"
        detail.lifetime = .keepAlways
        add(detail)
        app.navigationBars.buttons["Altro"].tap()
        let remove = app.buttons["Elimina capo"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        app.buttons["Elimina definitivamente"].tap()
        XCTAssertTrue(app.staticTexts[empty].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts[empty].waitForExistence(timeout: 10))
    }

    /// `-primoAvvio` usa un archivio a parte: quello dell’app non viene toccato.
    func testPresentationAndSampleWardrobe() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(it)", "-AppleLocale", "it_IT", "-primoAvvio"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Il tuo guardaroba, in ordine."].waitForExistence(timeout: 15))
        for _ in 0..<3 { app.buttons["Continua"].tap() }
        XCTAssertTrue(app.buttons["Importa acquisti online"].waitForExistence(timeout: 5))
        app.buttons["Vedi un esempio"].tap()
        XCTAssertTrue(app.staticTexts["Armadio di esempio"].waitForExistence(timeout: 10))
        app.buttons["sample.remove"].tap()
        XCTAssertTrue(app.staticTexts[empty].waitForExistence(timeout: 5))
        app.buttons["Profilo"].firstMatch.tap()
        app.buttons["profile.replay"].tap()
        XCTAssertTrue(app.staticTexts["Il tuo guardaroba, in ordine."].waitForExistence(timeout: 10))
        app.buttons["presentation.skip"].tap()
        XCTAssertTrue(app.staticTexts[empty].waitForExistence(timeout: 10))
    }

    func testTabsAndToolbar() {
        for large in [false, true] {
            let app = launch(large: large)
            let tabs = app.tabBars.firstMatch
            XCTAssertTrue(tabs.waitForExistence(timeout: 10))
            for label in ["Guardaroba", "Outfit", "Consigli", "Diario"] {
                XCTAssertTrue(tabs.buttons[label].exists || app.buttons[label].exists, label)
            }
            XCTAssertTrue(app.buttons["Aggiungi"].isHittable)
            // Il profilo è sempre un pulsante in testata: cerchio con l’iniziale, o sagoma a guardaroba vuoto.
            app.buttons["Profilo"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Profilo"].waitForExistence(timeout: 5))
            app.buttons["Chiudi"].tap()

            tabs.buttons["Consigli"].tap()
            XCTAssertTrue(app.staticTexts["assistant.title"].waitForExistence(timeout: 5))
            if !large {
                app.buttons["Impostazioni meteo"].tap()
                XCTAssertTrue(app.switches["Meteo in tempo reale"].waitForExistence(timeout: 5))
                XCTAssertTrue(app.switches["Imposta il meteo per oggi"].exists)
            }
            app.terminate()
        }
    }

    func testAssistantClarifiesOnlyMissingDetails() {
        let app = launch()
        let tabs = app.tabBars.firstMatch
        let assistantTab = tabs.buttons["Consigli"]
        XCTAssertTrue(assistantTab.waitForExistence(timeout: 10))
        assistantTab.tap()

        let field = app.descendants(matching: .any)["wardrobe.assistant.message"].firstMatch
        let send = app.buttons["wardrobe.assistant.send"]
        let weather = app.descendants(matching: .any)["wardrobe.assistant.weather"].firstMatch
        let questions = app.staticTexts.matching(identifier: "wardrobe.assistant.clarification")
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Il guardaroba deve contenere almeno un capo per collaudare la chat")

        func sendMessage(_ message: String) {
            field.tap()
            field.typeText(message)
            XCTAssertTrue(send.isEnabled)
            send.tap()
        }

        sendMessage("Devo presentare un prototipo")
        let first = questions.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Quando ci vai?", "Dove vai?")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 45), "Devono mancare soltanto orario e luogo")
        XCTAssertFalse(first.label.contains("Per quale occasione"))
        XCTAssertFalse(weather.exists, "Gli outfit devono attendere i chiarimenti")

        field.tap()
        field.typeText("Domani alle 19")
        tabs.buttons["Guardaroba"].tap()
        assistantTab.tap()
        XCTAssertTrue(assistantTab.isSelected)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Domani alle 19")
        XCTAssertTrue(send.isEnabled)
        send.tap()
        let second = questions.matching(NSPredicate(format: "label BEGINSWITH %@", "Dove vai?")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 45), "Dopo l’orario deve mancare solo il luogo")
        XCTAssertFalse(second.label.contains("Quando ci vai?"))
        XCTAssertFalse(second.label.contains("Per quale occasione"))
        XCTAssertFalse(weather.exists)

        sendMessage("In terrazza")
        XCTAssertTrue(weather.waitForExistence(timeout: 45), "La richiesta completa deve produrre gli outfit")
        XCTAssertTrue(weather.label.contains("Domani") && weather.label.contains("19:00"), "La chat deve conservare il giorno e l’ora ricevuti")
        let outfitReason = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS[c] %@ AND (label CONTAINS[c] %@ OR label CONTAINS[c] %@)",
            "prototipo", "terrazza", "all’aperto"
        )).firstMatch
        XCTAssertTrue(outfitReason.waitForExistence(timeout: 10), "La motivazione deve conservare l’occasione e usare il luogo")
    }

    func testEmptyWardrobeAtLargestDynamicType() {
        let app = launch(large: true)
        XCTAssertTrue(app.staticTexts[empty].waitForExistence(timeout: 10))
        let action = app.buttons["Aggiungi il primo capo"]
        for _ in 0..<4 where !action.isHittable { app.swipeUp() }
        XCTAssertTrue(action.isHittable)
        if action.frame.maxY > app.tabBars.firstMatch.frame.minY { app.swipeUp() }
        XCTAssertLessThanOrEqual(action.frame.maxY, app.tabBars.firstMatch.frame.minY)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Guardaroba vuoto · testo accessibile"
        shot.lifetime = .keepAlways
        add(shot)
        action.tap()
        XCTAssertTrue(app.staticTexts["Nuovo capo"].waitForExistence(timeout: 5))
        for label in ["Scatta una foto", "Scegli dalla libreria"] {
            let button = app.buttons[label]
            for _ in 0..<4 where !button.isHittable { app.swipeUp() }
            XCTAssertTrue(button.isHittable, label)
        }
        let acquisition = XCTAttachment(screenshot: app.screenshot())
        acquisition.name = "Acquisizione · testo accessibile"
        acquisition.lifetime = .keepAlways
        add(acquisition)
    }
}
