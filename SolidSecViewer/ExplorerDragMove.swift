import SwiftUI
import UIKit

// MARK: - Arrastrar y soltar propio
//
// El arrastre del sistema (onDrag/onDrop) depende de tipos y de la sesión de
// UIKit y no es fiable cuando la app corre en entornos como LiveContainer.
// Este sistema usa un gesto propio sobre el asa de cada fila: mantén
// presionada el asa, arrastra y suelta sobre una carpeta o sobre el otro panel.

enum ExplorerDropTarget {
    case folder(ExplorerFileItem, pane: Int)
    case pane(Int)
    case vaultFolder(UUID)
    case location(ExplorerStorageLocation)
}

struct ExplorerDropRequest {
    let items: [ExplorerFileItem]
    let sourcePane: Int
    let target: ExplorerDropTarget
}

struct ExplorerDragCallbacks {
    let began: (CGPoint) -> Bool
    let moved: (CGPoint) -> Void
    let ended: (CGPoint, Bool) -> Void
}

/// La posición del dedo vive aparte: así solo se redibuja la "sombra" mientras
/// se arrastra, no las listas completas.
@MainActor
final class ExplorerDragPointer: ObservableObject {
    @Published var location: CGPoint = .zero
}

@MainActor
final class ExplorerDragState: ObservableObject {
    @Published private(set) var isDragging = false
    @Published private(set) var items: [ExplorerFileItem] = []
    @Published private(set) var highlightedFolderKey: String?
    @Published private(set) var highlightedPane: Int?

    let pointer = ExplorerDragPointer()
    private(set) var sourcePane = 0

    private struct Probe {
        weak var view: UIView?
        let pane: Int
        let item: ExplorerFileItem?
    }

    private struct ExternalProbe {
        weak var view: UIView?
        let location: ExplorerStorageLocation
        let pane: Int
    }

    private struct VaultFolderProbe {
        weak var view: UIView?
        let folderID: UUID
    }

    private var folderProbes: [String: Probe] = [:]
    private var paneProbes: [Int: Probe] = [:]
    private var externalProbes: [String: ExternalProbe] = [:]
    private var vaultFolderProbes: [String: VaultFolderProbe] = [:]

    static func folderKey(pane: Int, id: String) -> String {
        "\(pane)|\(id)"
    }

    static func vaultFolderKey(_ id: UUID) -> String {
        "vault|\(id.uuidString)"
    }

    func registerVaultFolder(key: String, folderID: UUID, view: UIView?) {
        if let view {
            vaultFolderProbes[key] = VaultFolderProbe(view: view, folderID: folderID)
        } else {
            vaultFolderProbes.removeValue(forKey: key)
        }
    }

    static func externalKey(pane: Int, id: UUID) -> String {
        "ext|\(pane)|\(id.uuidString)"
    }

    func registerExternal(
        key: String,
        location: ExplorerStorageLocation,
        pane: Int,
        view: UIView?
    ) {
        if let view {
            externalProbes[key] = ExternalProbe(view: view, location: location, pane: pane)
        } else {
            externalProbes.removeValue(forKey: key)
        }
    }

    // MARK: Registro de zonas (se lee la posición real al soltar)

    func registerFolder(
        key: String,
        pane: Int,
        item: ExplorerFileItem,
        view: UIView?
    ) {
        if let view {
            folderProbes[key] = Probe(view: view, pane: pane, item: item)
        } else {
            folderProbes.removeValue(forKey: key)
        }
    }

    func registerPane(_ index: Int, view: UIView?) {
        if let view {
            paneProbes[index] = Probe(view: view, pane: index, item: nil)
        } else {
            paneProbes.removeValue(forKey: index)
        }
    }

    // MARK: Ciclo del arrastre

    func begin(items: [ExplorerFileItem], sourcePane: Int, at point: CGPoint) -> Bool {
        guard !isDragging, !items.isEmpty else { return false }
        self.items = items
        self.sourcePane = sourcePane
        pointer.location = point
        isDragging = true
        updateHighlight(at: point)
        return true
    }

