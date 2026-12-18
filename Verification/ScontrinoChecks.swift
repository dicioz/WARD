import AppKit
import Foundation

// xcrun swiftc -module-cache-path "$PWD/.swift-module-cache" Ward/Fields.swift Ward/Receipt.swift Verification/ScontrinoChecks.swift -o ../scontrino-checks
@main struct ScontrinoChecks {
    @MainActor static func main() async throws {
        let receipt = [
            "STUDIO MODA",
            "Via Roma 10",
            "DOCUMENTO COMMERCIALE",
            "Felpa cotone SKU FLP008 Taglia M 29,99 EUR",
            "Jeans dritti",
            "Cod. articolo JNS-502",
            "Taglia 42",
            "49,90",
            "Marca: Tela",
            "SUBTOTALE 79,89",
            "SCONTO -5,00",
            "TOTALE EUR 74,89",
            "BANCOMAT 74,89"
        ]
        let rows = ReceiptParser.parse(pages: [receipt.joined(separator: "\n")])
        precondition(rows.count == 2, "Attese due righe, trovate \(rows.map(\.title))")
        precondition(rows[0].fields.name == "Felpa cotone" && rows[0].fields.size == "M")
        precondition(rows[0].receipt.store == "STUDIO MODA" && rows[0].receipt.code == "FLP008" && rows[0].receipt.price == "29,99")
        precondition(rows[1].fields.name == "Jeans dritti" && rows[1].fields.brand == "Tela" && rows[1].fields.size == "42")
        precondition(rows[1].receipt.code == "JNS-502" && rows[1].receipt.price == "49,90")

        let alternate = ReceiptParser.parse(pages: ["DENIM SHOP\n085510 39.95\nSUBTOTAL 39.95\nPayment card 39.95"])
        precondition(alternate.count == 1 && alternate[0].receipt.code == "085510" && alternate[0].fields.name.isEmpty)
        precondition(alternate[0].canSave && !alternate[0].selected, "Una riga dubbia non va preselezionata")
        let url = rows[1].receipt.searchURL(name: rows[1].fields.name, brand: rows[1].fields.brand)!
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
        precondition(query == "STUDIO MODA Tela JNS-502")
        precondition(ReceiptDetails(page: "https://example.com/jeans").pageURL != nil)
        precondition(ReceiptDetails(page: "file:///etc/hosts").pageURL == nil)
        precondition(!ReceiptArticle(receipt: ReceiptDetails(code: "FLP008", page: "test")).canSave)
        print("PASS — parser, righe con solo codice, esclusione dei totali e ricerca mirata")

        // Le righe lette il 16 dicembre 2026 da uno scontrino vero, con i numeri cambiati e le colonne mescolate.
        let scrambled = """
        ZARA
        STAN 00512 81734620
        A. ID A0000000031010
        Commere 12345678
        Num tel:+39 800 123456 79,95
        350000000000012
        GIACCA A VENT 65,53
        004321
        0123 0456 2026-12-12T19:54:04 11000016
        00000000004
        MATRICOLA SERVER RT SBSDP000000 MAIRICOLA CASSA N. 11000015 LOTTERIA
        Strada Carugate(MI) prov.208-20061
        Registro Pile n. IT00000P00000000
        SUA 0123456789012 22,00
        Registro AEE Nº IT00000000000000
        AUT 123456
        """
        let junk = ReceiptParser.parse(pages: [scrambled])
        precondition(junk.map(\.fields.name) == ["GIACCA A VENT"], "Trovate \(junk.map(\.title))")
        precondition(junk[0].selected && junk[0].receipt.store == "ZARA")

        let printed: [(String, String, String)] = [
            ("ZARA", "", ""), ("ZARA ITALIA S.R.L.", "", ""), ("Strada Padana 208", "", ""), ("20061 Carugate (MI)", "", ""),
            ("P.IVA 01234567890", "", ""), ("Num tel: +39 800 123456", "", ""), ("DOCUMENTO COMMERCIALE", "", ""),
            ("di vendita o prestazione", "", ""), ("DESCRIZIONE", "IVA", "PREZZO(€)"),
            ("GIACCA A VENTO", "22,00%", "79,95"), ("0123456789012", "", ""), ("T-SHIRT BASIC", "22,00%", "12,95"),
            ("Taglia M", "", ""), ("SHOPPER CARTA", "22,00%", "0,10"),
            ("SUBTOTALE", "", "93,00"), ("TOTALE COMPLESSIVO", "", "93,00"), ("di cui IVA", "", "16,77"),
            ("Pagamento elettronico", "", "93,00"), ("Importo pagato", "", "93,00"), ("12-12-2026 19:54", "", ""),
            ("DOCUMENTO N. 0866-0156", "", ""), ("RT 99SBS000000", "", ""), ("MASTERCARD", "", "93,00"),
            ("AUT. 123456  STAN 000613", "", ""), ("Registro Pile n. IT00000P00000000", "", ""),
            ("Cambio scarpe e borse entro 30 giorni", "", ""), ("GRAZIE E ARRIVEDERCI", "", "")
        ]
        let realistic = ReceiptParser.parse(pages: [printed.map { [$0.0, $0.1, $0.2].filter { !$0.isEmpty }.joined(separator: " ") }.joined(separator: "\n")])
        func checkRealistic(_ rows: [ReceiptArticle], _ origin: String) {
            precondition(rows.count == 2, "\(origin): \(rows.map(\.title))")
            precondition(rows[0].fields.name == "GIACCA A VENTO" && rows[0].receipt.price == "79,95", "\(origin): \(rows[0])")
            precondition(rows[0].receipt.code == "0123456789012" && rows[0].receipt.store.hasPrefix("ZARA"), "\(origin): \(rows[0])")
            precondition(rows[1].fields.name.hasPrefix("T-SHIRT") && rows[1].fields.size == "M" && rows[1].receipt.price == "12,95", "\(origin): \(rows[1])")
        }
        checkRealistic(realistic, "testo")

        let groceries = ReceiptParser.parse(pages: ["MERCATO ROSSI\nVia Roma 1\nTel 02 1234567\nPANE 2,50\nTOTALE 2,50"])
        precondition(groceries.allSatisfy { !$0.selected }, "Senza capi non va preselezionato nulla")
        precondition(ReceiptParser.parse(pages: ["ZARA\nTel 02 1234567\nP.IVA 01234567890\nMATRICOLA 99SBS000000"]).isEmpty)
        let counted = ReceiptParser.parse(pages: ["NEGOZIO\n2 x PANTALONI 59,90\nCAPPOTTO LANA\n1 x 1.299,00\nRESO FELPA -20,00\nTOTALE 1.358,90"])
        precondition(counted.map(\.fields.name) == ["PANTALONI", "CAPPOTTO LANA"] && counted[1].receipt.price == "1.299,00", "\(counted)")
        let fleece = ReceiptParser.parse(pages: ["NEGOZIO\nFELPA IN PILE 39,90\nTOTALE 39,90\nRegistro Pile n. IT00000P00000000"])
        precondition(fleece.map(\.fields.name) == ["FELPA IN PILE"])
        print("PASS — scontrino realistico: solo i capi, nessun dato del negozio o del pagamento")

        // Le colonne disegnate lontane, e il foglio un po' storto, provano la ricomposizione delle righe.
        for angle in [0.0, 2.0, -2.5] {
            let picture = NSImage(size: NSSize(width: 1300, height: 1900), flipped: true) { bounds in
                NSColor.white.setFill()
                NSBezierPath(rect: bounds).fill()
                let turn = NSAffineTransform()
                turn.translateX(by: 650, yBy: 950)
                turn.rotate(byDegrees: angle)
                turn.translateX(by: -650, yBy: -950)
                turn.concat()
                for (index, line) in printed.enumerated() {
                    for (text, x) in [(line.0, 110.0), (line.1, 760.0), (line.2, 1010.0)] {
                        (text as NSString).draw(at: CGPoint(x: x, y: 110 + Double(index) * 62), withAttributes: [
                            .foregroundColor: NSColor.black,
                            .font: NSFont.monospacedSystemFont(ofSize: 32, weight: .regular)
                        ])
                    }
                }
                return true
            }
            let data = NSBitmapImageRep(data: picture.tiffRepresentation!)!.representation(using: .png, properties: [:])!
            let text = await ReceiptOCR.transcripts([data])
            checkRealistic(ReceiptParser.parse(pages: text), "foto a \(angle)°\n\(text.joined())")
        }
        print("PASS — OCR Vision su scontrino a colonne, dritto e storto")

        // A rendered fixture exercises Vision without relying on a private receipt.
        let image = NSImage(size: NSSize(width: 1280, height: 980), flipped: true) { bounds in
            NSColor.white.setFill()
            NSBezierPath(rect: bounds).fill()
            for (index, line) in receipt.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 70, y: 58 + index * 64), withAttributes: [
                    .foregroundColor: NSColor.black,
                    .font: NSFont.monospacedSystemFont(ofSize: 36, weight: .medium)
                ])
            }
            return true
        }
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let scanned = await ReceiptOCR.read([png])
        precondition(scanned.count == 2, "OCR: \(scanned.map { "\($0.title) / \($0.receipt.code)" })")
        precondition(scanned[0].fields.name == "Felpa cotone" && scanned[0].receipt.code == "FLP008")
        precondition(scanned[1].receipt.code == "JNS-502" && scanned[1].fields.size == "42")
        print("PASS — OCR Vision su immagine di scontrino di prova")
    }
}
