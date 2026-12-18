import CoreImage
import CoreVideo
import ImageIO
import UniformTypeIdentifiers

struct ForegroundMatte {
    let width: Int
    let height: Int
    private var alpha: [UInt8]

    init?(_ buffer: CVPixelBuffer) {
        width = CVPixelBufferGetWidth(buffer)
        height = CVPixelBufferGetHeight(buffer)
        guard width > 0, height > 0 else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let address = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        var result = [UInt8](repeating: 0, count: width * height)
        switch CVPixelBufferGetPixelFormatType(buffer) {
        case kCVPixelFormatType_OneComponent8:
            let rows = address.assumingMemoryBound(to: UInt8.self)
            for y in 0..<height {
                for x in 0..<width { result[y * width + x] = rows[y * bytesPerRow + x] }
            }
        case kCVPixelFormatType_OneComponent32Float:
            let rows = address.assumingMemoryBound(to: Float.self)
            let stride = bytesPerRow / MemoryLayout<Float>.stride
            for y in 0..<height {
                for x in 0..<width {
                    let value = rows[y * stride + x]
                    if value.isFinite { result[y * width + x] = UInt8((max(0, min(1, value)) * 255).rounded()) }
                }
            }
        case kCVPixelFormatType_OneComponent16Half:
            let rows = address.assumingMemoryBound(to: Float16.self)
            let stride = bytesPerRow / MemoryLayout<Float16>.stride
            for y in 0..<height {
                for x in 0..<width {
                    let value = rows[y * stride + x]
                    if value.isFinite { result[y * width + x] = UInt8((max(0, min(1, value)) * 255).rounded()) }
                }
            }
        default: return nil
        }
        alpha = result
    }

    init?(width: Int, height: Int, alpha: [UInt8]) {
        guard width > 0, height > 0, alpha.count == width * height else { return nil }
        self.width = width
        self.height = height
        self.alpha = alpha
    }

