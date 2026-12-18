import SwiftUI

// MARK: - Disegni

/// Illustrazione di un capo finto. È un disegno e non una foto, così non si confonde con i capi veri.
struct GarmentDrawing: View {
    let kind: SampleGarment.Drawing

    /// Spazio in cui sono scritte tutte le coordinate.
    private static let unit = CGSize(width: 100, height: 120)

    var body: some View {
        Canvas { canvas, size in
            let scale = min(size.width / Self.unit.width, size.height / Self.unit.height)
            canvas.translateBy(x: (size.width - Self.unit.width * scale) / 2, y: (size.height - Self.unit.height * scale) / 2)
            canvas.scaleBy(x: scale, y: scale)
            draw(in: canvas)
        }
        .aspectRatio(Self.unit.width / Self.unit.height, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func draw(in canvas: GraphicsContext) {
        switch kind {
        case .tshirt: tshirt(canvas)
        case .shirt: shirt(canvas)
        case .sweater: sweater(canvas)
        case .coat: coat(canvas)
        case .jeans: trousers(canvas, color: Self.rgb(0x3B4C6B), seam: Self.rgb(0xC79A5B), denim: true)
        case .chinos: trousers(canvas, color: Self.rgb(0xC9B48F), seam: Self.rgb(0x8E7B58), denim: false)
        case .sneakers: pair(canvas) { sneaker($0) }
        case .boots: pair(canvas) { boot($0) }
        }
    }

    private static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
    private func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    /// Disegna la metà sinistra e la specchia sull’asse verticale.
    private func mirrored(_ half: Path) -> Path {
        half.union(half.applying(CGAffineTransform(translationX: 100, y: 0).scaledBy(x: -1, y: 1)))
    }
    private func mirroredLines(_ half: Path) -> Path {
        var both = half
        both.addPath(half.applying(CGAffineTransform(translationX: 100, y: 0).scaledBy(x: -1, y: 1)))
        return both
    }

    /// Colore pieno con un’ombra appena accennata verso il basso e ai lati.
    private func cloth(_ canvas: GraphicsContext, _ shape: Path, _ color: Color) {
        canvas.fill(shape, with: .color(color))
        canvas.fill(shape, with: .linearGradient(Gradient(colors: [.white.opacity(0.10), .clear, .black.opacity(0.13)]),
                                                 startPoint: p(30, 0), endPoint: p(72, 120)))
    }
    private func line(_ canvas: GraphicsContext, _ path: Path, _ color: Color, _ width: CGFloat = 0.8, dash: [CGFloat] = []) {
        canvas.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash))
    }
    private func path(_ build: (inout Path) -> Void) -> Path { Path(build) }

    private func tshirt(_ canvas: GraphicsContext) {
        let seam = Self.rgb(0x9EA3A0)
        cloth(canvas, mirrored(path {
            $0.move(to: p(51, 22)); $0.addQuadCurve(to: p(37, 11), control: p(40, 21))
            $0.addQuadCurve(to: p(19, 20), control: p(28, 14)); $0.addQuadCurve(to: p(5, 45), control: p(10, 30))
            $0.addLine(to: p(21, 52)); $0.addLine(to: p(26, 43))
            $0.addQuadCurve(to: p(25, 109), control: p(28, 76)); $0.addQuadCurve(to: p(51, 111), control: p(38, 111)); $0.closeSubpath()
        }), Self.rgb(0xFBFBF9))
        line(canvas, mirroredLines(path {
            $0.move(to: p(34, 12.5)); $0.addQuadCurve(to: p(50, 26), control: p(38, 26))
            $0.move(to: p(22, 19)); $0.addQuadCurve(to: p(26, 43), control: p(28, 30))
            $0.move(to: p(6.5, 42)); $0.addLine(to: p(22.5, 49))
            $0.move(to: p(25.4, 105.5)); $0.addQuadCurve(to: p(50, 107.5), control: p(38, 107.5))
        }), seam)
    }

    private func longSleeves(hem: CGFloat) -> Path {
        mirrored(path {
            $0.move(to: p(51, 20)); $0.addQuadCurve(to: p(37, 11), control: p(41, 19))
            $0.addQuadCurve(to: p(21, 19), control: p(29, 14)); $0.addQuadCurve(to: p(5, 88), control: p(12, 38))
            $0.addLine(to: p(16, 91)); $0.addQuadCurve(to: p(27, 45), control: p(22, 66))
            $0.addLine(to: p(26, hem - 2)); $0.addQuadCurve(to: p(51, hem), control: p(38, hem)); $0.closeSubpath()
        })
    }

