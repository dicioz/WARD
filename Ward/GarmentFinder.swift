import CoreImage
import Vision

/// Trova i capi in una foto e li separa uno per uno, tutto sul telefono.
/// Con iOS 27 usa la segmentazione guidata di Vision, che distingue anche i capi che si toccano o un paio di jeans dal copriletto.
/// Prima di iOS 27, o finché iOS non ha scaricato quel modello, usa i soggetti in primo piano.
enum GarmentFinder {
    struct Found {
        /// Foto da conservare: l’originale se il capo è uno solo, altrimenti la sua parte di foto.
        let original: Data
        let cutout: Foreground.Proposal
        let fields: Fields
    }

    /// iOS scarica il modello da Apple una volta sola. Nessuna foto lascia il telefono.
    static func prepare() async {
        guard #available(iOS 27, macOS 27, *) else { return }
        await SegmentationModel.shared.prepare()
    }

    /// I capi della foto, dall’alto in basso. Vuoto se non ce n’è nessuno riconoscibile.
    static func find(in bytes: Data, diagnostic: Foreground.Diagnostic? = nil) async throws -> [Found] {
        guard let photo = Foreground.orientedImage(bytes, pixels: 2200) else { throw CocoaError(.fileReadCorruptFile) }
        if #available(iOS 27, macOS 27, *), let pieces = try? await Segmenter(photo: photo, diagnostic: diagnostic).garments(), !pieces.isEmpty {
            try Task.checkCancellation()
            let found = pieces.compactMap { piece in
                finished(piece, photo: photo, bytes: bytes, alone: pieces.count == 1, diagnostic: diagnostic)
            }
            if !found.isEmpty { return found }
        }
        return try await subjects(in: bytes, photo: photo, diagnostic: diagnostic)
    }

    /// Il solo capo di una categoria addosso a chi posa nella foto di un negozio. Nil se non c’è nessuno o se non si distingue.
    static func worn(_ category: String, in bytes: Data, diagnostic: Foreground.Diagnostic? = nil) async -> Found? {
        guard #available(iOS 27, macOS 27, *), let photo = Foreground.orientedImage(bytes, pixels: 2200),
              let piece = try? await Segmenter(photo: photo, diagnostic: diagnostic).worn(category) else { return nil }
        return finished(piece, photo: photo, bytes: bytes, alone: true, diagnostic: diagnostic)
    }

    struct Piece {
        var matte: ForegroundMatte
        var look: GarmentLook
        var confidence: Foreground.Confidence
    }

    private static func finished(_ piece: Piece, photo: CGImage, bytes: Data, alone: Bool, diagnostic: Foreground.Diagnostic?) -> Found? {
        guard let box = piece.matte.bounds else { return nil }
        var photo = photo, matte = piece.matte, original = bytes
        if !alone {
            // Un po’ di contorno serve per ritoccare il ritaglio e recuperare ciò che manca.
            let area = box.insetBy(dx: -box.width * 0.12 - 12, dy: -box.height * 0.12 - 12).integral
                .intersection(CGRect(x: 0, y: 0, width: photo.width, height: photo.height))
            guard let part = photo.cropping(to: area), let partMatte = matte.cropped(to: area),
                  let jpeg = Foreground.encoded(part, as: .jpeg) else { return nil }
            (photo, matte, original) = (part, partMatte, jpeg)
        }
        let rotation = matte.tilt() ?? 0
        guard let png = matte.png(from: photo, rotation: rotation, diagnostic: diagnostic),
              let mask = matte.maskImage.flatMap({ Foreground.encoded($0, as: .png) }) else { return nil }
        let image = Foreground.orientedImage(png, pixels: 640)
        let fields = piece.look.fields(color: image.flatMap(GarmentColor.name))
        return Found(original: original, cutout: .init(png: png, confidence: piece.confidence, mask: mask, rotation: rotation), fields: fields)
    }

    /// Prima di iOS 27: ogni soggetto in primo piano riconosciuto come capo.
    private static func subjects(in bytes: Data, photo: CGImage, diagnostic: Foreground.Diagnostic?) async throws -> [Found] {
        let mattes = try Foreground.separateGarments(in: photo, diagnostic: diagnostic)
        if mattes.count > 1 {
            var pieces: [Piece] = []
            for matte in mattes {
                guard let png = matte.png(from: photo, diagnostic: nil), let image = Foreground.orientedImage(png, pixels: 512) else { continue }
                pieces.append(Piece(matte: matte, look: await GarmentLook.read(image), confidence: .recognized))
            }
            pieces = pairingShoes(pieces)
            return pieces.compactMap { finished($0, photo: photo, bytes: bytes, alone: pieces.count == 1, diagnostic: diagnostic) }
        }
        guard let proposal = try Foreground.analyze(bytes, diagnostic: diagnostic) else { return [] }
        let image = Foreground.orientedImage(proposal.png, pixels: 640)
        let look = if let image { await GarmentLook.read(image) } else { GarmentLook() }
        return [Found(original: bytes, cutout: proposal, fields: look.fields(color: image.flatMap(GarmentColor.name)))]
    }

    /// Due scarpe vicine e grandi uguali sono un capo solo, così come guanti e calzini.
    static func pairingShoes(_ pieces: [Piece]) -> [Piece] {
        var result: [Piece] = []
        for piece in pieces {
            guard piece.look.comesInPairs, let box = piece.matte.bounds,
                  let mate = result.firstIndex(where: { other in
                      guard other.look.comesInPairs, other.look.category == piece.look.category, let mateBox = other.matte.bounds else { return false }
                      let size = max(box.width, box.height), mateSize = max(mateBox.width, mateBox.height)
                      let gap = hypot(max(0, max(box.minX - mateBox.maxX, mateBox.minX - box.maxX)),
                                      max(0, max(box.minY - mateBox.maxY, mateBox.minY - box.maxY)))
                      return max(size, mateSize) < min(size, mateSize) * 1.7 && gap < min(size, mateSize) * 0.6
                  }) else { result.append(piece); continue }
            result[mate].matte.formUnion(piece.matte)
        }
        return result
    }
}