    func move(to point: CGPoint) {
        guard isDragging else { return }

        pointer.location = point
        updateHighlight(at: point)
    }

    func finish(at point: CGPoint) -> ExplorerDropRequest? {
        guard isDragging else { return nil }

        let destination = target(at: point)
        let request = destination.map {
            ExplorerDropRequest(
                items: items,
                sourcePane: sourcePane,
                target: $0
            )
        }

        reset()
        return request
    }

    func cancel() {
        reset()
    }

    private func reset() {
        isDragging = false
        items = []

        if highlightedFolderKey != nil {
            highlightedFolderKey = nil
        }

        if highlightedPane != nil {
            highlightedPane = nil
        }
    }

    private func updateHighlight(at point: CGPoint) {
        var folderKey: String?
        var pane: Int?

        switch target(at: point) {
        case .folder(let item, let paneIndex)?:
            folderKey = Self.folderKey(pane: paneIndex, id: item.id)
        case .pane(let index)?:
            pane = index
        case .vaultFolder(let folderID)?:
            folderKey = Self.vaultFolderKey(folderID)
        case .location(let location)?:
            folderKey = externalProbes.first(where: { _, entry in
                entry.location.id == location.id && contains(point, view: entry.view, pane: entry.pane)
            })?.key
        case nil:
            break
        }

        if highlightedFolderKey != folderKey {
            highlightedFolderKey = folderKey
            if folderKey != nil {
                NikaidoTheme.haptic(.light)
            }
        }

        if highlightedPane != pane {
            highlightedPane = pane
            if pane != nil { NikaidoTheme.haptic(.light) }
        }
    }

    /// Ignore cached/partially hidden cells beyond their scroll viewport.
    private func contains(_ point: CGPoint, view: UIView?, pane: Int) -> Bool {
        guard let view, let window = view.window,
              let panel = paneProbes[pane]?.view, panel.window === window else { return false }
        var visible = view.convert(view.bounds, to: nil)
            .intersection(panel.convert(panel.bounds, to: nil))
        var ancestor = view.superview
        while let parent = ancestor {
            if parent.isHidden || parent.alpha <= 0.01 { return false }
            if parent.clipsToBounds || parent is UIScrollView {
                visible = visible.intersection(parent.convert(parent.bounds, to: nil))
            }
            ancestor = parent.superview
        }
        return !visible.isEmpty && visible.contains(point)
    }

    /// A visible folder wins over its pane; an invalid folder never falls through.
    private func validDestination(_ url: URL) -> Bool {
        let destination = ExplorerFileEngine.literalPathComponents(url)
        return items.allSatisfy { item in
            let source = ExplorerFileEngine.literalPathComponents(item.url)
            let parent = ExplorerFileEngine.literalPathComponents(item.url.deletingLastPathComponent())
            if parent == destination { return false }
            if item.isDirectory && destination.starts(with: source) { return false }
            return true
        }
    }

    private func target(at point: CGPoint) -> ExplorerDropTarget? {
        for entry in externalProbes.values {
            if contains(point, view: entry.view, pane: entry.pane) {
                return validDestination(entry.location.rootURL) ? .location(entry.location) : nil
            }
        }

        if sourcePane == 0 {
            for entry in vaultFolderProbes.values {
                if contains(point, view: entry.view, pane: 1) {
                    return .vaultFolder(entry.folderID)
                }
            }
        }

        for entry in folderProbes.values {
            guard let item = entry.item else { continue }
            if contains(point, view: entry.view, pane: entry.pane) {
                return validDestination(item.url) ? .folder(item, pane: entry.pane) : nil
            }
        }

        for (index, entry) in paneProbes where index != sourcePane {
            if contains(point, view: entry.view, pane: index) {
                return .pane(index)
            }
        }
        return nil
    }
}

// MARK: - Sondas de posición

final class ExplorerFrameProbeView: UIView {
    var key: String?
    var register: (@MainActor (String, UIView?) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()

        guard let key else { return }

        register?(key, window == nil ? nil : self)
    }
}

struct ExplorerFrameProbe: UIViewRepresentable {
    let key: String
    let register: @MainActor (String, UIView?) -> Void

