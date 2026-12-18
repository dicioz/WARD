import UIKit
import Vision

enum GarmentLabel {
    static func read(_ bytes: Data) throws -> [String] {
        guard let cg = Foreground.preview(bytes, pixels: 2600)?.cgImage else { throw CocoaError(.fileReadCorruptFile) }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["it-IT", "en-US"]
        try VNImageRequestHandler(cgImage: cg).perform([request])
        return request.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
    }

    private static let colorNames = [
        "avorio": "Avorio", "ivory": "Avorio", "sabbia": "Sabbia", "sand": "Sabbia",
        "oliva": "Oliva", "olive": "Oliva", "indaco": "Indaco", "indigo": "Indaco",
        "nero": "Nero", "black": "Nero", "bianco": "Bianco", "white": "Bianco",
        "grigio": "Grigio", "gray": "Grigio", "grey": "Grigio", "marrone": "Marrone", "brown": "Marrone",
        "blu": "Blu", "blue": "Blu", "navy": "Blu", "rosso": "Rosso", "red": "Rosso",
        "rosa": "Rosa", "pink": "Rosa", "verde": "Verde", "green": "Verde", "giallo": "Giallo",
        "yellow": "Giallo", "viola": "Viola", "purple": "Viola", "arancione": "Arancione",
        "orange": "Arancione", "beige": "Beige", "bordeaux": "Bordeaux", "burgundy": "Bordeaux"
    ]
    private static let fiber = #"\b(cotone|cotton|lana|wool|poliestere|polyester|elastan[e]?|spandex|viscosa|viscose|seta|silk|lino|linen|poliammide|polyamide|nylon|acrilico|acrylic|cashmere|lyocell|modal|rayon|canapa|hemp|mohair|alpaca)\b"#
    private static let percent = #"\b\d{1,3}(?:[.,]\d+)?\s*%"#

    static func suggestions(_ lines: [String]) -> Fields {
        let lines = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var result = Fields()
        var fabrics: [String] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let next = index + 1 < lines.count ? lines[index + 1] : ""
            index += 1
            let hasFiber = line.range(of: fiber, options: [.regularExpression, .caseInsensitive]) != nil
            let hasPercent = line.range(of: percent, options: .regularExpression) != nil
            if hasFiber && hasPercent {
                fabrics.append(line)
                continue
            }
            if (hasFiber && next.range(of: "^" + percent + "$", options: .regularExpression) != nil) ||
                (hasPercent && next.range(of: "^" + fiber + "$", options: [.regularExpression, .caseInsensitive]) != nil) {
                fabrics.append(line + " " + next)
                index += 1
                continue
            }
            let sizePrefix = #"(?i)^(?:taglia|size|taille)\b\s*[:.\-]?\s*"#
            let colorPrefix = #"(?i)^(?:colore?|colour)\b\s*[:.\-]?\s*"#
            func value(after prefix: String) -> String? {
                guard let range = line.range(of: prefix, options: .regularExpression) else { return nil }
                let tail = String(line[range.upperBound...])
                return tail.isEmpty ? next : tail
            }
            let size = (value(after: sizePrefix) ?? line).uppercased()
            if size.range(of: #"^(?:EU\s*)?(?:[2-6]XS|[2-6]XL|X{0,3}[SL]|M|\d{2})(?:\s*[/\-]\s*(?:X{0,3}[SL]|M|\d{2}))?$"#, options: .regularExpression) != nil {
                if result.size.isEmpty { result.size = size }
                continue
            }
            let colorValue = value(after: colorPrefix)
            let color = (colorValue ?? line).lowercased()
            let words = color.split(whereSeparator: { !$0.isLetter }).map(String.init)
            let matches = Set(words.compactMap { colorNames[$0] })
            if let match = colorNames[color] ?? (colorValue != nil && matches.count == 1 ? matches.first : nil) {
                if result.color == "Non specificato" { result.color = match }
                continue
            }
            if let brand = value(after: #"(?i)^(?:marca|brand)\b\s*[:.\-]?\s*"#), !brand.isEmpty {
                result.brand = brand
            } else if result.brand.isEmpty && !hasFiber && !hasPercent && (2...38).contains(line.count) &&
                        line.range(of: #"(?i)(made in|lavare|wash|composizione|composition|taglia|size|taille|colou?r|dry clean|fabbricato|stirare|bleach|asciugare|tumble)"#, options: .regularExpression) == nil {
                result.brand = line
            }
        }
        result.fabric = fabrics.joined(separator: ", ")
        return result
    }

    static func apply(_ scanned: Fields, replacing previous: Fields, to fields: inout Fields) {
        for key in [\Fields.fabric, \.size, \.color, \.brand] {
            let blank = Fields()[keyPath: key]
            if fields[keyPath: key] == blank || fields[keyPath: key] == previous[keyPath: key] {
                fields[keyPath: key] = scanned[keyPath: key]
            }
        }
    }
}
