import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision
#if canImport(UIKit)
import UIKit
#endif

enum Foreground {
    enum Confidence: String {
        case recognized
        case needsReview
    }

    struct Proposal {
        let png: Data
        let confidence: Confidence
        /// Maschera in grigi, della misura della foto analizzata: serve a ritoccare il ritaglio.
        var mask: Data?
        /// Rotazione già applicata al ritaglio, in radianti e in senso antiorario.
        var rotation = 0.0

        /// Lo stesso ritaglio con un’altra maschera o un’altra rotazione. Una correzione fatta a mano vale come conferma.
        func rendered(from original: Data, mask: CGImage? = nil, rotation: Double? = nil) -> Proposal? {
            guard let photo = orientedImage(original, pixels: 2200),
                  let shape = mask ?? self.mask.flatMap({ orientedImage($0, pixels: 2200) }),
                  let matte = ForegroundMatte(mask: shape, width: photo.width, height: photo.height),
                  let png = matte.png(from: photo, rotation: rotation ?? self.rotation, diagnostic: nil) else { return nil }
            return Proposal(png: png, confidence: mask == nil ? confidence : .recognized,
                            mask: mask.flatMap { encoded($0, as: .png) } ?? self.mask, rotation: rotation ?? self.rotation)
        }
    }

    typealias Diagnostic = (String) -> Void
    static let renderContext = CIContext()

    #if canImport(UIKit)
    static func preview(_ bytes: Data, pixels: Int) -> UIImage? {
        orientedImage(bytes, pixels: pixels).map { UIImage(cgImage: $0) }
    }
    #endif