    func makeUIView(context: Context) -> ExplorerFrameProbeView {
        let view = ExplorerFrameProbeView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.key = key
        view.register = register
        return view
    }

    func updateUIView(_ view: ExplorerFrameProbeView, context: Context) {
        if view.key != key {
            if let old = view.key {
                register(old, nil)
            }

            view.key = key
        }

        view.register = register

        if view.window != nil {
            register(key, view)
        }
    }

    static func dismantleUIView(
        _ view: ExplorerFrameProbeView,
        coordinator: Void
    ) {
        if let key = view.key {
            view.register?(key, nil)
        }
    }
}

extension View {
    /// Marca una fila de carpeta como destino posible de un arrastre.
    @ViewBuilder
    func explorerFolderProbe(
        _ state: ExplorerDragState,
        pane: Int,
        item: ExplorerFileItem
    ) -> some View {
        if item.isDirectory {
            background(
                ExplorerFrameProbe(
                    key: ExplorerDragState.folderKey(pane: pane, id: item.id)
                ) { key, view in
                    state.registerFolder(
                        key: key,
                        pane: pane,
                        item: item,
                        view: view
                    )
                }
            )
        } else {
            self
        }
    }

    /// Marca una carpeta añadida (iCloud / iPhone) como destino de un arrastre.
    func explorerExternalProbe(
        _ state: ExplorerDragState,
        location: ExplorerStorageLocation,
        pane: Int
    ) -> some View {
        background(
            ExplorerFrameProbe(
                key: ExplorerDragState.externalKey(pane: pane, id: location.id)
            ) { key, view in
                state.registerExternal(
                    key: key,
                    location: location,
                    pane: pane,
                    view: view
                )
            }
        )
    }

    /// Cada carpeta cifrada es un destino distinto sin exponer su contenido.
    @ViewBuilder
    func explorerVaultFolderProbe(
        _ state: ExplorerDragState,
        entry: PrivateVaultEntry
    ) -> some View {
        if entry.kind == .folder && !entry.isSecCollectionFolder {
            background(
                ExplorerFrameProbe(key: ExplorerDragState.vaultFolderKey(entry.id)) { key, view in
                    state.registerVaultFolder(key: key, folderID: entry.id, view: view)
                }
            )
        } else {
            self
        }
    }

    /// Marca todo un panel como destino posible de un arrastre.
    func explorerPaneProbe(
        _ state: ExplorerDragState,
        pane: Int
    ) -> some View {
        background(
            ExplorerFrameProbe(key: "pane-\(pane)") { _, view in
                state.registerPane(pane, view: view)
            }
        )
    }
}

// MARK: - Asa de arrastre

struct ExplorerDragHandle: View {
    let callbacks: ExplorerDragCallbacks

    @State private var began = false
    @State private var rejected = false
    @State private var generation = 0
    @GestureState private var gestureActive = false

    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .highPriorityGesture(dragGesture)
            .accessibilityLabel("Arrastrar archivo")
            .accessibilityHint("Desliza el asa directamente hacia otra carpeta o panel")
            .onChange(of: gestureActive) { active in
                guard !active else { return }
                rejected = false
                let attempt = generation
                // Also cancel interrupted gestures (e.g. opening a system menu).
                // Defer so a normal onEnded can finish first.
                DispatchQueue.main.async {
                    guard began, generation == attempt else { return }
                    began = false
                    callbacks.ended(.zero, false)
                }
            }
            .onDisappear {
                if began {
                    began = false
                    callbacks.ended(.zero, false)
                }
            }
    }

    private var dragGesture: some Gesture {
        // A dedicated handle needs no long press. The short distance threshold
        // keeps normal taps on the row separate from file movement.
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($gestureActive) { _, active, _ in active = true }
            .onChanged { value in
                guard !rejected else { return }
                if !began {
                    generation += 1
                    began = callbacks.began(value.location)
                    rejected = !began
                }
                if began { callbacks.moved(value.location) }
            }
            .onEnded { value in
                rejected = false
                guard began else { return }
                began = false
                callbacks.ended(value.location, true)
            }
    }
}