// MARK: - Segmentazione guidata

/// Il modello resta pronto solo finché esiste la richiesta che lo ha scaricato: la si conserva qui.
@available(iOS 27, macOS 27, *)
private actor SegmentationModel {
    static let shared = SegmentationModel()
    private let holder = GenerateIterativeSegmentationRequest(seedPoint: NormalizedPoint(x: 0.5, y: 0.5))
    private var download: Task<Void, Never>?

    func prepare() {
        guard download == nil else { return }
        download = Task { [holder] in
            try? await holder.downloadAssets()
            if case .ready = await holder.assetStatus {} else { self.retryLater() }
        }
    }

    /// Aspetta il modello per qualche secondo: se non arriva, per esempio senza rete la prima volta, si usa l’altra strada.
    func isReady(within limit: Duration = .seconds(15)) async -> Bool {
        prepare()
        let deadline = ContinuousClock.now + limit
        while true {
            if case .ready = await holder.assetStatus { return true }
            guard download != nil, ContinuousClock.now < deadline, !Task.isCancelled else { return false }
            try? await Task.sleep(for: .milliseconds(150))
        }
    }

    private func retryLater() { download = nil }
}

@available(iOS 27, macOS 27, *)
private struct Segmenter {
    /// Maschera veloce di Vision: un quadrato di 256 punti, qualunque sia la forma della foto.
    private static let side = 256

    private struct Mask {
        var bits: [Bool]
        let count: Int
        let confidence: Double
        let left: Int, right: Int, top: Int, bottom: Int
        /// Quota del bordo della foto coperta: alta per letti, pavimenti e pareti.
        let frame: Double
        var votes = 1

