import SwiftUI

enum Imaging {
    /// Miniature già pronte: scorrendo avanti e indietro la griglia non rilegge i file. iOS la svuota se serve memoria.
    private static let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 160 * 1024 * 1024
        return cache
    }()

    static func ready(_ relative: String) -> UIImage? { memory.object(forKey: relative as NSString) }
    static func forgetAll() { memory.removeAllObjects() }

    /// Legge e decodifica fuori dal thread principale; se la cella è già uscita dallo schermo non fa nulla.
    @concurrent static func photo(_ relative: String, thumbnail: Bool) async -> UIImage? {
        guard !Task.isCancelled, let image = load(relative, thumbnail: thumbnail) else { return nil }
        let prepared = image.preparingForDisplay() ?? image
        if thumbnail, let pixels = prepared.cgImage {
            memory.setObject(prepared, forKey: relative as NSString, cost: pixels.bytesPerRow * pixels.height)
        }
        return prepared
    }

    private static func load(_ relative: String, thumbnail: Bool) -> UIImage? {
        let cached = Archive.cache.appending(path: relative + "-960.png")
        if thumbnail, let image = UIImage(contentsOfFile: cached.path) { return image }
        guard let data = try? Data(contentsOf: Archive.photos.appending(path: relative), options: .mappedIfSafe),
              let image = Foreground.preview(data, pixels: thumbnail ? 960 : 1800) else { return nil }
        if thumbnail, let png = image.pngData() {
            Archive.imageFileLock.withLock {
                // A cell may finish decoding after its garment has been deleted.
                guard Archive.fm.fileExists(atPath: Archive.photos.appending(path: relative).path) else { return }
                try? Archive.fm.createDirectory(at: cached.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? png.write(to: cached, options: .atomic)
            }
        }
        return image
    }
}

/// Foto salvata, senza sfondo proprio: il fondale lo mette chi la usa.
struct StoredPhoto: View {
    let path: String?
    var thumbnail = false
    var fill = false
    @State private var photo: UIImage?
    @State private var failed = false

    var body: some View {
        let shown = photo ?? (thumbnail ? path.flatMap(Imaging.ready) : nil)
        Color.clear
            .overlay {
                if let shown {
                    Image(uiImage: shown).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
                } else if path == nil || failed {
                    Image(systemName: path == nil ? "hanger" : "photo.badge.exclamationmark")
                        .font(.title2).foregroundStyle(Color.inkSecondary)
                }
            }
            .clipped()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(path == nil ? "Foto mancante" : failed ? "Foto non disponibile" : "Fotografia del capo")
            .accessibilityAddTraits(.isImage)
            .task(id: path) {
                failed = false
                photo = thumbnail ? path.flatMap(Imaging.ready) : nil
                guard let path, photo == nil else { return }
                let loaded = await Imaging.photo(path, thumbnail: thumbnail)
                guard !Task.isCancelled else { return }
                photo = loaded
                failed = loaded == nil
            }
    }
}

extension Garment {
    /// Vero se la foto mostrata è il ritaglio trasparente, da appoggiare sul fondale con un margine.
    var showsCutout: Bool { hasPhoto && useCutout && cutout != nil }
}

/// Il capo sul fondale: il ritaglio respira, la foto originale riempie tutto lo spazio.
struct GarmentPhoto: View {
    let item: Garment
    var thumbnail = true
    var inset: CGFloat = 14

    var body: some View {
        StoredPhoto(path: item.cover, thumbnail: thumbnail, fill: !item.showsCutout)
            .garmentShadow(item.showsCutout, radius: inset * 0.4)
            .padding(item.showsCutout ? inset : 0)
            // Scarpe e accessori più piccoli dei vestiti, come su uno stesso scaffale.
            .scaleEffect(item.showsCutout && ["Scarpe", "Accessori"].contains(item.category) ? 0.84 : 1)
    }
}

/// Miniatura per gli elenchi.
struct GarmentThumb: View {
    let item: Garment
    var width: CGFloat = 56
    var height: CGFloat = 68

    var body: some View {
        GarmentPhoto(item: item, inset: 5)
            .frame(width: width, height: height)
            .background(Color.backdrop)
            .clipShape(.rect(cornerRadius: 10))
            .accessibilityHidden(true)
    }
}