    /// Maschera salvata in grigi, ridimensionata se serve alla foto a cui si applica.
    init?(mask: CGImage, width: Int, height: Int) {
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(mask, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.init(width: width, height: height, alpha: pixels)
    }

    var maskImage: CGImage? {
        guard let provider = CGDataProvider(data: Data(alpha) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }

    subscript(x: Int, y: Int) -> UInt8 { alpha[y * width + x] }

    /// Riquadro del capo in pixel, con l’origine in alto a sinistra.
    var bounds: CGRect? {
        var left = width, right = -1, top = height, bottom = -1
        for y in 0..<height {
            for x in 0..<width where alpha[y * width + x] >= 48 {
                left = min(left, x); right = max(right, x)
                top = min(top, y); bottom = max(bottom, y)
            }
        }
        guard left < right, top < bottom else { return nil }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }

    func cropped(to rect: CGRect) -> ForegroundMatte? {
        let area = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard area.width >= 1, area.height >= 1 else { return nil }
        let w = Int(area.width), h = Int(area.height), x = Int(area.minX), y = Int(area.minY)
        var result = [UInt8]()
        result.reserveCapacity(w * h)
        for row in y..<(y + h) { result.append(contentsOf: alpha[(row * width + x)..<(row * width + x + w)]) }
        return ForegroundMatte(width: w, height: h, alpha: result)
    }

    /// La stessa maschera dentro a una foto più grande.
    func placed(at origin: CGPoint, width: Int, height: Int) -> ForegroundMatte? {
        let left = Int(origin.x), top = Int(origin.y)
        guard left >= 0, top >= 0, left + self.width <= width, top + self.height <= height else { return nil }
        var result = [UInt8](repeating: 0, count: width * height)
        for y in 0..<self.height {
            let start = (top + y) * width + left
            result.replaceSubrange(start..<(start + self.width), with: alpha[(y * self.width)..<((y + 1) * self.width)])
        }
        return ForegroundMatte(width: width, height: height, alpha: result)
    }

    /// Toglie i peli semitrasparenti attorno al capo: restano pieni l’interno e netto, ma morbido, il bordo.
    mutating func harden() {
        let curve = (0...255).map { value -> UInt8 in
            let t = max(0, min(1, (Double(value) / 255 - 0.35) / 0.4))
            return UInt8((t * t * (3 - 2 * t) * 255).rounded())
        }
        for i in alpha.indices { alpha[i] = curve[Int(alpha[i])] }
    }

    mutating func formUnion(_ other: ForegroundMatte) {
        guard other.width == width, other.height == height else { return }
        for i in alpha.indices { alpha[i] = max(alpha[i], other.alpha[i]) }
    }

    /// Toglie i puntini staccati dal capo e chiude i forellini, senza toccare le aperture vere come quella tra le gambe.
    mutating func removeSpecks() {
        func regions(where inside: (UInt8) -> Bool) -> [[Int]] {
            var seen = [Bool](repeating: false, count: alpha.count)
            var found: [[Int]] = []
            for start in alpha.indices where !seen[start] && inside(alpha[start]) {
                var region = [start], next = 0
                seen[start] = true
                while next < region.count {
                    let i = region[next]
                    next += 1
                    let x = i % width
                    for neighbor in [x > 0 ? i - 1 : -1, x + 1 < width ? i + 1 : -1, i - width, i + width]
                    where neighbor >= 0 && neighbor < alpha.count && !seen[neighbor] && inside(alpha[neighbor]) {
                        seen[neighbor] = true
                        region.append(neighbor)
                    }
                }
                found.append(region)
            }
            return found
        }
        let pieces = regions { $0 >= 24 }
        guard let largest = pieces.map(\.count).max() else { return }
        for piece in pieces where piece.count * 50 < largest { for i in piece { alpha[i] = 0 } }
        for hole in regions(where: { $0 < 128 }) where hole.count * 1500 < largest { for i in hole { alpha[i] = 255 } }
    }

    /// Di quanto è storto un capo lungo, in radianti. Nil se è già dritto, se non ha un verso chiaro o se è posato di traverso apposta.
    func tilt() -> Double? {
        let step = max(1, max(width, height) / 400)
        var n = 0.0, sx = 0.0, sy = 0.0, xx = 0.0, yy = 0.0, xy = 0.0
        for y in stride(from: 0, to: height, by: step) {
            for x in stride(from: 0, to: width, by: step) where alpha[y * width + x] >= 128 {
                let x = Double(x), y = Double(y)
                n += 1; sx += x; sy += y; xx += x * x; yy += y * y; xy += x * y
            }
        }
        guard n > 100 else { return nil }
        let vx = xx / n - sx * sx / (n * n), vy = yy / n - sy * sy / (n * n), cov = xy / n - sx * sy / (n * n)
        let spread = sqrt((vx - vy) * (vx - vy) + 4 * cov * cov)
        let minor = (vx + vy - spread) / 2, major = (vx + vy + spread) / 2
        guard minor > 0, sqrt(major / minor) >= 1.45 else { return nil }
        // Angolo dell’asse lungo rispetto alla verticale, positivo in senso orario sullo schermo.
        let angle = atan2(-cov, major - vx)
        let degrees = abs(angle) * 180 / .pi
        return (3.5...20).contains(degrees) ? angle : nil
    }

    static func withBytes<T>(_ buffer: CVPixelBuffer, _ read: (UnsafePointer<UInt8>, Int, Int, Int) -> T) -> T? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent8 else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let address = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        return read(address.assumingMemoryBound(to: UInt8.self), CVPixelBufferGetWidth(buffer),
                    CVPixelBufferGetHeight(buffer), CVPixelBufferGetBytesPerRow(buffer))
    }

    private struct Sample {
        let width: Int
        let height: Int
        let alpha: [UInt8]
        let rgba: [UInt8]

        func color(at pixel: Int) -> (r: Int, g: Int, b: Int) {
            (Int(rgba[pixel * 4]), Int(rgba[pixel * 4 + 1]), Int(rgba[pixel * 4 + 2]))
        }

        func colorGap(_ a: Int, _ b: Int) -> Int {
            let a = color(at: a), b = color(at: b)
            return (abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b)) / 3
        }
    }

    private func sample(_ original: CGImage, maxSide: Int) -> Sample? {
        guard original.width == width, original.height == height else { return nil }
        let scale = min(1, Double(maxSide) / Double(max(width, height)))
        let w = max(1, Int((Double(width) * scale).rounded()))
        let h = max(1, Int((Double(height) * scale).rounded()))
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let didDraw = rgba.withUnsafeMutableBytes { bytes in
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: bytes.baseAddress, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w * 4, space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(original, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard didDraw else { return nil }
        var resizedAlpha = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                resizedAlpha[y * w + x] = alpha[(y * height / h) * width + x * width / w]
            }
        }
        return Sample(width: w, height: h, alpha: resizedAlpha, rgba: rgba)
    }