    private func sweater(_ canvas: GraphicsContext) {
        let seam = Self.rgb(0xB3A588)
        cloth(canvas, longSleeves(hem: 109), Self.rgb(0xEFE6D2))
        line(canvas, mirroredLines(path {
            $0.move(to: p(33, 12.5)); $0.addQuadCurve(to: p(50, 25), control: p(38, 25))
            $0.move(to: p(24, 18)); $0.addQuadCurve(to: p(27, 45), control: p(30, 32))
            $0.move(to: p(6.5, 81)); $0.addLine(to: p(17.5, 84))
            $0.move(to: p(26, 100)); $0.addQuadCurve(to: p(50, 102), control: p(38, 102))
        }), seam)
        // Coste e trecce: bastano pochi tratti per leggere la maglia.
        line(canvas, mirroredLines(path {
            for x in stride(from: CGFloat(29), through: 49, by: 4) { $0.move(to: p(x, 103)); $0.addLine(to: p(x, 107)) }
            for y in stride(from: CGFloat(34), through: 90, by: 8) {
                $0.move(to: p(44, y)); $0.addQuadCurve(to: p(50, y + 8), control: p(44, y + 6))
                $0.move(to: p(34, y)); $0.addLine(to: p(34, y + 4))
            }
        }), seam.opacity(0.75), 0.7)
    }

    private func shirt(_ canvas: GraphicsContext) {
        let seam = Self.rgb(0x6F8CAB)
        cloth(canvas, longSleeves(hem: 112), Self.rgb(0xA9C3DC))
        cloth(canvas, mirrored(path {
            $0.move(to: p(51, 24)); $0.addLine(to: p(42, 33)); $0.addLine(to: p(33, 14)); $0.addQuadCurve(to: p(51, 10), control: p(42, 8)); $0.closeSubpath()
        }), Self.rgb(0xBCD2E6))
        line(canvas, mirroredLines(path {
            $0.move(to: p(50, 24)); $0.addLine(to: p(42, 33)); $0.addLine(to: p(33, 14))
            $0.move(to: p(24, 17.5)); $0.addQuadCurve(to: p(27, 45), control: p(29, 32))
            $0.move(to: p(6.5, 80)); $0.addLine(to: p(17.8, 83))
            $0.move(to: p(46.5, 29)); $0.addLine(to: p(46.5, 111.5))
        }), seam)
        line(canvas, path { $0.addRect(CGRect(x: 58, y: 44, width: 12, height: 14)) }, seam)
        for y in stride(from: CGFloat(36), through: 102, by: 13) {
            canvas.fill(Path(ellipseIn: CGRect(x: 48.8, y: y, width: 2.4, height: 2.4)), with: .color(.white))
        }
    }

    private func coat(_ canvas: GraphicsContext) {
        let seam = Self.rgb(0x343D24)
        let color = Self.rgb(0x6B7750)
        cloth(canvas, mirrored(path {
            $0.move(to: p(51, 16)); $0.addLine(to: p(38, 7)); $0.addQuadCurve(to: p(23, 14), control: p(30, 10))
            $0.addQuadCurve(to: p(9, 78), control: p(14, 34)); $0.addLine(to: p(20, 81)); $0.addQuadCurve(to: p(29, 40), control: p(25, 60))
            $0.addQuadCurve(to: p(22, 114), control: p(28, 78)); $0.addQuadCurve(to: p(51, 117), control: p(36, 117)); $0.closeSubpath()
        }), color)
        let lapel = path {
            $0.move(to: p(50, 48)); $0.addLine(to: p(35, 30)); $0.addLine(to: p(38, 25)); $0.addLine(to: p(32, 21)); $0.addLine(to: p(38, 6))
            $0.addQuadCurve(to: p(50, 14), control: p(44, 13)); $0.closeSubpath()
        }
        cloth(canvas, mirroredLines(lapel), Self.rgb(0x7C885F))
        line(canvas, mirroredLines(lapel), seam)
        line(canvas, path { $0.move(to: p(50, 48)); $0.addLine(to: p(50, 117)) }, seam)
        line(canvas, mirroredLines(path {
            $0.move(to: p(26, 13)); $0.addQuadCurve(to: p(29, 40), control: p(31, 28))
            $0.move(to: p(10, 71)); $0.addLine(to: p(21, 74))
            $0.move(to: p(31, 82)); $0.addLine(to: p(41, 79))
        }), seam)
        cloth(canvas, mirrored(path { $0.addRect(CGRect(x: 27.4, y: 60, width: 23.6, height: 7)) }), Self.rgb(0x59643F))
        line(canvas, path { $0.addRoundedRect(in: CGRect(x: 46, y: 58.5, width: 10, height: 10), cornerSize: CGSize(width: 2, height: 2)) }, Self.rgb(0xC8B98E), 1.6)
        for y in [CGFloat(52), 76, 90] {
            for x in [CGFloat(43), 57] { canvas.fill(Path(ellipseIn: CGRect(x: x - 1.4, y: y - 1.4, width: 2.8, height: 2.8)), with: .color(seam)) }
        }
    }

