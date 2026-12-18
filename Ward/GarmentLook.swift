import CoreGraphics
import Foundation
import FoundationModels
import Vision

/// Che cosa mostra un ritaglio: tipo di capo, fantasia e colore. Solo proposte, sempre modificabili.
struct GarmentLook {
    /// Nome in italiano e accordo del colore: "Giacca nera", "Jeans blu".
    struct Kind {
        enum Form { case masculine, feminine, masculinePlural, femininePlural }
        let name: String
        let category: String
        let form: Form
        var pair = false
    }

    var kind: Kind?
    var pattern: String?
    var color: String?
    var several = false
    var isGarment = true
    /// Vero se lo ha riconosciuto il modello o una somiglianza netta.
    var isConfident = false

    var category: String { kind?.category ?? "" }
    var comesInPairs: Bool { kind?.pair ?? false }
    var summary: String { "\(kind?.name ?? "?")\(several ? " (più capi)" : "")\(isGarment ? "" : " (non è un capo)") \(pattern ?? "") \(color ?? "")" }

    /// Dati proposti. `shares` sono i colori misurati sul ritaglio, dal più presente.
    func fields(color shares: [(name: String, share: Double)]?) -> Fields {
        var fields = Fields()
        // Il colore detto dal modello vale solo se c’è davvero sul capo.
        // Tra beige, grigio e bianco decide il modello: dalla sola misura dipendono troppo dalla luce della stanza.
        let pale: Set<String> = ["Avorio", "Beige", "Sabbia", "Grigio", "Bianco"]
        if let color, shares?.contains(where: { $0.name == color && $0.share >= 0.18 }) ?? true
            || (pale.contains(color) && pale.contains(shares?.first?.name ?? "")) { fields.color = color }
        else if let first = shares?.first { fields.color = first.name }
        fields.category = category
        if let kind {
            let detail = (category == "Accessori" || category == "Scarpe" ? nil : pattern) ?? (fields.color == "Non specificato" ? nil : Self.agreed(fields.color, with: kind.form))
            fields.name = [kind.name, detail].compactMap { $0 }.joined(separator: " ")
        }
        return fields
    }

    static func agreed(_ color: String, with form: Kind.Form) -> String {
        let color = color.lowercased()
        let feminine = form == .feminine || form == .femininePlural
        let plural = form == .masculinePlural || form == .femininePlural
        switch color {
        case "nero", "bianco", "rosso", "giallo":
            let stem = String(color.dropLast())
            if plural { return stem + (color == "bianco" ? "h" : "") + (feminine ? "e" : "i") }
            return stem + (feminine ? "a" : "o")
        case "grigio":
            return plural ? (feminine ? "grigie" : "grigi") : (feminine ? "grigia" : "grigio")
        case "marrone", "verde", "arancione":
            return plural ? String(color.dropLast()) + "i" : color
        default: return color
        }
    }

    static func read(_ image: CGImage) async -> GarmentLook {
        if #available(iOS 27, macOS 27, *), let look = await described(by: .default, image) { return look }
        return classified(image)
    }

    // MARK: Modello Apple sul telefono

    @available(iOS 27, macOS 27, *)
    private static func described(by model: SystemLanguageModel, _ image: CGImage) async -> GarmentLook? {
        guard model.isAvailable, model.capabilities.contains(.vision) else { return nil }
        let session = LanguageModelSession(model: model, instructions: """
        You label cut-out pictures for a wardrobe app. The white area around the subject is empty background, not part of it. \
        Judge length by proportions: trousers reach the ankle and are much taller than wide, shorts are about as tall as wide; \
        a dress covers the legs, a top does not.
        """)
        guard let answer = try? await session.respond(generating: Description.self, options: GenerationOptions(samplingMode: .greedy), prompt: {
            "Describe the subject of this picture."
            Attachment(image)
        }).content else { return nil }
        var look = GarmentLook()
        look.several = answer.subject == .severalItems
        look.isGarment = answer.subject != .notClothing
        look.kind = answer.item.kind
        look.pattern = answer.pattern.name
        look.color = answer.color.name
        look.isConfident = look.isGarment && look.kind != nil
        // Le proporzioni correggono gli scambi più comuni del modello.
        let height = Double(image.height) / Double(image.width)
        if answer.item == .shorts, height > 1.5 { look.kind = Item.trousers.kind }
        if answer.item == .dress, height < 1.25 { look.kind = Item.blouse.kind }
        return look
    }