    func boundaryContrast(in original: CGImage) -> Double? {
        guard let sample = sample(original, maxSide: 240), min(sample.width, sample.height) > 4 else { return nil }
        var differences: [Int] = []
        let w = sample.width, h = sample.height
        for y in 2..<(h - 2) {
            for x in 2..<(w - 2) {
                let i = y * w + x
                guard sample.alpha[i] >= 180 else { continue }
                for neighbor in [i - 2, i + 2, i - 2 * w, i + 2 * w] where sample.alpha[neighbor] <= 24 {
                    differences.append(sample.colorGap(i, neighbor))
                }
            }
        }
        guard !differences.isEmpty else { return nil }
        differences.sort()
        return Double(differences[differences.count / 2])
    }

    private enum BackgroundTone {
        case hue(Int)
        case neutral(Int)

        init(color: (r: Int, g: Int, b: Int)) {
            let (r, g, b) = color
            let high = max(r, g, b), spread = high - min(r, g, b)
            if spread < 15 || spread * 100 < high * 26 {
                self = .neutral(min(23, (77 * r + 150 * g + 29 * b) / 2816))
            } else {
                let hue = switch high {
                case r: 4 * (g - b) / spread
                case g: 8 + 4 * (b - r) / spread
                default: 16 + 4 * (r - g) / spread
                }
                self = .hue((hue + 24) % 24)
            }
        }

        init(bin: Int) { self = bin < 24 ? .hue(bin) : .neutral(bin - 24) }

        var bin: Int {
            switch self {
            case .hue(let i): return i
            case .neutral(let i): return i + 24
            }
        }

        var neighbors: [Int] {
            switch self {
            case .hue(let i): return [(i + 23) % 24, i, (i + 1) % 24]
            case .neutral(let i): return (max(0, i - 1)...min(23, i + 1)).map { $0 + 24 }
            }
        }

        var minimumOutsideShare: Double {
            switch self {
            case .hue: return 0.38
            case .neutral: return 0.47
            }
        }
    }

    mutating func trimBackgroundSpill(in original: CGImage, diagnostic: Foreground.Diagnostic?) {
        guard let sample = sample(original, maxSide: 560) else { return }
        let w = sample.width, h = sample.height
        var outside = [Int](repeating: 0, count: 48), core = outside
        var outsideCount = 0, coreCount = 0
        for y in stride(from: 0, to: h, by: 2) {
            for x in stride(from: 0, to: w, by: 2) {
                let i = y * w + x
                if sample.alpha[i] <= 12 {
                    outside[BackgroundTone(color: sample.color(at: i)).bin] += 1
                    outsideCount += 1
                } else if sample.alpha[i] > 232, (w / 4..<w * 3 / 4).contains(x), (h / 4..<h * 3 / 4).contains(y) {
                    core[BackgroundTone(color: sample.color(at: i)).bin] += 1
                    coreCount += 1
                }
            }
        }
        guard outsideCount > 0, coreCount > 0 else { return }
        let swatches = outside.indices.map(BackgroundTone.init(bin:))
        func share(of tone: BackgroundTone, in histogram: [Int], count: Int) -> Double {
            Double(tone.neighbors.reduce(0) { $0 + histogram[$1] }) / Double(count)
        }
        let tone = swatches
            .filter { share(of: $0, in: core, count: coreCount) <= 0.045 }
            .max { share(of: $0, in: outside, count: outsideCount) < share(of: $1, in: outside, count: outsideCount) }
        guard let tone, share(of: tone, in: outside, count: outsideCount) >= tone.minimumOutsideShare else { return }

        let bins = Set(tone.neighbors)
        var removalDepth = [UInt8](repeating: 0, count: w * h), queue: [Int] = []
        func include(_ i: Int, depth: UInt8) {
            guard sample.alpha[i] >= 12, removalDepth[i] == 0,
                  bins.contains(BackgroundTone(color: sample.color(at: i)).bin) else { return }
            removalDepth[i] = depth
            queue.append(i)
        }
        let reach = max(1, min(w, h) / 80)
        let directions = [(1, 0), (-1, 0), (0, 1), (0, -1)]
        var bridges = Set<Int>()
        for y in 0..<h {
            for x in 0..<w where sample.alpha[y * w + x] >= 12 {
                let i = y * w + x
                guard bins.contains(BackgroundTone(color: sample.color(at: i)).bin) else { continue }
                for (dx, dy) in directions {
                    for distance in 1...reach {
                        let nx = x + dx * distance, ny = y + dy * distance
                        guard (0..<w).contains(nx), (0..<h).contains(ny) else { break }
                        if sample.alpha[ny * w + nx] < 12 {
                            include(i, depth: 1)
                            for gap in 1..<distance { bridges.insert(i + gap * (dx + dy * w)) }
                            break
                        }
                    }
                }
            }
        }
        let limit = UInt8(max(1, min(w, h) * 13 / 100))
        var next = 0
        while next < queue.count {
            let i = queue[next]
            next += 1
            let depth = removalDepth[i]
            guard depth < limit else { continue }
            if i % w > 0 { include(i - 1, depth: depth + 1) }
            if i % w + 1 < w { include(i + 1, depth: depth + 1) }
            if i >= w { include(i - w, depth: depth + 1) }
            if i + w < removalDepth.count { include(i + w, depth: depth + 1) }
        }
        let subjectCount = sample.alpha.count(where: { $0 >= 12 })
        let removed = queue.count + bridges.count(where: { removalDepth[$0] == 0 })
        guard !queue.isEmpty, removed * 5 <= subjectCount else { return }
        for bridge in bridges { removalDepth[bridge] = 1 }
        for y in 0..<height {
            for x in 0..<width where removalDepth[(y * h / height) * w + x * w / width] > 0 {
                alpha[y * width + x] = 0
            }
        }
        diagnostic?("Residui di sfondo rimossi: \(Foreground.f(100 * Double(removed) / Double(subjectCount)))% della maschera")
    }