        init?(_ values: [Bool], confidence: Float) {
            let n = Segmenter.side
            var count = 0, left = n, right = -1, top = n, bottom = -1, frame = 0
            for i in values.indices where values[i] {
                let x = i % n, y = i / n
                count += 1
                left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
                if x == 0 || y == 0 || x == n - 1 || y == n - 1 { frame += 1 }
            }
            guard count > 0 else { return nil }
            bits = values
            self.count = count
            self.confidence = Double(confidence)
            (self.left, self.right, self.top, self.bottom) = (left, right, top, bottom)
            self.frame = Double(frame) / Double(4 * n - 4)
        }

        var area: Double { Double(count) / Double(bits.count) }
        func shared(with other: Mask) -> Int { bits.indices.count(where: { bits[$0] && other.bits[$0] }) }
        func similar(to other: Mask) -> Bool {
            let both = shared(with: other)
            return Double(both) > 0.72 * Double(count + other.count - both)
        }
        /// Vero se quasi tutta questa maschera sta dentro all’altra.
        func inside(_ other: Mask) -> Bool { Double(shared(with: other)) > 0.82 * Double(count) }
        func contains(_ x: Double, _ y: Double) -> Bool {
            let n = Segmenter.side
            return bits[min(n - 1, Int(y * Double(n))) * n + min(n - 1, Int(x * Double(n)))]
        }
    }

    let photo: CGImage
    let diagnostic: Foreground.Diagnostic?
    /// Quante volte si è già guardato più da vicino un gruppo di capi che si toccano.
    private let depth: Int
    private var isDetail: Bool { depth > 0 }
    private let handler: ImageRequestHandler

    init(photo: CGImage, depth: Int = 0, diagnostic: Foreground.Diagnostic?) {
        self.photo = photo
        self.depth = depth
        self.diagnostic = diagnostic
        handler = ImageRequestHandler(photo)
    }

    func garments() async throws -> [GarmentFinder.Piece] {
        guard await SegmentationModel.shared.isReady() else {
            diagnostic?("Segmentazione guidata non ancora scaricata")
            return []
        }
        let clock = ContinuousClock(), start = clock.now
        let subject = foreground()
        var masks: [Mask] = []
        let wide = photo.width > photo.height
        let columns = isDetail ? (wide ? 6 : 4) : wide ? 8 : 6, rows = isDetail ? (wide ? 4 : 6) : wide ? 6 : 8
        // Dal centro verso i bordi: i capi grandi si trovano subito e fanno saltare i punti già coperti.
        let points = (0..<(rows * columns)).map { i in
            (x: (Double(i % columns) + 0.5) / Double(columns), y: (Double(i / columns) + 0.5) / Double(rows))
        }.sorted { hypot($0.x - 0.5, $0.y - 0.5) < hypot($1.x - 0.5, $1.y - 0.5) }
        for point in points where isDetail || !masks.contains(where: { $0.votes >= 3 && $0.confidence >= 0.9 && $0.frame < 0.2 && $0.contains(point.x, point.y) }) {
            try Task.checkCancellation()
            try await add(point.x, point.y, to: &masks)
        }
        diagnostic?("\(masks.count) maschere in \(clock.now - start)")

        var accepted: [(mask: Mask, look: GarmentLook)] = []
        /// Capi già separati in un dettaglio, e le maschere da cui vengono.
        var detailed: [GarmentFinder.Piece] = [], taken: [Mask] = []
        var queue = masks.filter { usable($0, subject: subject) }.sorted { $0.count > $1.count }
        var budget = 24
        while !queue.isEmpty, budget > 0 {
            try Task.checkCancellation()
            let mask = queue.removeFirst()
            if (accepted.map(\.mask) + taken).contains(where: { mask.inside($0) }) { continue }
            // Un gruppo i cui capi sono già stati distinti non interessa.
            if isGroup(mask, among: masks) { continue }
            guard let image = preview(of: mask) else { continue }
            budget -= 1
            let evidence = (try? Foreground.classify(image)) ?? .init()
            let began = clock.now
            let look = await GarmentLook.read(image)
            diagnostic?("descritta in \(clock.now - began)")
            let seen = subject.map { subject in
                Double(mask.bits.indices.count(where: { mask.bits[$0] && subject[$0] })) / Double(mask.count)
            }
            diagnostic?("maschera area=\(Foreground.f(mask.area)) fiducia=\(Foreground.f(mask.confidence)) voti=\(mask.votes) cornice=\(Foreground.f(mask.frame)) primo piano=\(seen.map(Foreground.f) ?? "-") \(look.summary) [\(evidence.labels.prefix(3).joined(separator: ", "))]")
            if look.several {
                // Più capi in una maschera sola: guardandoli più da vicino Vision li distingue.
                let parts = depth < 2 && mask.area < (isDetail ? 0.45 : 1) ? try await closeUp(of: mask) : []
                if parts.count > 1 {
                    detailed += parts
                    taken.append(mask)
                    continue
                }
                if isDetail { continue }
            }
            let isBackground = evidence.background >= 0.1 && evidence.background > evidence.garment * 1.5
            guard look.isGarment, !isBackground || (seen ?? 0) > 0.7, (seen ?? 1) > 0.1 || evidence.garment > 0.25 else { continue }
            // Ciò che è già stato preso da un capo accettato non si ripete.
            if (accepted.map(\.mask) + taken).contains(where: { Double($0.shared(with: mask)) > 0.5 * Double(min(mask.count, $0.count)) }) { continue }
            accepted.append((mask, look))
        }

        var pieces = detailed
        for (mask, look) in accepted {
            try Task.checkCancellation()
            guard var matte = try await precise(mask) else { continue }
            matte.harden()
            matte.removeSpecks()
            let sure = mask.confidence >= 0.8 && (look.isConfident || (mask.votes > 1 && mask.area > 0.02))
            pieces.append(.init(matte: matte, look: look, confidence: sure ? .recognized : .needsReview))
        }
        diagnostic?("\(pieces.count) capi in \(clock.now - start)")
        return GarmentFinder.pairingShoes(pieces).sorted { a, b in
            (a.matte.bounds?.midY ?? 0, a.matte.bounds?.midX ?? 0) < (b.matte.bounds?.midY ?? 0, b.matte.bounds?.midX ?? 0)
        }
    }