    @available(iOS 26, macOS 26, *)
    @Generable fileprivate struct Description {
        @Guide(description: "oneItem: exactly one garment or accessory, a pair of shoes counts as one. severalItems: two or more different garments, for example a top together with trousers. notClothing: anything that is not worn or carried.")
        var subject: Subject
        @Guide(description: "The most visible item")
        var item: Item
        var pattern: Pattern
        @Guide(description: "The main colour of the item, ignoring the white background")
        var color: Tint
    }

    @available(iOS 26, macOS 26, *)
    @Generable fileprivate enum Subject { case oneItem, severalItems, notClothing }

    @available(iOS 26, macOS 26, *)
    @Generable fileprivate enum Pattern {
        case plain, striped, checked, floral, polkaDot, printed, other
        var name: String? {
            switch self {
            case .striped: "a righe"
            case .checked: "a quadri"
            case .floral: "a fiori"
            case .polkaDot: "a pois"
            case .plain, .printed, .other: nil
            }
        }
    }

    @available(iOS 26, macOS 26, *)
    @Generable fileprivate enum Tint {
        case black, white, grey, ivory, beige, sand, brown, blue, red, burgundy, pink, green, olive, yellow, purple, orange, mixed
        var name: String? {
            switch self {
            case .black: "Nero"
            case .white: "Bianco"
            case .grey: "Grigio"
            case .ivory: "Avorio"
            case .beige: "Beige"
            case .sand: "Sabbia"
            case .brown: "Marrone"
            case .blue: "Blu"
            case .red: "Rosso"
            case .burgundy: "Bordeaux"
            case .pink: "Rosa"
            case .green: "Verde"
            case .olive: "Oliva"
            case .yellow: "Giallo"
            case .purple: "Viola"
            case .orange: "Arancione"
            case .mixed: nil
            }
        }
    }