// MARK: - "Sombra" que sigue al dedo

struct ExplorerDragGhostLayer: View {
    @ObservedObject var dragState: ExplorerDragState
    @ObservedObject var pointer: ExplorerDragPointer

    @Environment(\.nikaidoAccent) private var nikaidoAccent

    var body: some View {
        GeometryReader { proxy in
            if dragState.isDragging, let first = dragState.items.first {
                let origin = proxy.frame(in: .global).origin

                chip(first)
                    .position(
                        x: min(max(pointer.location.x - origin.x, min(120, proxy.size.width / 2)),
                               max(proxy.size.width - 120, proxy.size.width / 2)),
                        y: max(24, pointer.location.y - origin.y - 48)
                    )
            }
        }
        .allowsHitTesting(false)
    }

    private func chip(_ first: ExplorerFileItem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: first.systemImage)
                .foregroundStyle(nikaidoAccent)

            VStack(alignment: .leading, spacing: 2) {
                Text(
                    dragState.items.count == 1
                    ? first.name
                    : "\(dragState.items.count) elementos"
                )
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                Text(dragState.highlightedPane != nil ? "Suelta aquí"
                     : dragState.highlightedFolderKey != nil ? "Soltar en carpeta"
                     : "Lleva al panel de destino")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(
            Capsule().stroke(nikaidoAccent.opacity(0.6), lineWidth: 1.5)
        )
        .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
        .frame(maxWidth: 260)
    }
}


// MARK: - Carpetas añadidas en el inicio (con su distintivo)

extension ExplorerStorageSource {
    var badgeColor: Color {
        switch self {
        case .iCloud: return Color(red: 0.25, green: 0.55, blue: 0.95)
        case .iPhone: return Color(white: 0.35)
        case .provider: return Color(red: 0.95, green: 0.62, blue: 0.15)
        case .app: return Color(red: 0.38, green: 0.36, blue: 0.96)
        case .unknown: return Color.gray
        }
    }
}

/// Carpeta con un distintivo: nube si es de iCloud, manzana si es del iPhone.
struct ExplorerLocationBadgeIcon: View {
    let source: ExplorerStorageSource
    let folderColor: Color
    var size: CGFloat = 30

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: "folder.fill")
                .font(.system(size: size * 0.72))
                .foregroundStyle(folderColor)
                .frame(width: size + 6, height: size)

            Image(systemName: source.symbol)
                .font(.system(size: size * 0.34, weight: .bold))
                .foregroundStyle(.white)
                .padding(size * 0.1)
                .background(source.badgeColor, in: Circle())
                .overlay(
                    Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 1.5)
                )
                .offset(x: size * 0.12, y: size * 0.1)
        }
        .frame(width: size + 12, height: size + 6)
    }
}

struct ExplorerExternalLocationRow: View {
    let location: ExplorerStorageLocation
    let isDropTarget: Bool

    @Environment(\.nikaidoAccent) private var nikaidoAccent
    @Environment(\.nikaidoFolderColor) private var folderColor