    private func trousers(_ canvas: GraphicsContext, color: Color, seam: Color, denim: Bool) {
        cloth(canvas, mirrored(path {
            $0.move(to: p(51, 5)); $0.addLine(to: p(29, 5)); $0.addQuadCurve(to: p(21, 60), control: p(22, 28))
            $0.addLine(to: p(20, 115)); $0.addLine(to: p(41, 116)); $0.addLine(to: p(49, 45)); $0.addLine(to: p(51, 45)); $0.closeSubpath()
        }), color)
        let dash: [CGFloat] = denim ? [1.6, 1.2] : []
        line(canvas, mirroredLines(path { $0.move(to: p(28.2, 12)); $0.addLine(to: p(50, 12)) }), .black.opacity(0.3), 0.8)
        line(canvas, mirroredLines(path {
            $0.move(to: p(38, 13)); $0.addQuadCurve(to: p(25.5, 27), control: p(37, denim ? 27 : 20))
            $0.move(to: p(20.5, 110)); $0.addLine(to: p(41.2, 111))
        }), seam, 0.8, dash: dash)
        line(canvas, path {
            $0.move(to: p(50, 12)); $0.addLine(to: p(50, 45))
            $0.move(to: p(55, 13)); $0.addQuadCurve(to: p(50, 35), control: p(55.5, 32))
        }, seam, 0.8, dash: dash)
        if !denim {
            line(canvas, mirroredLines(path { $0.move(to: p(34, 24)); $0.addLine(to: p(31, 108)) }), seam.opacity(0.5), 0.6)
        }
        canvas.fill(Path(ellipseIn: CGRect(x: 48.4, y: 7, width: 3.2, height: 3.2)), with: .color(seam))
    }

    /// Le scarpe si vedono a coppie: quella dietro un po’ più in alto e in ombra.
    private func pair(_ canvas: GraphicsContext, _ shoe: (GraphicsContext) -> Void) {
        var back = canvas
        back.translateBy(x: 13, y: 24); back.scaleBy(x: 0.82, y: 0.82)
        shoe(back)
        var front = canvas
        front.translateBy(x: 1, y: 43); front.scaleBy(x: 0.82, y: 0.82)
        shoe(front)
    }

    private func sneaker(_ canvas: GraphicsContext) {
        let seam = Self.rgb(0xA4A9A5)
        let upper = path {
            $0.move(to: p(8, 22)); $0.addQuadCurve(to: p(36, 20), control: p(24, 28))
            $0.addQuadCurve(to: p(68, 42), control: p(52, 38)); $0.addQuadCurve(to: p(95, 58), control: p(94, 44))
            $0.addLine(to: p(95, 62)); $0.addLine(to: p(7, 62)); $0.addQuadCurve(to: p(8, 22), control: p(3, 42)); $0.closeSubpath()
        }
        cloth(canvas, upper, Self.rgb(0xF9F9F6))
        line(canvas, upper, seam, 0.8)
        cloth(canvas, path {
            $0.move(to: p(8, 22)); $0.addQuadCurve(to: p(20, 26), control: p(14, 26)); $0.addLine(to: p(21, 42)); $0.addLine(to: p(5.8, 42)); $0.closeSubpath()
        }, Self.rgb(0x6B7750))
        cloth(canvas, Path(roundedRect: CGRect(x: 4, y: 60, width: 93, height: 10), cornerRadius: 5), Self.rgb(0xE4DFD2))
        line(canvas, Path(roundedRect: CGRect(x: 4, y: 60, width: 93, height: 10), cornerRadius: 5), seam, 0.8)
        line(canvas, path {
            $0.move(to: p(30, 60)); $0.addQuadCurve(to: p(40, 34), control: p(36, 48))
            $0.move(to: p(70, 60)); $0.addQuadCurve(to: p(76, 45), control: p(70, 50))
            for i in 0..<4 { let x = 40 + CGFloat(i) * 7; $0.move(to: p(x, 25.5 + CGFloat(i) * 4)); $0.addLine(to: p(x - 4, 33 + CGFloat(i) * 4)) }
        }, seam, 1.2)
    }