    @available(iOS 26, macOS 26, *)
    @Generable fileprivate enum Item {
        case coat, jacket, blazer, vest, hoodie, sweatshirt, sweater, cardigan, shirt, blouse, tshirt, polo, tankTop
        case trousers, jeans, shorts, leggings, skirt, dress, jumpsuit
        case shoes, sneakers, boots, sandals, bag, backpack, belt, hat, scarf, gloves, tie, socks, glasses, jewelry, watch, other

        var kind: Kind? {
            switch self {
            case .coat: Kind(name: "Cappotto", category: "Capispalla", form: .masculine)
            case .jacket: Kind(name: "Giacca", category: "Capispalla", form: .feminine)
            case .blazer: Kind(name: "Blazer", category: "Capispalla", form: .masculine)
            case .vest: Kind(name: "Gilet", category: "Capispalla", form: .masculine)
            case .hoodie: Kind(name: "Felpa con cappuccio", category: "Maglieria", form: .feminine)
            case .sweatshirt: Kind(name: "Felpa", category: "Maglieria", form: .feminine)
            case .sweater: Kind(name: "Maglione", category: "Maglieria", form: .masculine)
            case .cardigan: Kind(name: "Cardigan", category: "Maglieria", form: .masculine)
            case .shirt: Kind(name: "Camicia", category: "Camicie", form: .feminine)
            case .blouse: Kind(name: "Blusa", category: "Camicie", form: .feminine)
            case .tshirt: Kind(name: "Maglietta", category: "Magliette", form: .feminine)
            case .polo: Kind(name: "Polo", category: "Magliette", form: .feminine)
            case .tankTop: Kind(name: "Canotta", category: "Magliette", form: .feminine)
            case .trousers: Kind(name: "Pantaloni", category: "Pantaloni", form: .masculinePlural)
            case .jeans: Kind(name: "Jeans", category: "Pantaloni", form: .masculinePlural)
            case .shorts: Kind(name: "Pantaloncini", category: "Pantaloni", form: .masculinePlural)
            case .leggings: Kind(name: "Leggings", category: "Pantaloni", form: .masculinePlural)
            case .skirt: Kind(name: "Gonna", category: "Gonne", form: .feminine)
            case .dress: Kind(name: "Abito", category: "Abiti", form: .masculine)
            case .jumpsuit: Kind(name: "Tuta intera", category: "Abiti", form: .feminine)
            case .shoes: Kind(name: "Scarpe", category: "Scarpe", form: .femininePlural, pair: true)
            case .sneakers: Kind(name: "Sneakers", category: "Scarpe", form: .femininePlural, pair: true)
            case .boots: Kind(name: "Stivali", category: "Scarpe", form: .masculinePlural, pair: true)
            case .sandals: Kind(name: "Sandali", category: "Scarpe", form: .masculinePlural, pair: true)
            case .bag: Kind(name: "Borsa", category: "Accessori", form: .feminine)
            case .backpack: Kind(name: "Zaino", category: "Accessori", form: .masculine)
            case .belt: Kind(name: "Cintura", category: "Accessori", form: .feminine)
            case .hat: Kind(name: "Cappello", category: "Accessori", form: .masculine)
            case .scarf: Kind(name: "Sciarpa", category: "Accessori", form: .feminine)
            case .gloves: Kind(name: "Guanti", category: "Accessori", form: .masculinePlural, pair: true)
            case .tie: Kind(name: "Cravatta", category: "Accessori", form: .feminine)
            case .socks: Kind(name: "Calzini", category: "Accessori", form: .masculinePlural, pair: true)
            case .glasses: Kind(name: "Occhiali", category: "Accessori", form: .masculinePlural)
            case .jewelry: Kind(name: "Gioiello", category: "Accessori", form: .masculine)
            case .watch: Kind(name: "Orologio", category: "Accessori", form: .masculine)
            case .other: nil
            }
        }
    }

    // MARK: Senza Apple Intelligence

    /// Etichette di Vision dalla più precisa alla più generica: vince la prima abbastanza probabile.
    private static let labels: [(id: String, item: Item)] = [
        ("jeans", .jeans), ("hoodie", .hoodie), ("sweatshirt", .sweatshirt), ("cardigan", .cardigan), ("sweater", .sweater),
        ("polo_shirt", .polo), ("t_shirt", .tshirt), ("tshirt", .tshirt), ("tank_top", .tankTop), ("blouse", .blouse),
        ("blazer", .blazer), ("overcoat", .coat), ("coat", .coat), ("vest", .vest), ("jacket", .jacket),
        ("leggings", .leggings), ("shorts", .shorts), ("trousers", .trousers), ("pants", .trousers), ("skirt", .skirt),
        ("wedding_dress", .dress), ("gown", .dress), ("dress", .dress), ("sneaker", .sneakers), ("ski_boot", .boots), ("boot", .boots),
        ("sandal", .sandals), ("high_heel", .shoes), ("shoes", .shoes), ("footwear", .shoes), ("sock", .socks),
        ("backpack", .backpack), ("purse", .bag), ("handbag", .bag), ("belt", .belt), ("baseball_hat", .hat), ("cowboy_hat", .hat),
        ("sunhat", .hat), ("hat", .hat), ("scarf", .scarf), ("glove", .gloves), ("necktie", .tie), ("bowtie", .tie),
        ("sunglasses", .glasses), ("eyeglasses", .glasses), ("jewelry", .jewelry), ("wristwatch", .watch), ("suit", .blazer), ("shirt", .shirt)
    ]