    var body: some View {
        HStack(spacing: 12) {
            ExplorerLocationBadgeIcon(
                source: location.source,
                folderColor: folderColor,
                size: 30
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(location.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)

                Text(location.source.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isDropTarget ? nikaidoAccent.opacity(0.22) : Color.clear)
                .padding(.horizontal, -6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(nikaidoAccent, lineWidth: isDropTarget ? 2 : 0)
                .padding(.horizontal, -6)
        )
    }
}

struct ExplorerExternalLocationCell: View {
    let location: ExplorerStorageLocation
    let isDropTarget: Bool

    @Environment(\.nikaidoAccent) private var nikaidoAccent
    @Environment(\.nikaidoFolderColor) private var folderColor

    var body: some View {
        VStack(spacing: 8) {
            Color.clear
                .aspectRatio(1.1, contentMode: .fit)
                .overlay {
                    ZStack {
                        folderColor.opacity(0.12)

                        ExplorerLocationBadgeIcon(
                            source: location.source,
                            folderColor: folderColor,
                            size: 46
                        )
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            Text(location.name)
                .font(.caption.weight(.medium))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(maxWidth: .infinity)

            Text(location.source.title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(
                    isDropTarget ? nikaidoAccent : Color.clear,
                    lineWidth: 2
                )
        )
    }
}


// MARK: - Auto-scroll on drag near either panel edge

/// A UIKit probe paired with both SwiftUI List and ScrollView. LiveContainer's
/// custom handle gesture does not trigger UIKit's built-in drag autoscroll.
struct ExplorerDragEdgeScroll: UIViewRepresentable {
    @ObservedObject var state: ExplorerDragState

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        context.coordinator.host = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.host = uiView
        context.coordinator.state = state
        context.coordinator.setActive(state.isDragging)
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.setActive(false)
        coordinator.host = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator: NSObject {
        weak var host: UIView?
        weak var state: ExplorerDragState?
        private var displayLink: CADisplayLink?
        private weak var cachedScroll: UIScrollView?

        func setActive(_ active: Bool) {
            if active, displayLink == nil {
                let link = CADisplayLink(target: self, selector: #selector(tick))
                link.preferredFramesPerSecond = 30
                link.add(to: .main, forMode: .common)
                displayLink = link
            } else if !active {
                displayLink?.invalidate()
                displayLink = nil
                cachedScroll = nil
            }
        }

        @objc private func tick() {
            guard let host, let window = host.window, let state,
                  state.isDragging else {
                setActive(false)
                return
            }

            // Compare in the same window coordinates as DragGesture(.global).
            let finger = state.pointer.location
            let panelRect = host.convert(host.bounds, to: nil)
            guard panelRect.contains(finger) else { return }

            let edge: CGFloat = min(65, panelRect.height * 0.25)
            let distanceTop = finger.y - panelRect.minY
            let distanceBottom = panelRect.maxY - finger.y
            let step: CGFloat
            if distanceTop < edge {
                step = -max(3, (edge - distanceTop) * 0.30)
            } else if distanceBottom < edge {
                step = max(3, (edge - distanceBottom) * 0.30)
            } else {
                return
            }

            let scroll: UIScrollView
            if let cached = cachedScroll, cached.window === window,
               cached.convert(cached.bounds, to: nil).intersects(panelRect) {
                scroll = cached
            } else {
                guard let found = nearestScrollView(to: host, panelRect: panelRect,
                                                    in: window) else { return }
                cachedScroll = found
                scroll = found
            }
            let insets = scroll.adjustedContentInset
            let minimum = -insets.top
            let maximum = max(minimum, scroll.contentSize.height
                              - scroll.bounds.height + insets.bottom)
            let next = min(maximum, max(minimum, scroll.contentOffset.y + step))
            if abs(next - scroll.contentOffset.y) > 0.1 {
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: next), animated: false)
                // Folder hit-testing changes as the rows move underneath the finger.
                state.move(to: finger)
            }
        }

        private func nearestScrollView(to host: UIView, panelRect: CGRect,
                                       in window: UIWindow) -> UIScrollView? {
            // SwiftUI List and ScrollView are siblings of this background view.
            var parent: UIView? = host.superview
            while let view = parent {
                let matches = scrollViews(in: view).filter { scroll in
                    let frame = scroll.convert(scroll.bounds, to: nil)
                    return frame.intersects(panelRect)
                        && frame.width >= panelRect.width * 0.75
                        && frame.height >= panelRect.height * 0.65
                        && scroll.contentSize.height > scroll.bounds.height + 1
                }
                if let closest = matches.min(by: { lhs, rhs in
                    abs(lhs.bounds.height - panelRect.height)
                    < abs(rhs.bounds.height - panelRect.height)
                }) {
                    return closest
                }
                parent = view.superview
            }
            return nil
        }

        private func scrollViews(in view: UIView) -> [UIScrollView] {
            var result: [UIScrollView] = []
            if let scroll = view as? UIScrollView { result.append(scroll) }
            for child in view.subviews {
                result.append(contentsOf: scrollViews(in: child))
            }
            return result
        }
    }
}
