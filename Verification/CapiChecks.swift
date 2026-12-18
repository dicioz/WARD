import CoreGraphics
import Foundation

/// Controlla l’aggiunta automatica: nomi, colori, coppie di scarpe, ritocco e separazione di più capi.
@main
enum CapiChecks {
    static func main() async throws {
        // Nomi
        expect(GarmentLook.agreed("Nero", with: .femininePlural) == "nere", "nere")
        expect(GarmentLook.agreed("Bianco", with: .masculinePlural) == "bianchi", "bianchi")
        expect(GarmentLook.agreed("Bianco", with: .femininePlural) == "bianche", "bianche")
        expect(GarmentLook.agreed("Grigio", with: .masculinePlural) == "grigi", "grigi")
        expect(GarmentLook.agreed("Verde", with: .femininePlural) == "verdi", "verdi")
        expect(GarmentLook.agreed("Blu", with: .feminine) == "blu", "blu")
        let jacket = GarmentLook.Kind(name: "Giacca", category: "Capispalla", form: .feminine)
        let shoes = GarmentLook.Kind(name: "Scarpe", category: "Scarpe", form: .femininePlural, pair: true)
        var fields = GarmentLook(kind: jacket, color: "Rosso").fields(color: [("Nero", 0.9)])
        expect(fields.color == "Nero" && fields.name == "Giacca nera", "un colore che non c’è sul capo va scartato: \(fields.name)")
        fields = GarmentLook(kind: jacket, pattern: "a quadri", color: "Nero").fields(color: [("Nero", 0.9)])
        expect(fields.name == "Giacca a quadri" && fields.category == "Capispalla", "fantasia nel nome")
        fields = GarmentLook().fields(color: nil)
        expect(fields.name.isEmpty && fields.category.isEmpty, "senza riconoscimento non si inventa niente")

        // Colori
        for (name, rgb) in [("Nero", 0x141414), ("Bianco", 0xF8F8F8), ("Rosso", 0xC8202A), ("Blu", 0x223C74), ("Indaco", 0x3F3590)] {
            let found = GarmentColor.name(in: plain(rgb))?.first?.name
            expect(found == name, "\(name) letto come \(found ?? "niente")")
        }

        // Due scarpe vicine diventano un capo, una borsa no
        func piece(_ x: Int, _ kind: GarmentLook.Kind) -> GarmentFinder.Piece {
            .init(matte: matte { px, py in (x..<x + 60).contains(px) && (80..<200).contains(py) }, look: GarmentLook(kind: kind), confidence: .recognized)
        }
        expect(GarmentFinder.pairingShoes([piece(40, shoes), piece(120, shoes)]).count == 1, "paio di scarpe")
        expect(GarmentFinder.pairingShoes([piece(40, shoes), piece(120, jacket)]).count == 2, "scarpe e giacca restano separate")

        // La maschera salvata per il ritocco torna uguale, con l’alto in alto
        let top = matte { x, y in y < 100 && (50..<250).contains(x) }
        let copy = top.maskImage.flatMap { ForegroundMatte(mask: $0, width: 300, height: 300) }
        expect(copy?.bounds == top.bounds && top.bounds?.minY == 0, "maschera del ritocco capovolta o spostata")

        // Un capo appena storto si raddrizza, uno dritto non si tocca
        let upright = matte { x, y in (120..<180).contains(x) && (30..<270).contains(y) }
        expect(abs(upright.tilt() ?? 0) < 0.03, "capo dritto ruotato")
        let angle = 10 * Double.pi / 180
        let leaning = matte { x, y in
            let dx = Double(x) - 150, dy = Double(y) - 150
            return abs(dx * cos(angle) + dy * sin(angle)) < 25 && abs(dy * cos(angle) - dx * sin(angle)) < 115
        }
        expect(abs(abs(leaning.tilt() ?? 0) - angle) < 0.03, "capo storto non raddrizzato: \(leaning.tilt() ?? 0)")
        print("OK · nomi, colori, coppie, maschera e inclinazione")

        // Foto vere
        await GarmentFinder.prepare()
        let shirt = try Data(contentsOf: URL(fileURLWithPath: "Verification/maglia-test.jpg"))
        let one = try await GarmentFinder.find(in: shirt)
        expect(one.count == 1 && one.first?.original == shirt, "un capo solo conserva la foto originale: \(one.count)")
        guard let garment = one.first, let cutout = Foreground.orientedImage(garment.cutout.png, pixels: 700) else { return }
        print("OK · foto con un capo: \(garment.fields.name), \(garment.fields.category)")
        let two = try await GarmentFinder.find(in: scene(cutout))
        expect(two.count == 2, "due capi affiancati, trovati \(two.count)")
        print("OK · foto con due capi: \(two.map(\.fields.name).joined(separator: ", "))")
        for path in CommandLine.arguments.dropFirst() {
            let found = try await GarmentFinder.find(in: Data(contentsOf: URL(fileURLWithPath: path)))
            print("\(path): \(found.map(\.fields.name).joined(separator: ", "))")
        }
    }

    private static func expect(_ condition: Bool, _ message: String) {
        guard !condition else { return }
        print("ERRORE · \(message)")
        exit(EXIT_FAILURE)
    }

    private static func matte(_ inside: (Int, Int) -> Bool) -> ForegroundMatte {
        ForegroundMatte(width: 300, height: 300, alpha: (0..<90_000).map { inside($0 % 300, $0 / 300) ? 255 : 0 })!
    }

    private static func canvas(_ width: Int, _ height: Int) -> CGContext {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    private static func fill(_ context: CGContext, _ rgb: Int) {
        context.setFillColor(CGColor(srgbRed: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255, alpha: 1))
    }

    private static func plain(_ rgb: Int) -> CGImage {
        let context = canvas(80, 80)
        fill(context, rgb)
        context.fill(CGRect(x: 10, y: 10, width: 60, height: 60))
        return context.makeImage()!
    }

    /// Lo stesso capo due volte sullo stesso piano, il secondo tinto di un altro colore.
    private static func scene(_ cutout: CGImage) -> Data {
        let context = canvas(1600, 1100)
        fill(context, 0xD9D4CC)
        context.fill(CGRect(x: 0, y: 0, width: 1600, height: 1100))
        let scale = min(640 / Double(cutout.width), 900 / Double(cutout.height))
        let size = CGSize(width: Double(cutout.width) * scale, height: Double(cutout.height) * scale)
        for (index, center) in [430.0, 1170.0].enumerated() {
            let frame = CGRect(x: center - size.width / 2, y: 550 - size.height / 2, width: size.width, height: size.height)
            context.draw(cutout, in: frame)
            guard index == 1 else { continue }
            context.saveGState()
            context.clip(to: frame, mask: cutout)
            context.setBlendMode(.multiply)
            fill(context, 0x8E2F2F)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.fill(frame)
            context.endTransparencyLayer()
            context.restoreGState()
        }
        return Foreground.encoded(context.makeImage()!, as: .jpeg)!
    }
}