    /// I punti del corpo dicono dove sta il capo e che cosa non deve entrarci: viso, mani e gli altri capi.
    func worn(_ category: String) async throws -> GarmentFinder.Piece? {
        let pose = VNDetectHumanBodyPoseRequest(), faces = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cgImage: photo).perform([pose, faces])
        let body = pose.results?.max { $0.confidence < $1.confidence }
        func joint(_ name: VNHumanBodyPoseObservation.JointName) -> CGPoint? {
            guard let point = try? body?.recognizedPoint(name), point.confidence > 0.3 else { return nil }
            return CGPoint(x: point.x, y: 1 - point.y)
        }
        func between(_ a: CGPoint?, _ b: CGPoint?, _ share: Double) -> CGPoint? {
            guard let a, let b else { return nil }
            return CGPoint(x: a.x + (b.x - a.x) * share, y: a.y + (b.y - a.y) * share)
        }
        func inPhoto(_ points: [CGPoint?]) -> [CGPoint] { points.compactMap { $0 }.filter { (0.01...0.99).contains($0.x) && (0.01...0.99).contains($0.y) } }
        let sides = [(joint(.leftShoulder), joint(.leftHip), joint(.leftKnee), joint(.leftAnkle), joint(.leftElbow), joint(.leftWrist)),
                     (joint(.rightShoulder), joint(.rightHip), joint(.rightKnee), joint(.rightAnkle), joint(.rightElbow), joint(.rightWrist))]
            .map { (shoulder: $0.0, hip: $0.1, knee: $0.2, ankle: $0.3, elbow: $0.4, wrist: $0.5) }
        let face = faces.results?.max { $0.boundingBox.width < $1.boundingBox.width }.map { CGPoint(x: $0.boundingBox.midX, y: 1 - $0.boundingBox.midY) }
        let head = inPhoto([face ?? joint(.nose)]), hands = inPhoto(sides.map { between($0.elbow, $0.wrist, 1.25) })
        var chest = inPhoto(sides.map { between($0.shoulder, $0.hip, 0.4) })
        if chest.isEmpty, let a = sides[0].shoulder, let b = sides[1].shoulder {
            // Foto tagliata sopra ai fianchi: si scende dalle spalle di metà della loro distanza.
            let drop = 0.6 * hypot((a.x - b.x) * Double(photo.width), (a.y - b.y) * Double(photo.height)) / Double(photo.height)
            chest = inPhoto([0.2, 0.8].map { share in between(a, b, share).map { CGPoint(x: $0.x, y: $0.y + drop) } })
        }
        let thighs = inPhoto(sides.map { between($0.hip, $0.knee, 0.4) })
        let shins = inPhoto(sides.map { between($0.knee, $0.ankle, 0.5) }), feet = inPhoto(sides.map { between($0.knee, $0.ankle, 1.14) })
        // Foto tagliata sotto alle spalle: basta escludere ciò che sta appena sopra alla vita.
        let above = chest.isEmpty ? inPhoto(sides.map { between($0.hip, $0.knee, -0.45) }) : chest
        let inside: [CGPoint], outside: [CGPoint]
        switch category {
        case "Pantaloni": (inside, outside) = (thighs, head + hands + above + feet)
        case "Gonne": (inside, outside) = (thighs, head + hands + above + shins + feet)
        case "Capispalla", "Maglieria": (inside, outside) = (chest + inPhoto(sides.map { between($0.shoulder, $0.elbow, 0.6) }), head + hands + thighs)
        case "Camicie", "Magliette": (inside, outside) = (chest, head + hands + thighs)
        default: return nil // Un abito lungo o corto si confonde con le gambe: meglio il ritaglio normale.
        }
        guard !inside.isEmpty, !outside.isEmpty, await SegmentationModel.shared.isReady() else { return nil }
        func seed(_ point: CGPoint) -> NormalizedPoint { NormalizedPoint(x: point.x, y: 1 - point.y) }
        let request = GenerateIterativeSegmentationRequest(seedPoint: seed(inside[0]))
        request.qualityLevel = .accurate
        // Vision accetta altri punti solo dopo una prima risposta, e li usa per correggerla.
        _ = try await handler.perform(request)
        for point in inside.dropFirst() { try request.addIncludedPoint(seed(point)) }
        for point in outside { try request.addExcludedPoint(seed(point)) }
        guard let result = try await handler.perform(request), var matte = Self.matte(result),
              let mask = Mask(Self.bits(matte), confidence: result.confidence) else { return nil }
        let wrong = outside.count(where: { mask.contains($0.x, $0.y) }), right = inside.count(where: { mask.contains($0.x, $0.y) })
        diagnostic?("addosso: \(right)/\(inside.count) punti dentro, \(wrong)/\(outside.count) da escludere, area \(Foreground.f(mask.area)), fiducia \(Foreground.f(mask.confidence))")
        guard right * 2 >= inside.count, !head.contains(where: { mask.contains($0.x, $0.y) }), wrong * 2 <= outside.count, mask.area >= 0.02, mask.area < 0.8 else { return nil }
        if matte.width != photo.width || matte.height != photo.height {
            guard let full = matte.maskImage.flatMap({ ForegroundMatte(mask: $0, width: photo.width, height: photo.height) }) else { return nil }
            matte = full
        }
        // I bordi tra un capo e l’altro sono più sfumati del solito.
        for _ in 0..<3 { matte.harden() }
        matte.removeSpecks()
        // Mani e braccia possono coprire un pezzo del capo: va sempre guardato.
        return .init(matte: matte, look: GarmentLook(), confidence: .needsReview)
    }

    private func add(_ x: Double, _ y: Double, to masks: inout [Mask]) async throws {
        let request = GenerateIterativeSegmentationRequest(seedPoint: NormalizedPoint(x: x, y: 1 - y))
        request.qualityLevel = .fast
        guard let result = try await handler.perform(request), let matte = Self.matte(result),
              let mask = Mask(Self.bits(matte), confidence: result.confidence) else { return }
        if let twin = masks.firstIndex(where: { $0.similar(to: mask) }) {
            masks[twin].votes += 1
            if mask.confidence > masks[twin].confidence {
                var better = mask
                better.votes = masks[twin].votes
                masks[twin] = better
            }
        } else { masks.append(mask) }
    }

    private func isGroup(_ mask: Mask, among masks: [Mask]) -> Bool {
        var parts: [Mask] = []
        for part in masks.sorted(by: { $0.count > $1.count })
        where part.confidence >= (isDetail ? 0.75 : 0.9) && (isDetail || part.votes > 1) && part.count * 10 < mask.count * 8
            && part.count * 12 > mask.count && part.inside(mask) && !parts.contains(where: { $0.shared(with: part) * 5 > part.count }) {
            parts.append(part)
        }
        return parts.count > 1 && parts.reduce(0) { $0 + $1.shared(with: mask) } * 10 > mask.count * 8
    }

    private func usable(_ mask: Mask, subject: [Bool]?) -> Bool {
        guard mask.area >= 0.006, mask.area < 0.85, mask.frame < 0.3, mask.confidence >= 0.55 else { return false }
        guard let subject else { return mask.confidence >= 0.8 }
        let seen = Double(mask.bits.indices.count(where: { mask.bits[$0] && subject[$0] })) / Double(mask.count)
        return seen >= 0.5 || (mask.confidence >= 0.9 && mask.area >= 0.02)
    }

    /// Cerca di nuovo nella sola parte di foto occupata dalla maschera e riporta i capi trovati nella foto intera.
    private func closeUp(of mask: Mask) async throws -> [GarmentFinder.Piece] {
        let n = Double(Self.side), w = Double(photo.width), h = Double(photo.height)
        let box = CGRect(x: Double(mask.left) / n * w, y: Double(mask.top) / n * h,
                         width: Double(mask.right - mask.left + 1) / n * w, height: Double(mask.bottom - mask.top + 1) / n * h)
        let area = box.insetBy(dx: -box.width * 0.03, dy: -box.height * 0.03).integral.intersection(CGRect(x: 0, y: 0, width: w, height: h))
        guard let part = photo.cropping(to: area) else { return [] }
        return try await Segmenter(photo: part, depth: depth + 1, diagnostic: diagnostic.map { log in { log("  dettaglio · " + $0) } })
            .garments().compactMap { piece in
                var piece = piece
                guard let placed = piece.matte.placed(at: area.origin, width: photo.width, height: photo.height) else { return nil }
                // Nel riquadro può entrare anche un pezzo di un capo vicino: conta solo ciò che fa parte del gruppo.
                let bits = Self.bits(placed), count = bits.count(where: { $0 })
                guard bits.indices.count(where: { bits[$0] && mask.bits[$0] }) * 10 > count * 7 else { return nil }
                piece.matte = placed
                return piece
            }
    }

    /// Maschera definitiva, della misura della foto. Se quella accurata prende altro, resta la forma veloce ingrandita.
    private func precise(_ mask: Mask) async throws -> ForegroundMatte? {
        let n = Double(Self.side)
        let box = NormalizedRect(x: Double(mask.left) / n, y: 1 - Double(mask.bottom + 1) / n,
                                 width: Double(mask.right - mask.left + 1) / n, height: Double(mask.bottom - mask.top + 1) / n)
        let inside = core(of: mask)
        let seeds = [GenerateIterativeSegmentationRequest(seedBox: box),
                     GenerateIterativeSegmentationRequest(seedPoint: NormalizedPoint(x: inside.x, y: 1 - inside.y))]
        for request in seeds {
            request.qualityLevel = .accurate
            let began = ContinuousClock.now
            guard let result = try? await handler.perform(request), let matte = Self.matte(result),
                  let check = Mask(Self.bits(matte), confidence: result.confidence) else { continue }
            let both = Double(check.shared(with: mask))
            let overlap = both / (Double(check.count + mask.count) - both)
            diagnostic?("maschera accurata in \(ContinuousClock.now - began) \(matte.width)×\(matte.height), accordo \(Foreground.f(overlap))")
            guard overlap >= 0.82 else { continue }
            if matte.width == photo.width, matte.height == photo.height { return matte }
            return matte.maskImage.flatMap { ForegroundMatte(mask: $0, width: photo.width, height: photo.height) }
        }
        return image(of: mask).flatMap { ForegroundMatte(mask: $0, width: photo.width, height: photo.height) }
    }

    /// Il punto più interno della maschera.
    private func core(of mask: Mask) -> (x: Double, y: Double) {
        let n = Self.side
        var depth = mask.bits.map { $0 ? Int.max / 4 : 0 }
        for y in 0..<n { for x in 0..<n where depth[y * n + x] > 0 {
            let up = y > 0 ? depth[(y - 1) * n + x] : 0, left = x > 0 ? depth[y * n + x - 1] : 0
            depth[y * n + x] = min(up, left) + 1
        } }
        var best = (value: 0, index: 0)
        for y in stride(from: n - 1, through: 0, by: -1) { for x in stride(from: n - 1, through: 0, by: -1) where depth[y * n + x] > 0 {
            let down = y + 1 < n ? depth[(y + 1) * n + x] : 0, right = x + 1 < n ? depth[y * n + x + 1] : 0
            let value = min(depth[y * n + x], min(down, right) + 1)
            depth[y * n + x] = value
            if value > best.value { best = (value, y * n + x) }
        } }
        return ((Double(best.index % n) + 0.5) / Double(n), (Double(best.index / n) + 0.5) / Double(n))
    }

    private func image(of mask: Mask) -> CGImage? {
        ForegroundMatte(width: Self.side, height: Self.side, alpha: mask.bits.map { $0 ? 255 : 0 })?.maskImage
    }

    /// Il contenuto della maschera su fondo bianco, per capire che cos’è.
    private func preview(of mask: Mask) -> CGImage? {
        guard let shape = image(of: mask) else { return nil }
        let n = Double(Self.side), w = Double(photo.width), h = Double(photo.height)
        let full = CGRect(x: 0, y: 0, width: w, height: h)
        let area = CGRect(x: Double(mask.left) / n * w, y: (1 - Double(mask.bottom + 1) / n) * h,
                          width: Double(mask.right - mask.left + 1) / n * w, height: Double(mask.bottom - mask.top + 1) / n * h)
        let margin = max(area.width, area.height) * 0.04
        let scale = min(1, 640 / max(area.width, area.height))
        let coverage = CIImage(cgImage: shape, options: [.colorSpace: NSNull()])
            .transformed(by: CGAffineTransform(scaleX: w / n, y: h / n))
        let framed = area.insetBy(dx: -margin, dy: -margin)
        let result = CIImage(cgImage: photo)
            .applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage(color: .white).cropped(to: full),
                                                            kCIInputMaskImageKey: coverage])
            .composited(over: CIImage(color: .white).cropped(to: framed))
            .cropped(to: framed)
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return Foreground.renderContext.createCGImage(result, from: result.extent.integral)
    }

    /// Soggetti in primo piano secondo Vision: un indizio in più per scartare lo sfondo.
    private func foreground() -> [Bool]? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        try? VNImageRequestHandler(cgImage: photo).perform([request])
        guard let mask = request.results?.first?.instanceMask else { return nil }
        let n = Self.side
        let bits = ForegroundMatte.withBytes(mask) { bytes, width, height, stride in
            (0..<(n * n)).map { bytes[($0 / n) * height / n * stride + ($0 % n) * width / n] > 0 }
        }
        guard let bits, bits.count(where: { $0 }) * 100 > bits.count else { return nil }
        return bits
    }

    private static func matte(_ observation: PixelBufferObservation) -> ForegroundMatte? {
        observation.pixelBuffer.withUnsafeBuffer { ForegroundMatte($0) }
    }

    private static func bits(_ matte: ForegroundMatte) -> [Bool] {
        (0..<(side * side)).map { matte[($0 % side) * matte.width / side, ($0 / side) * matte.height / side] >= 128 }
    }
}
