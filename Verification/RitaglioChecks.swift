import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
enum RitaglioChecks {
    static func main() {
        do {
            try run()
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(EXIT_FAILURE)
        }
    }

    private static func run() throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard let outputPath = arguments.first else { throw Failure("Manca la cartella di output.") }
        let output = URL(fileURLWithPath: outputPath, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let shirt = try Data(contentsOf: URL(fileURLWithPath: "Verification/maglia-test.jpg"))
        let shirtCutout = try verify(shirt, name: "maglia-test", output: output)
        let quilt = try makeQuilt(with: shirtCutout.png)
        _ = try verify(quilt, name: "tono-su-tono-coperta-cucita", output: output)
        let folded = try verify(makeFoldedSample(), name: "capo-piegato-incerto", output: output)
        guard folded.confidence == .needsReview else {
            throw Failure("Il caso a bassa confidenza deve restare da confermare.")
        }

        print("\n--- Paesaggio senza un capo ---")
        if try Foreground.analyze(makeLandscape(), diagnostic: { print($0) }) != nil {
            throw Failure("È stata proposta una maschera per il paesaggio di controllo.")
        }

        for path in arguments.dropFirst() {
            let url = URL(fileURLWithPath: path)
            _ = try verify(Data(contentsOf: url), name: url.deletingPathExtension().lastPathComponent, output: output)
        }
    }

    private static func verify(_ data: Data, name: String, output: URL) throws -> Foreground.Proposal {
        print("\n--- \(name) ---")
        guard let proposal = try Foreground.analyze(data, diagnostic: { print($0) }),
              let image = Foreground.orientedImage(proposal.png, pixels: 2200),
              let original = Foreground.orientedImage(data, pixels: 2200)
        else { throw Failure("Manca un ritaglio per \(name).") }
        let alpha = try readAlpha(image)
        let transparent = alpha.count(where: { $0 < 16 })
        let solid = alpha.count(where: { $0 > 240 })
        guard transparent > alpha.count / 20, solid > alpha.count / 10 else {
            throw Failure("\(name) non contiene sia trasparenza sia un soggetto opaco.")
        }
        guard (0..<64).allSatisfy({ i in
            alpha[i] < 16 && alpha[63 * 64 + i] < 16 && alpha[i * 64] < 16 && alpha[i * 64 + 63] < 16
        }) else { throw Failure("\(name) ha perso il margine trasparente.") }
        guard image.width * image.height < original.width * original.height else {
            throw Failure("\(name) non è stato ritagliato sul soggetto.")
        }
        try proposal.png.write(to: output.appendingPathComponent(name + ".png"), options: .atomic)
        print("OK · \(proposal.confidence.rawValue), \(image.width)×\(image.height), trasparenza \(transparent * 100 / alpha.count)%")
        return proposal
    }

    private static func readAlpha(_ image: CGImage) throws -> [UInt8] {
        var rgba = [UInt8](repeating: 0, count: 64 * 64 * 4)
        try rgba.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: 64, height: 64, bitsPerComponent: 8,
                                          bytesPerRow: 64 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw Failure("Impossibile misurare la trasparenza.") }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        return stride(from: 3, to: rgba.count, by: 4).map { rgba[$0] }
    }

    private static func makeLandscape() throws -> Data {
        guard let context = CGContext(data: nil, width: 720, height: 480, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Failure("Impossibile creare il paesaggio di controllo.") }
        context.setFillColor(red: 0.14, green: 0.66, blue: 0.69, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 720, height: 480))
        context.setFillColor(red: 1, green: 0.8, blue: 0, alpha: 1)
        context.fillEllipse(in: CGRect(x: 500, y: 320, width: 110, height: 110))
        context.setFillColor(red: 0.16, green: 0.72, blue: 0.35, alpha: 1)
        context.beginPath()
        context.move(to: CGPoint(x: 0, y: 120))
        context.addLine(to: CGPoint(x: 300, y: 250))
        context.addLine(to: CGPoint(x: 720, y: 120))
        context.addLine(to: CGPoint(x: 720, y: 0))
        context.addLine(to: .zero)
        context.closePath()
        context.fillPath()
        return try jpeg(context)
    }

    private static func makeQuilt(with shirt: Data) throws -> Data {
        guard let garment = Foreground.orientedImage(shirt, pixels: 780),
              let context = CGContext(data: nil, width: 900, height: 980, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Failure("Impossibile creare la coperta di controllo.") }
        for row in 0..<7 {
            for column in 0..<7 {
                let offset = Double((row * 3 + column) % 4) * 0.015
                let tile = CGRect(x: column * 140, y: row * 140, width: 140, height: 140)
                context.setFillColor(red: 0.34 + offset, green: 0.40 + offset, blue: 0.31 + offset, alpha: 1)
                context.fill(tile)
                context.setStrokeColor(red: 0.23, green: 0.31, blue: 0.21, alpha: 0.45)
                context.setLineWidth(2)
                context.stroke(tile.insetBy(dx: 2, dy: 2))
            }
        }
        context.setFillColor(red: 0.91, green: 0.84, blue: 0.73, alpha: 1)
        context.fillEllipse(in: CGRect(x: -10, y: 0, width: 74, height: 140))
        context.fillEllipse(in: CGRect(x: 68, y: -3, width: 74, height: 134))
        context.draw(garment, in: CGRect(x: 140, y: 200, width: 620, height: 615))
        return try jpeg(context)
    }

    private static func makeFoldedSample() throws -> Data {
        guard let context = CGContext(data: nil, width: 720, height: 660, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Failure("Impossibile creare il capo piegato di controllo.") }
        context.setFillColor(red: 0.74, green: 0.66, blue: 0.54, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 720, height: 660))
        let folded = CGRect(x: 177, y: 160, width: 340, height: 315)
        context.setFillColor(red: 0.19, green: 0.30, blue: 0.36, alpha: 1)
        context.addPath(CGPath(roundedRect: folded, cornerWidth: 48, cornerHeight: 55, transform: nil))
        context.fillPath()
        context.setFillColor(red: 0.24, green: 0.37, blue: 0.42, alpha: 1)
        context.addPath(CGPath(roundedRect: folded.insetBy(dx: 14, dy: 17).offsetBy(dx: -6, dy: 12),
                               cornerWidth: 38, cornerHeight: 45, transform: nil))
        context.fillPath()
        context.setStrokeColor(red: 0.28, green: 0.42, blue: 0.46, alpha: 0.45)
        for i in 0..<18 {
            context.move(to: CGPoint(x: 212, y: 211 + i * 12))
            context.addLine(to: CGPoint(x: 485, y: 207 + i * 12))
        }
        context.strokePath()
        return try jpeg(context)
    }

    private static func jpeg(_ context: CGContext) throws -> Data {
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let encoder = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Failure("Scena di controllo illeggibile.") }
        CGImageDestinationAddImage(encoder, image, nil)
        guard CGImageDestinationFinalize(encoder) else { throw Failure("Codifica JPEG non riuscita.") }
        return data as Data
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }
}
