import SwiftUI

/// La figura a tutto schermo per disporre i capi a mano: trascina, pizzica e ruota ogni capo.
struct OutfitCanvas: View {
    let items: [Garment]
    /// La disposizione automatica, per "Ripristina".
    let automatic: [UUID: FigurePlacement]
    /// Riceve le posizioni scelte; vuoto vuol dire disposizione automatica.
    let done: ([UUID: FigurePlacement]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var spots: [UUID: FigurePlacement]
    @State private var selected: UUID?
    /// Il capo e la sua posizione all’inizio del gesto in corso.
    @State private var gestureID: UUID?
    @State private var gestureStart: FigurePlacement?
    @State private var change = Change.none

    private enum Change { case none, automatic, custom }
    private static let space = "outfit.canvas"

    init(items: [Garment], start: [UUID: FigurePlacement], automatic: [UUID: FigurePlacement],
         done: @escaping ([UUID: FigurePlacement]) -> Void) {
        self.items = items
        self.automatic = automatic
        self.done = done
        _spots = State(initialValue: start)
    }

    var body: some View {
        NavigationStack {
            Color.clear
                .aspectRatio(FigureSlot.aspect, contentMode: .fit)
                .overlay {
                    GeometryReader { space in
                        let size = space.size
                        ZStack {
                            ForEach(items) { item in
                                if let spot = spots[item.uuid] { piece(item, spot, in: size) }
                            }
                        }
                        .frame(width: size.width, height: size.height)
                        .coordinateSpace(.named(Self.space))
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.backdrop)
                .contentShape(.rect)
                .onTapGesture { selected = nil }
                .navigationTitle("Disponi i capi").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fine") {
                            switch change {
                            case .none: break
                            case .automatic: done([:])
                            case .custom: done(spots)
                            }
                            dismiss()
                        }
                    }
                }
                .safeAreaBar(edge: .bottom) { controls }
                .sensoryFeedback(.selection, trigger: selected) { _, new in new != nil }
        }
    }

    private func piece(_ item: Garment, _ spot: FigurePlacement, in size: CGSize) -> some View {
        let box = spot.size(in: size)
        let chosen = selected == item.uuid
        return FigurePhoto(item: item, thumbnail: false)
            .frame(width: box.width, height: box.height)
            .overlay {
                if chosen {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color.loden, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                        .padding(-6)
                }
            }
            .contentShape(.rect)
            .rotationEffect(.degrees(spot.rotation))
            .onTapGesture { choose(item.uuid) }
            .gesture(transform(item.uuid, in: size))
            .position(x: spot.x * size.width, y: spot.y * size.height)
            .zIndex(spot.z)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.title)
            .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { choose(item.uuid) }
            .accessibilityAction(named: "Più grande") { resize(item.uuid, by: 1.15) }
            .accessibilityAction(named: "Più piccolo") { resize(item.uuid, by: 1 / 1.15) }
            .accessibilityAction(named: "Porta avanti") { choose(item.uuid) }
    }

    /// Spostare, ridimensionare e ruotare insieme, partendo sempre da dove il capo era a inizio gesto.
    private func transform(_ id: UUID, in size: CGSize) -> some Gesture {
        DragGesture(coordinateSpace: .named(Self.space))
            .simultaneously(with: MagnifyGesture().simultaneously(with: RotateGesture()))
            .onChanged { value in
                if gestureID != id {
                    gestureID = id
                    gestureStart = spots[id]
                    choose(id)
                    gestureStart?.z = spots[id]?.z ?? 0
                }
                guard let start = gestureStart, size.width > 0, size.height > 0 else { return }
                var next = start
                if let drag = value.first {
                    next.x = min(max(start.x + drag.translation.width / size.width, 0), 1)
                    next.y = min(max(start.y + drag.translation.height / size.height, 0), 1)
                }
                if let scale = value.second?.first?.magnification {
                    next.width = Self.clamped(start.width * scale)
                }
                if let turn = value.second?.second?.rotation {
                    next.rotation = start.rotation + turn.degrees
                }
                spots[id] = next
                change = .custom
            }
            .onEnded { _ in
                gestureID = nil
                gestureStart = nil
            }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            Text(selected == nil ? "Tocca un capo, poi trascinalo, pizzicalo per cambiarne la misura o ruotalo con due dita."
                                 : "Trascina per spostare, pizzica per ridimensionare, ruota con due dita.")
                .font(.footnote).foregroundStyle(Color.inkSecondary).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button("Indietro", systemImage: "square.2.layers.3d.bottom.filled") { sendBack() }
                    .disabled(selected == nil)
                    .accessibilityLabel("Porta indietro")
                Button("Avanti", systemImage: "square.2.layers.3d.top.filled") { if let selected { front(selected) } }
                    .disabled(selected == nil)
                    .accessibilityLabel("Porta avanti")
                Spacer(minLength: 0)
                Button("Ripristina", systemImage: "arrow.counterclockwise") {
                    withAnimation(.snappy) {
                        spots = automatic
                        selected = nil
                        change = .automatic
                    }
                }
            }
            .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
            .font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, Metrics.margin).padding(.vertical, 8)
    }

    private static func clamped(_ width: Double) -> Double {
        min(max(width, FigurePlacement.widths.lowerBound), FigurePlacement.widths.upperBound)
    }

    /// Scegliere un capo lo porta davanti agli altri.
    private func choose(_ id: UUID) {
        selected = id
        front(id)
    }

    private func front(_ id: UUID) {
        guard let current = spots[id]?.z, let top = spots.filter({ $0.key != id }).map(\.value.z).max(), current <= top else { return }
        spots[id]?.z = top + 1
        change = .custom
    }

    private func sendBack() {
        guard let id = selected, let current = spots[id]?.z,
              let bottom = spots.filter({ $0.key != id }).map(\.value.z).min(), current >= bottom else { return }
        spots[id]?.z = bottom - 1
        change = .custom
    }

    private func resize(_ id: UUID, by factor: Double) {
        guard let width = spots[id]?.width else { return }
        spots[id]?.width = Self.clamped(width * factor)
        selected = id
        change = .custom
    }
}