    private static func classified(_ image: CGImage) -> GarmentLook {
        var look = GarmentLook()
        let request = VNClassifyImageRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        var scores: [String: Float] = [:]
        for result in request.results ?? [] { scores[result.identifier.lowercased()] = result.confidence }
        let best = labels.compactMap { label in scores[label.id].map { (label.item, $0) } }.max { $0.1 < $1.1 }
        if let best, best.1 >= 0.25 {
            look.kind = best.0.kind
            look.isConfident = best.1 >= 0.5
        }
        return look
    }
}

/// Colori del capo misurati sui punti del ritaglio, con i nomi che usa WARD.
enum GarmentColor {
    private static let samples: [(name: String, rgb: [UInt32])] = [
        ("Nero", [0x121214, 0x26262A]), ("Bianco", [0xFAFAFA, 0xE9EAEC]), ("Grigio", [0x8B8B8D, 0x55565A, 0xBDBEC1]),
        ("Avorio", [0xF2EAD8]), ("Beige", [0xDCC9AC, 0xCDB99B]), ("Sabbia", [0xC4A77A]), ("Marrone", [0x6A4428, 0x8C5C3A, 0x452B1D]),
        ("Blu", [0x1F45A0, 0x1F3A7A, 0x1A2A5A, 0x18233F, 0x2C3E5E, 0x5D7EA8, 0x8FA9C6, 0x6F87A3, 0x3F7FD0]), ("Indaco", [0x3B3484]),
        ("Rosso", [0xC21F2A, 0xE0403C]), ("Bordeaux", [0x621425, 0x7C2236]), ("Rosa", [0xEBB3C2, 0xD9688C, 0xF3D3D6]),
        ("Verde", [0x2C7D48, 0x1E4632, 0x8FBF95, 0x4FA57A]), ("Oliva", [0x6A6B3B, 0x4A4C2C, 0x8A8858]), ("Giallo", [0xF1CB38, 0xF3E08A]),
        ("Viola", [0x6E3C92, 0xB299D0]), ("Arancione", [0xE5742A, 0xF19A52])
    ]
    private static let swatches = samples.flatMap { sample in sample.rgb.map { (sample.name, lab(Double($0 >> 16 & 255), Double($0 >> 8 & 255), Double($0 & 255))) } }

    static func name(in cutout: CGImage) -> [(name: String, share: Double)]? {
        let w = 96, h = 96
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = rgba.withUnsafeMutableBytes { bytes in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(cutout, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var votes: [String: Int] = [:], total = 0
        for i in 0..<(w * h) where rgba[i * 4 + 3] > 250 {
            let color = lab(Double(rgba[i * 4]), Double(rgba[i * 4 + 1]), Double(rgba[i * 4 + 2]))
            // Ombre e pieghe cambiano la luce più della tinta: la luminosità pesa meno.
            let nearest = swatches.min { distance(color, $0.1) < distance(color, $1.1) }
            if let nearest { votes[nearest.0, default: 0] += 1; total += 1 }
        }
        guard total > 60 else { return nil }
        return votes.map { (name: $0.key, share: Double($0.value) / Double(total)) }.sorted { ($0.share, $1.name) > ($1.share, $0.name) }
    }

    private static func distance(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        let l = (a.0 - b.0) * 0.6, x = a.1 - b.1, y = a.2 - b.2
        return l * l + x * x + y * y
    }

    private static func lab(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        func linear(_ v: Double) -> Double { let v = v / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16.0 / 116 }
        let r = linear(r), g = linear(g), b = linear(b)
        let x = f((0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047)
        let y = f(0.2126 * r + 0.7152 * g + 0.0722 * b)
        let z = f((0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883)
        return (116 * y - 16, 500 * (x - y), 200 * (y - z))
    }
}
