import SwiftUI
import UIKit

/// Corregge a mano il ritaglio: con un dito si toglie o si recupera, con due si ingrandisce e ci si sposta.
struct CutoutEditor: View {
    let draft: ReviewDraft
    let done: (ReviewDraft) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var canvas = RetouchCanvas()
    @State private var mode = RetouchCanvas.Mode.erase
    @State private var size = 26.0
    @State private var ready = false
    @State private var saving = false
    @State private var failure: String?

    var body: some View {
        Group {
            if ready { CanvasHost(canvas: canvas) }
            else if failure == nil { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            else { Color.backdrop }
        }
        .background(Color.backdrop)
        .safeAreaBar(edge: .bottom) { controls }
        .navigationTitle("Ritocca").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() }.disabled(saving) }
            ToolbarItem(placement: .confirmationAction) {
                if saving { ProgressView() } else { Button("Fine", action: save).disabled(!canvas.hasChanges) }
            }
        }
        .disabled(saving)
        .task {
            guard !ready else { return }
            let original = draft.original, mask = draft.cutout?.mask
            let images = await Task.detached { () -> (CGImage, ForegroundMatte)? in
                guard let photo = Foreground.orientedImage(original, pixels: 2200),
                      let shape = mask.flatMap({ Foreground.orientedImage($0, pixels: 2200) }),
                      let matte = ForegroundMatte(mask: shape, width: photo.width, height: photo.height) else { return nil }
                return (photo, matte)
            }.value
            if let images, canvas.load(photo: images.0, matte: images.1) { ready = true }
            else { failure = "Non riesco ad aprire questo ritaglio." }
        }
        .onChange(of: mode) { canvas.mode = mode }
        .onChange(of: size, initial: true) { canvas.brush = size }
        .failureAlert($failure)
    }

    private var controls: some View {
        VStack(spacing: 12) {
            Text(mode == .erase ? "Passa il dito su ciò che non fa parte del capo." : "Passa il dito dove manca un pezzo del capo.")
                .font(.footnote).foregroundStyle(Color.inkSecondary).multilineTextAlignment(.center)
            Picker("Pennello", selection: $mode) {
                Text("Togli").tag(RetouchCanvas.Mode.erase)
                Text("Recupera").tag(RetouchCanvas.Mode.restore)
            }.pickerStyle(.segmented)
            HStack(spacing: 14) {
                Image(systemName: "circle.fill").font(.system(size: 8)).foregroundStyle(Color.inkSecondary).accessibilityHidden(true)
                Slider(value: $size, in: 8...70) { Text("Dimensione del pennello") }
                Image(systemName: "circle.fill").font(.system(size: 20)).foregroundStyle(Color.inkSecondary).accessibilityHidden(true)
                Button { canvas.undo() } label: {
                    Image(systemName: "arrow.uturn.backward").font(.system(size: 17, weight: .medium)).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle)
                .disabled(!canvas.hasChanges).opacity(canvas.hasChanges ? 1 : 0.4)
                .accessibilityLabel("Annulla l’ultimo tratto")
            }
        }
        .padding(.horizontal, Metrics.margin).padding(.vertical, 10)
    }

    private func save() {
        guard let mask = canvas.maskImage else { return }
        saving = true
        Task {
            defer { saving = false }
            guard let updated = await draft.updated(mask: mask) else {
                failure = "Del capo non è rimasto abbastanza. Annulla qualche tratto e riprova."
                return
            }
            done(updated)
            dismiss()
        }
    }
}

private struct CanvasHost: UIViewRepresentable {
    let canvas: RetouchCanvas
    func makeUIView(context: Context) -> UIView { canvas.view }
    func updateUIView(_ view: UIView, context: Context) {}
}

@MainActor @Observable final class RetouchCanvas: NSObject, UIScrollViewDelegate {
    enum Mode { case erase, restore }

    var hasChanges: Bool { !history.isEmpty }
    @ObservationIgnored var mode = Mode.erase
    /// Diametro del pennello sullo schermo, qualunque sia l’ingrandimento.
    @ObservationIgnored var brush = 26.0

    private var history: [CGImage] = []
    @ObservationIgnored private var context: CGContext?
    @ObservationIgnored private var points: [CGPoint] = []
    @ObservationIgnored private var strokeWidth: CGFloat = 1

    @ObservationIgnored private lazy var scroll = FittingScrollView()
    private let content = UIView(), faded = UIImageView(), garment = UIImageView()
    private let cover = CALayer(), stroke = CAShapeLayer()

    var view: UIView { scroll }
    var maskImage: CGImage? { context?.makeImage() }