    static func orientedImage(_ bytes: Data, pixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels
        ] as CFDictionary)
    }

    static func encoded(_ image: CGImage, as type: UTType, quality: Double = 0.92) -> Data? {
        let data = NSMutableData()
        guard let encoder = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(encoder, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(encoder) ? data as Data : nil
    }

    static func analyze(_ bytes: Data, diagnostic: Diagnostic? = nil) throws -> Proposal? {
        guard let source = orientedImage(bytes, pixels: 2200) else { throw CocoaError(.fileReadCorruptFile) }
        let original = try candidates(in: source, pass: "originale", diagnostic: diagnostic)
        var ranked = original
        if let best = original.max(by: { $0.score < $1.score }),
           best.confidence == .recognized, best.geometry.borderSides < 2,
           let matte = best.matte(), let contrast = matte.boundaryContrast(in: source), contrast >= 34 {
            diagnostic?("Contrasto al bordo \(Int(contrast)); basta la segmentazione originale")
        } else if let adjusted = enhancedCopy(of: source) {
            do {
                ranked += try candidates(in: adjusted, pass: "contrasto", diagnostic: diagnostic)
            } catch {
                diagnostic?("Seconda segmentazione non disponibile: \(error.localizedDescription)")
            }
        }

        for candidate in ranked.sorted(by: { $0.score > $1.score }) {
            guard var matte = candidate.matte() else { continue }
            matte.trimBackgroundSpill(in: source, diagnostic: diagnostic)
            guard let png = matte.png(from: source, diagnostic: diagnostic) else { continue }
            diagnostic?("Scelta: \(candidate.pass)#\(candidate.instance), \(candidate.confidence.rawValue), score \(f(candidate.score))")
            return Proposal(png: png, confidence: candidate.confidence,
                            mask: matte.maskImage.flatMap { encoded($0, as: .png) })
        }
        diagnostic?("Nessuna maschera utilizzabile")
        return nil
    }

    /// Maschere dei soggetti separati che sono di sicuro capi. Con uno solo conviene `analyze`, che prova anche altre strade.
    static func separateGarments(in source: CGImage, diagnostic: Diagnostic? = nil) throws -> [ForegroundMatte] {
        let garments = try candidates(in: source, pass: "separati", diagnostic: diagnostic).filter { $0.confidence == .recognized }
        guard garments.count > 1 else { return [] }
        return garments.prefix(12).compactMap { candidate in
            var matte = candidate.matte()
            matte?.trimBackgroundSpill(in: source, diagnostic: diagnostic)
            return matte
        }
    }

    private struct Geometry {
        var count = 0
        var left = Int.max, right = 0, top = Int.max, bottom = 0
        var sumX = 0, sumY = 0

        mutating func add(x: Int, y: Int) {
            count += 1
            left = min(left, x); right = max(right, x)
            top = min(top, y); bottom = max(bottom, y)
            sumX += x; sumY += y
        }

        func measured(width: Int, height: Int) -> Metrics {
            let w = Double(width), h = Double(height)
            let x = Double(sumX) / Double(count) / w
            let y = Double(sumY) / Double(count) / h
            let bounds = CGRect(x: Double(left) / w, y: Double(top) / h,
                                width: Double(right - left + 1) / w, height: Double(bottom - top + 1) / h)
            let sides = [bounds.minX <= 0.02, bounds.minY <= 0.02, bounds.maxX >= 0.98, bounds.maxY >= 0.98]
            return Metrics(area: Double(count) / (w * h), centerDistance: hypot(x - 0.5, y - 0.5),
                           borderSides: sides.count(where: { $0 }), bounds: bounds)
        }
    }

    private struct Metrics {
        let area: Double
        let centerDistance: Double
        let borderSides: Int
        let bounds: CGRect

        var usable: Bool {
            area >= 0.008 && area < 0.88 && bounds.width >= 0.055 && bounds.height >= 0.055
                && !(borderSides >= 3 && area > 0.36)
                && !(area < 0.055 && borderSides > 0 && centerDistance > 0.31)
        }

        var score: Double {
            min(area, 0.27) * 1.45 - centerDistance * 0.65 - Double(borderSides) * 0.13
                - max(0, area - 0.56) * 1.6
        }
    }

    private struct Candidate {
        let observation: VNInstanceMaskObservation
        let handler: VNImageRequestHandler
        let instance: Int
        let pass: String
        let geometry: Metrics
        let confidence: Confidence
        let score: Double

        func matte() -> ForegroundMatte? {
            guard let buffer = try? observation.generateScaledMaskForImage(forInstances: IndexSet(integer: instance),
                                                                            from: handler) else { return nil }
            return ForegroundMatte(buffer)
        }
    }

    private static func candidates(in image: CGImage, pass: String, diagnostic: Diagnostic?) throws -> [Candidate] {
        let handler = VNImageRequestHandler(cgImage: image)
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])
        guard let observation = request.results?.first else { return [] }
        let mask = observation.instanceMask
        let values = ForegroundMatte.withBytes(mask) { bytes, width, height, stride in
            var instances = Array(repeating: Geometry(), count: 256)
            for y in 0..<height {
                for x in 0..<width {
                    let id = Int(bytes[y * stride + x])
                    if id > 0 { instances[id].add(x: x, y: y) }
                }
            }
            return instances
        }
        guard let values else { return [] }
        let width = CVPixelBufferGetWidth(mask), height = CVPixelBufferGetHeight(mask)
        diagnostic?("\(pass): \(observation.allInstances.count) istanze")
        var candidates: [Candidate] = []
        for id in observation.allInstances {
            guard values.indices.contains(id), values[id].count > 0 else { continue }
            let geometry = values[id].measured(width: width, height: height)
            let bounds = geometry.bounds
            let stats = "area=\(f(geometry.area * 100))%, centro=\(f(geometry.centerDistance)), lati=\(geometry.borderSides), box=[\(f(bounds.minX)),\(f(bounds.minY)),\(f(bounds.width)),\(f(bounds.height))]"
            guard geometry.usable else {
                diagnostic?("\(pass)#\(id) \(stats), esclusa per geometria")
                continue
            }
            let selection = IndexSet(integer: id)
            let image = (try? observation.generateMaskedImage(ofInstances: selection, from: handler, croppedToInstancesExtent: true))
                .flatMap { buffer in
                    let image = CIImage(cvPixelBuffer: buffer)
                    return renderContext.createCGImage(image, from: image.extent)
                }
            let evidence = image.flatMap { try? classify($0) } ?? Evidence()
            let labels = evidence.labels.joined(separator: ", ")
            if geometry.area < 0.055 && geometry.centerDistance > 0.33 && evidence.garment < 0.14 {
                diagnostic?("\(pass)#\(id) \(stats), esclusa come elemento marginale, [\(labels)]")
                continue
            }
            if evidence.background >= 0.28 && evidence.background > evidence.garment * 1.75 && !evidence.recognized {
                diagnostic?("\(pass)#\(id) \(stats), esclusa come sfondo, [\(labels)]")
                continue
            }
            let score = geometry.score + evidence.garment * 1.8 - evidence.background * 0.55
                + (evidence.recognized ? 0.32 : 0) - (pass == "originale" ? 0 : 0.045)
            diagnostic?("\(pass)#\(id) \(stats), abbigliamento=\(f(evidence.garment)), sfondo=\(f(evidence.background)), score=\(f(score)), [\(labels)]")
            candidates.append(Candidate(observation: observation, handler: handler, instance: id, pass: pass, geometry: geometry,
                                        confidence: evidence.recognized ? .recognized : .needsReview, score: score))
        }
        return candidates
    }

    private static func enhancedCopy(of source: CGImage) -> CGImage? {
        let original = CIImage(cgImage: source)
        let adjusted = original.applyingFilter("CIHighlightShadowAdjust", parameters: ["inputShadowAmount": 0.32])
            .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.19])
        return renderContext.createCGImage(adjusted, from: original.extent)
    }

    struct Evidence {
        var garment = 0.0
        var background = 0.0
        var recognized = false
        var labels: [String] = []
    }

    private static let garmentLabels: Set<String> = [
        "clothing", "garment", "apparel", "outerwear", "underwear", "sportswear", "uniform", "fashion",
        "shirt", "t_shirt", "tshirt", "polo_shirt", "blouse", "top", "tank_top", "sweater", "sweatshirt",
        "jumper", "pullover", "cardigan", "hoodie", "jacket", "coat", "overcoat", "lab_coat", "suit", "blazer",
        "vest", "waistcoat", "jeans", "denim", "pants", "trousers", "leggings", "shorts", "skirt", "dress",
        "wedding_dress", "gown", "swimsuit", "wetsuit", "lifejacket", "footwear", "shoe", "shoes",
        "sneaker", "sneakers", "boot", "boots", "ski_boot", "sandal", "sandals", "sock", "socks", "hat",
        "baseball_hat", "cowboy_hat", "sunhat", "glove", "glove_other", "scarf", "necktie", "bowtie", "purse", "handbag"
    ]

    private static let backgroundLabels: Set<String> = [
        "bed", "bedroom", "mattress", "blanket", "quilt", "bedspread", "sheet", "bedding", "duvet",
        "pillow", "cushion", "sofa", "couch", "furniture", "carpet", "rug", "floor", "flooring",
        "ground", "landscape", "sky", "night_sky", "outdoor", "cloud", "sun", "mountain", "hill", "field", "grass",
        "plant", "tree", "body_of_water", "road", "pavement", "hanger", "clothes_hanger", "ball", "document"
    ]

    static func recognizesGarment(_ candidate: CGImage) throws -> Bool {
        try classify(candidate).recognized
    }

    static func classify(_ candidate: CGImage) throws -> Evidence {
        let request = VNClassifyImageRequest()
        try VNImageRequestHandler(cgImage: candidate).perform([request])
        let results = request.results ?? []
        func key(_ id: String) -> String {
            id.lowercased().replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_")
        }
        let garment = results.lazy.filter { garmentLabels.contains(key($0.identifier)) }.map(\.confidence).max() ?? 0
        let background = results.lazy.filter { backgroundLabels.contains(key($0.identifier)) }.map(\.confidence).max() ?? 0
        let silhouette = garment >= 0.045 && hasTrouserSilhouette(candidate)
        let illustration = results.prefix(5).contains { $0.identifier == "illustrations" || $0.identifier == "art" }
            && hasIllustratedShirtSilhouette(candidate)
        let solid = garment >= 0.28 && garment >= background * 0.85
        return Evidence(garment: Double(garment), background: Double(background), recognized: solid || silhouette || illustration,
                        labels: results.prefix(8).map { "\($0.identifier)=\(f(Double($0.confidence)))" })
    }

    static func f(_ value: Double) -> String { String(format: "%.3f", value) }

    private static let rgbaInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

    private static func hasIllustratedShirtSilhouette(_ candidate: CGImage) -> Bool {
        let aspect = Double(candidate.width) / Double(candidate.height)
        guard (0.72...1.35).contains(aspect) else { return false }
        let side = 48
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        return rgba.withUnsafeMutableBytes { pixels in
            guard let context = CGContext(data: pixels.baseAddress, width: side, height: side,
                bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { return false }
            context.draw(candidate, in: CGRect(x: 0, y: 0, width: side, height: side))
            let outline = CGMutablePath()
            let points: [CGPoint] = [
                .init(x: 0, y: 0.28), .init(x: 0.21, y: 0.06), .init(x: 0.38, y: 0),
                .init(x: 0.62, y: 0), .init(x: 0.79, y: 0.06), .init(x: 1, y: 0.28),
                .init(x: 0.84, y: 0.45), .init(x: 0.72, y: 0.36), .init(x: 0.73, y: 1),
                .init(x: 0.27, y: 1), .init(x: 0.28, y: 0.36), .init(x: 0.16, y: 0.45)
            ]
            outline.addLines(between: points)
            outline.closeSubpath()
            var intersection = 0, union = 0
            for y in 0..<side {
                for x in 0..<side {
                    let opaque = pixels[(y * side + x) * 4 + 3] >= 128
                    let inside = outline.contains(CGPoint(x: (Double(x) + 0.5) / Double(side),
                                                         y: (Double(y) + 0.5) / Double(side)))
                    if opaque || inside { union += 1 }
                    if opaque && inside { intersection += 1 }
                }
            }
            return Double(intersection) / Double(max(union, 1)) >= 0.90
        }
    }

    private static func hasTrouserSilhouette(_ image: CGImage) -> Bool {
        guard (0.25...1.20).contains(Double(image.width) / Double(image.height)) else { return false }
        let side = 64
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        return pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side,
                bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: rgbaInfo) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))

            func opaque(_ x: Int, _ y: Int) -> Bool { bytes[(y * side + x) * 4 + 3] >= 128 }
            let center = 28..<36
            // The waist should connect both sides, with an open gap lower down.
            let waistRows = (10..<24).filter { y in (17..<47).allSatisfy { opaque($0, y) } }
            guard waistRows.count >= 10 else { return false }
            let splitRows = (40..<58).filter { y in
                center.allSatisfy { !opaque($0, y) }
                    && (0..<28).filter { opaque($0, y) }.count >= 8
                    && (36..<64).filter { opaque($0, y) }.count >= 8
            }
            return splitRows.count >= 13
        }
    }

}