    private func boot(_ canvas: GraphicsContext) {
        let dark = Self.rgb(0x3A281C)
        let upper = path {
            $0.move(to: p(14, 0)); $0.addLine(to: p(46, 0)); $0.addQuadCurve(to: p(50, 34), control: p(44, 22))
            $0.addQuadCurve(to: p(92, 58), control: p(90, 38)); $0.addLine(to: p(92, 63)); $0.addLine(to: p(11, 63))
            $0.addQuadCurve(to: p(14, 0), control: p(15, 30)); $0.closeSubpath()
        }
        cloth(canvas, upper, Self.rgb(0x7A5138))
        line(canvas, upper, dark, 0.8)
        cloth(canvas, path {
            $0.move(to: p(24, 1)); $0.addLine(to: p(37, 1)); $0.addQuadCurve(to: p(30.5, 34), control: p(36, 24)); $0.addQuadCurve(to: p(24, 1), control: p(25, 24)); $0.closeSubpath()
        }, dark)
        cloth(canvas, path {
            $0.move(to: p(9, 62)); $0.addLine(to: p(95, 62)); $0.addQuadCurve(to: p(94, 70), control: p(97, 67))
            $0.addLine(to: p(38, 70)); $0.addLine(to: p(34, 74)); $0.addLine(to: p(9, 74)); $0.closeSubpath()
        }, dark)
    }
}

// MARK: - Armadio di esempio

/// Capi disegnati e un outfit per tre giornate. Nulla di ciò che si vede qui è salvato.
struct SampleWardrobeView: View {
    /// Vero quando si rivede la presentazione con i propri capi già salvati: l’esempio si apre sopra e si chiude.
    var preview = false
    let remove: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var day = SampleDay.cool

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Armadio di esempio").font(.title2.bold()).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                Text(preview ? "Sono capi disegnati e non vengono salvati. Il tuo guardaroba non cambia."
                     : "Sono capi disegnati, per farti un’idea: non vengono salvati. L’esempio sparisce da solo quando aggiungi un capo vero.")
                    .font(.subheadline).foregroundStyle(Color.inkSecondary).fixedSize(horizontal: false, vertical: true)
                Button(preview ? "Chiudi l’esempio" : "Togli l’esempio", systemImage: "xmark", action: remove)
                    .buttonStyle(.bordered).buttonBorderShape(.capsule).padding(.top, 4)
                    .accessibilityIdentifier("sample.remove")
            }
            .padding(.horizontal, Metrics.margin - Metrics.gridGap)
            VStack(alignment: .leading, spacing: 12) {
                Text("Un outfit per la giornata").font(.headline).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                if type.isAccessibilitySize {
                    Picker("Giornata", selection: $day) { ForEach(SampleDay.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.menu)
                } else {
                    Picker("Giornata", selection: $day) { ForEach(SampleDay.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                }
                let outfit = day.outfit
                HStack(spacing: 10) {
                    ForEach(outfit) { item in
                        GarmentDrawing(kind: item.drawing).garmentShadow(radius: 4).transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity).frame(height: 130)
                .padding(.horizontal, 16).padding(.vertical, 18)
                .background(Color.backdrop, in: .rect(cornerRadius: 16))
                .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: day)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Outfit: " + outfit.map(\.name).joined(separator: ", "))
                Text(outfit.map(\.name).joined(separator: " · ")).font(.footnote).foregroundStyle(Color.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
            }
            .padding(.horizontal, Metrics.margin - Metrics.gridGap)
            let columns = type.isAccessibilitySize ? [GridItem(.flexible())]
                : [GridItem(.adaptive(minimum: 145), spacing: Metrics.gridGap, alignment: .top)]
            LazyVGrid(columns: columns, spacing: 20) {
                ForEach(SampleGarment.all) { item in tile(item) }
            }
        }
        .padding(.horizontal, Metrics.gridGap).padding(.top, 12).padding(.bottom, 24)
    }

    private func tile(_ item: SampleGarment) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.backdrop.aspectRatio(0.8, contentMode: .fit)
                .overlay { GarmentDrawing(kind: item.drawing).garmentShadow().padding(22) }
                .overlay(alignment: .topLeading) {
                    Text("Esempio").font(.caption.weight(.semibold)).foregroundStyle(Color.ink)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(Color.surface, in: .capsule).padding(8)
                }
                .clipShape(.rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                Text("\(item.color) · \(item.fabric)").font(.footnote).foregroundStyle(Color.inkSecondary)
            }.padding(.horizontal, 4)
        }.accessibilityElement(children: .combine)
    }
}