    func load(photo: CGImage, matte: ForegroundMatte) -> Bool {
        guard let context = CGContext(data: nil, width: matte.width, height: matte.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let mask = matte.maskImage else { return false }
        context.draw(mask, in: CGRect(x: 0, y: 0, width: matte.width, height: matte.height))
        context.setLineCap(.round)
        context.setLineJoin(.round)
        self.context = context

        let image = UIImage(cgImage: photo)
        let frame = CGRect(x: 0, y: 0, width: photo.width, height: photo.height)
        content.frame = frame
        for view in [faded, garment] {
            view.image = image
            view.frame = frame
            content.addSubview(view)
        }
        faded.alpha = 0.22
        cover.frame = frame
        garment.layer.mask = cover
        stroke.frame = frame
        stroke.fillColor = nil
        stroke.lineCap = .round
        stroke.lineJoin = .round
        content.layer.addSublayer(stroke)

        scroll.delegate = self
        scroll.content = content
        scroll.addSubview(content)
        scroll.contentSize = frame.size
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.panGestureRecognizer.minimumNumberOfTouches = 2
        scroll.delaysContentTouches = false
        let draw = UIPanGestureRecognizer(target: self, action: #selector(paint))
        draw.maximumNumberOfTouches = 1
        content.addGestureRecognizer(draw)
        content.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(dot)))
        content.isUserInteractionEnabled = true
        content.isAccessibilityElement = true
        content.accessibilityLabel = "Foto del capo da ritoccare"
        content.accessibilityTraits = [.image, .allowsDirectInteraction]
        refresh()
        return true
    }

    func undo() {
        guard let last = history.popLast(), let context else { return }
        context.setBlendMode(.copy)
        context.draw(last, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.setBlendMode(.normal)
        refresh()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { scroll.center() }

    @objc private func dot(_ gesture: UITapGestureRecognizer) {
        strokeWidth = brush / scroll.zoomScale
        points = [gesture.location(in: content)]
        commit()
    }

    @objc private func paint(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: content)
        switch gesture.state {
        case .began:
            strokeWidth = brush / scroll.zoomScale
            let moved = gesture.translation(in: content)
            points = [CGPoint(x: point.x - moved.x, y: point.y - moved.y), point]
        case .changed: points.append(point)
        case .ended: commit(); return
        default: points = []
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stroke.strokeColor = UIColor(mode == .erase ? Color.signal : Color.loden).withAlphaComponent(0.55).cgColor
        stroke.lineWidth = strokeWidth
        stroke.path = path
        CATransaction.commit()
    }

    private var path: CGPath? {
        guard let first = points.first else { return nil }
        let path = CGMutablePath()
        path.move(to: first)
        path.addLine(to: first)
        for point in points.dropFirst() { path.addLine(to: point) }
        return path
    }

    private func commit() {
        guard let context, let path, let before = context.makeImage() else { return }
        history.append(before)
        if history.count > 15 { history.removeFirst() }
        context.saveGState()
        // La foto ha l’origine in alto, il disegno in basso.
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: 1, y: -1)
        context.setStrokeColor(gray: mode == .erase ? 0 : 1, alpha: 1)
        context.setLineWidth(strokeWidth)
        context.addPath(path)
        context.strokePath()
        context.restoreGState()
        points = []
        refresh()
    }

    /// Core Animation usa come maschera la trasparenza: il grigio della maschera diventa il canale alfa di un’immagine nera.
    private func refresh() {
        guard let context, let bytes = context.data else { return }
        let width = context.width, height = context.height, row = context.bytesPerRow
        let mask = bytes.assumingMemoryBound(to: UInt8.self)
        var pixels = [UInt32](repeating: 0, count: width * height)
        pixels.withUnsafeMutableBufferPointer { output in
            for y in 0..<height {
                for x in 0..<width { output[y * width + x] = UInt32(mask[y * row + x]) << 24 }
            }
        }
        guard let provider = CGDataProvider(data: pixels.withUnsafeBytes { Data($0) } as CFData) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cover.contents = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                 space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                 provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        stroke.path = nil
        CATransaction.commit()
    }
}

/// Mostra la foto intera appena si conosce lo spazio disponibile, poi la tiene al centro.
private final class FittingScrollView: UIScrollView {
    weak var content: UIView?
    private var fitted = CGSize.zero

    override func layoutSubviews() {
        super.layoutSubviews()
        let area = bounds.inset(by: adjustedContentInset.sanitized(contentInset)).size
        guard let content, area.width > 0, area.height > 0, bounds.size != fitted else { return }
        fitted = bounds.size
        let size = content.bounds.size
        let scale = min(area.width / size.width, area.height / size.height) * 0.94
        minimumZoomScale = scale
        maximumZoomScale = scale * 8
        zoomScale = scale
        center()
        contentOffset = CGPoint(x: -adjustedContentInset.left, y: -adjustedContentInset.top)
    }

    /// Le barre possono comparire dopo la prima misura.
    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        fitted = .zero
        setNeedsLayout()
    }

    func center() {
        guard let content else { return }
        let safe = safeAreaInsets
        let width = bounds.width - safe.left - safe.right, height = bounds.height - safe.top - safe.bottom
        let x = max(0, (width - content.frame.width) / 2), y = max(0, (height - content.frame.height) / 2)
        contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }
}

private extension UIEdgeInsets {
    /// Solo i margini delle barre, senza quelli aggiunti per centrare.
    func sanitized(_ own: UIEdgeInsets) -> UIEdgeInsets {
        UIEdgeInsets(top: top - own.top, left: left - own.left, bottom: bottom - own.bottom, right: right - own.right)
    }
}