    /// Il capo come in un catalogo: bordi ammorbiditi e senza l’alone dello sfondo, raddrizzato e con lo stesso margine su ogni lato.
    /// I colori del capo non vengono modificati. `rotation` è in radianti, in senso antiorario.
    func png(from original: CGImage, rotation: Double = 0, diagnostic: Foreground.Diagnostic?) -> Data? {
        guard original.width == width, original.height == height, bounds != nil,
              let grayscale = ForegroundMatte(width: width, height: height, alpha: alpha.map { $0 <= 8 ? 0 : $0 >= 248 ? 255 : $0 })?.maskImage
        else { return nil }
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        let image = CIImage(cgImage: original)
        let inward = min(1.3, max(0.65, Double(min(width, height)) * 0.00065))
        // I valori della maschera sono quote di copertura, non un colore: niente conversione di gamma.
        let coverage = CIImage(cgImage: grayscale, options: [.colorSpace: NSNull()])
        let mask = coverage.clampedToExtent()
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: inward])
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 0.72]).cropped(to: full)
        let clear = CIImage(color: .clear).cropped(to: full)
        // Lungo il bordo la foto mescola capo e sfondo: lì il colore si prende dall’interno del capo.
        let core = coverage.clampedToExtent()
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: inward * 2.6])
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 0.8]).cropped(to: full)
        let inner = image.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: core])
        let spread = inner.applyingGaussianBlur(sigma: inward * 2.6).cropped(to: full).unpremultiplyingAlpha().settingAlphaOne(in: full)
        // Dove il capo è troppo sottile per avere un interno, per esempio una cinghia, resta la foto.
        let nearCore = core.applyingGaussianBlur(sigma: inward * 2.6).cropped(to: full)
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 12, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 12, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 12, w: 0)
            ]).applyingFilter("CIColorClamp")
        let safeEdge = spread.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: nearCore])
        let clean = image.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: safeEdge, kCIInputMaskImageKey: core])
        var result = clean.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: mask])
        guard let turned = turnedBounds(by: rotation) else { return nil }
        if rotation != 0 { result = result.transformed(by: CGAffineTransform(rotationAngle: rotation), highQualityDownsample: false) }
        let margin = max(5, (max(turned.width, turned.height) * 0.018).rounded(.up))
        let output = turned.insetBy(dx: -margin, dy: -margin).integral
        guard let image = Foreground.renderContext.createCGImage(result, from: output) else { return nil }
        diagnostic?("Ritaglio \(image.width)×\(image.height), margine \(Int(margin)) px, rotazione \(Foreground.f(rotation * 180 / .pi))°")
        return Foreground.encoded(image, as: .png)
    }

    /// Riquadro del capo dopo la rotazione, nelle coordinate di Core Image: origine in basso.
    private func turnedBounds(by rotation: Double) -> CGRect? {
        let turn = CGAffineTransform(rotationAngle: rotation)
        var box = CGRect.null
        for y in 0..<height {
            let row = y * width
            guard let left = (0..<width).first(where: { alpha[row + $0] >= 48 }),
                  let right = (0..<width).last(where: { alpha[row + $0] >= 48 }) else { continue }
            let line = CGRect(x: left, y: height - 1 - y, width: right - left + 1, height: 1)
            box = box.union(line.applying(turn))
        }
        return box.isNull ? nil : box
    }
}
