import SwiftUI
import UIKit

// MARK: - Peticiones desde el inicio hacia el Explorador

struct ExplorerLaunchRequest: Identifiable, Equatable {
    enum Kind: Equatable {
        case files
        case location(UUID)
        case folder(UUID, URL)
        case global(ExplorerGlobalFilter)
        case settings
        case smb
    }

    let id = UUID()
    let kind: Kind
}

// MARK: - Formas e íconos propios

/// La "N" del logo, dibujada como trazo.
struct NikaidoNMark: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(
                x: rect.minX + rect.width * x / 24,
                y: rect.minY + rect.height * y / 24
            )
        }

        var path = Path()
        path.move(to: point(7, 18))
        path.addLine(to: point(7, 6))
        path.addLine(to: point(17, 18))
        path.addLine(to: point(17, 6))
        return path
    }
}

private struct NikaidoSmileCurve: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.28, y: rect.minY + rect.height * 0.60))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + rect.width * 0.72, y: rect.minY + rect.height * 0.60),
            control: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.90)
        )
        return path
    }
}

/// Carita feliz dibujada (no es un emoji).
struct NikaidoSmileIcon: View {
    var color: Color = .primary

    var body: some View {
        ZStack {
            Circle()
                .stroke(color, lineWidth: 1.9)

            NikaidoSmileCurve()
                .stroke(color, style: StrokeStyle(lineWidth: 1.9, lineCap: .round))

            Circle()
                .fill(color)
                .frame(width: 2.8, height: 2.8)
                .offset(x: -3.2, y: -2.4)

            Circle()
                .fill(color)
                .frame(width: 2.8, height: 2.8)
                .offset(x: 3.2, y: -2.4)
        }
        .frame(width: 22, height: 22)
    }
}

extension Color {
    func nikaidoDarkened(_ factor: CGFloat) -> Color {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha)

        return Color(
            red: Double(red * factor),
            green: Double(green * factor),
            blue: Double(blue * factor)
        )
    }
}

// MARK: - Inicio

enum HomeTourSource: String, Identifiable {
    case iCloud
    case iPhone

    var id: String { rawValue }

    var title: String {
        switch self {
        case .iCloud: return "Añade tus carpetas de iCloud"
        case .iPhone: return "Añade carpetas de este iPhone"
        }
    }

    var intro: String {
        switch self {
        case .iCloud:
            return "BloomExplorer solo puede abrir las carpetas que tú elijas. Te guiamos en tres pasos."
        case .iPhone:
            return "Solo se pueden añadir carpetas que tú elijas en Archivos. Las del sistema y las de otras apps no están permitidas."
        }
    }

    var steps: [String] {
        switch self {
        case .iCloud:
            return [
                "Abrimos Archivos en iCloud Drive",
                "Eliges una carpeta, o creas una nueva",
                "Tocas Abrir y aparece en el inicio"
            ]
        case .iPhone:
            return [
                "Abrimos Archivos en En mi iPhone",
                "Eliges una carpeta que hayas creado",
                "Tocas Abrir y aparece con una manzana"
            ]
        }
    }

    var symbol: String {
        switch self {
        case .iCloud: return "icloud"
        case .iPhone: return "applelogo"
        }
    }

    var gradient: [Color] {
        switch self {
        case .iCloud:
            return [Color(red: 0.30, green: 0.61, blue: 1.0), Color(red: 0.16, green: 0.37, blue: 0.82)]
        case .iPhone:
            return [Color(red: 0.62, green: 0.52, blue: 0.93), Color(red: 0.38, green: 0.47, blue: 0.76)]
        }
    }

    var pickerPlace: String {
        switch self {
        case .iCloud: return "iCloud Drive"
        case .iPhone: return "En mi iPhone"
        }
    }
}

private struct HomeCategory: Identifiable {
    let filter: ExplorerGlobalFilter
    let symbol: String
    let title: String
    let color: Color
    let motion: HomeIconMotion
    let delay: Double
    var id: String { filter.rawValue }

    static let all: [HomeCategory] = [
        .init(filter: .music, symbol: "music.note", title: "Música", color: Color(red: 0.88, green: 0.36, blue: 0.94), motion: .music, delay: 0.2),
        .init(filter: .images, symbol: "photo.fill", title: "Imágenes", color: Color(red: 0.31, green: 0.82, blue: 0.77), motion: .photo, delay: 1.0),
        .init(filter: .videos, symbol: "film.fill", title: "Videos", color: Color(red: 1, green: 0.64, blue: 0.30), motion: .film, delay: 1.5),
        .init(filter: .documents, symbol: "doc.text.fill", title: "Documentos", color: Color(red: 0.35, green: 0.82, blue: 0.88), motion: .hop, delay: 2),
        .init(filter: .packages, symbol: "shippingbox.fill", title: "Paquetes", color: Color(red: 0.55, green: 0.55, blue: 1), motion: .box, delay: 0.8),
        .init(filter: .other, symbol: "doc.fill", title: "Otros", color: Color(red: 0.30, green: 0.61, blue: 1), motion: .cloud, delay: 1.2)
    ]
}

private let bloomHomeAccent = Color(red: 116.0 / 255, green: 249.0 / 255, blue: 76.0 / 255)
// Keep the original dark appearance and use the effective app theme for light mode.
private enum BloomHomePalette {
    static func accent(_ scheme: ColorScheme) -> Color {
        scheme == .light ? Color(red: 0.16, green: 0.43, blue: 0.11) : bloomHomeAccent
    }

    static func secondary(_ scheme: ColorScheme) -> Color {
        scheme == .light ? Color(red: 0.32, green: 0.35, blue: 0.38) : Color(red: 0.63, green: 0.63, blue: 0.66)
    }
}

struct HomeView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var locations: SecurityScopedFolderStore
    let onOpenExplorer: (ExplorerLaunchRequest.Kind) -> Void
    let onOpenVault: () -> Void
    var categorySheetPresented = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.scenePhase) private var scenePhase
    @State private var homeVisible = false
    @State private var showSettingsHint = false
    @State private var showHomeContent = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var thermalState = ProcessInfo.processInfo.thermalState
    @State private var tourSource: HomeTourSource?
    @State private var showAllFolders = false
    @StateObject private var savedFavorites = ExplorerFavoritesStore()
    @State private var recentFolders: [NikaidoRecentFolder] = []

    private var motionEnabled: Bool {
        homeVisible && !reduceMotion && scenePhase == .active && !lowPower &&
        thermalState != .serious && thermalState != .critical &&
        tourSource == nil && !showAllFolders && !categorySheetPresented
    }

    var body: some View {
        ZStack {
            background
            ScrollView {
                VStack(spacing: 10) {
                    header
                    storageSection.nikaidoHomeEntrance(showHomeContent, enabled: motionEnabled, delay: 0.00)
                    vaultBar.nikaidoHomeEntrance(showHomeContent, enabled: motionEnabled, delay: 0.07)
                    quickAccessSection.nikaidoHomeEntrance(showHomeContent, enabled: motionEnabled, delay: 0.13)
                    categoriesSection.nikaidoHomeEntrance(showHomeContent, enabled: motionEnabled, delay: 0.18)
                }
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 20)
                .padding(.top, 22)
                .padding(.bottom, 24)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $tourSource) { source in
            HomeFolderTourView(source: source, locations: locations)
        }
        .sheet(isPresented: $showAllFolders) {
            HomeAllFoldersView(locations: locations) { kind in
                showAllFolders = false
                onOpenExplorer(kind)
            }
        }
        .onAppear {
            recentFolders = NikaidoRecents.all
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            thermalState = ProcessInfo.processInfo.thermalState
            homeVisible = true
            showSettingsHint = true
            showHomeContent = false
            DispatchQueue.main.async { if homeVisible { showHomeContent = true } }
        }
        .onDisappear {
            homeVisible = false
            showSettingsHint = false
            showHomeContent = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            thermalState = ProcessInfo.processInfo.thermalState
        }
    }

    // MARK: Fondo compartido con las categorías
    private var background: some View {
        BloomHomeBackdrop()
    }

    // MARK: Encabezado
    private var header: some View {
        HStack(spacing: 12) {
            Button {
                showSettingsHint = false
                onOpenExplorer(.settings)
            } label: {
                BloomHomeMascot(enabled: motionEnabled)
                    .frame(width: 68, height: 68)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Abrir ajustes")
            .accessibilityHint("Toca a Bloom para abrir ajustes")
            .overlay(alignment: .topLeading) {
                if showSettingsHint {
                    Text("¡Hazme click!")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(BloomHomePalette.accent(colorScheme))
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(colorScheme == .light ? Color.white : Color(red: 0.11, green: 0.11, blue: 0.12), in: Capsule())
                        .fixedSize()
                        .offset(x: 29, y: -18)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .zIndex(1)
            VStack(alignment: .leading, spacing: 3) {
                Text("BloomExplorer")
                    .font(.system(size: 28, weight: .bold)).lineLimit(1).minimumScaleFactor(0.72)
                Text("EXPLORADOR DE ARCHIVOS")
                    .font(.system(size: 11, weight: .medium)).tracking(1.8)
                    .foregroundStyle(BloomHomePalette.secondary(colorScheme))
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 60)
    }

    // MARK: Almacenamiento
    private var storageSection: some View {
        VStack(spacing: 10) {
            sectionHeading("ALMACENAMIENTO")
            HStack(spacing: 10) {
                HomeStorageCard(title: "iCloud", subtitle: "Añadir carpetas", symbol: "icloud.fill",
                    tint: Color(red: 0.39, green: 0.63, blue: 1), motion: .cloud, enabled: motionEnabled, delay: 0) {
                    tourSource = .iCloud
                }
                HomeStorageCard(title: "Almacenamiento", subtitle: "Añadir carpetas", symbol: "iphone",
                    tint: Color(red: 0.66, green: 0.61, blue: 0.94), motion: .shake, enabled: motionEnabled, delay: 0.8) {
                    tourSource = .iPhone
                }
            }
            filesCard
        }
    }

    private var filesCard: some View {
        Button { onOpenExplorer(.files) } label: {
            HStack(spacing: 14) {
                HomeAnimatedIcon(symbol: "folder.fill", tint: bloomHomeAccent, size: 26,
                    motion: .hop, enabled: motionEnabled, delay: 0.4)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Takopi Files").font(.system(size: 16, weight: .semibold))
                    Text("Tus carpetas y archivos").font(.system(size: 12)).foregroundStyle(BloomHomePalette.secondary(colorScheme))
                }
                Spacer(minLength: 4)
                chevron
            }
            .padding(.horizontal, 16).frame(minHeight: 64)
            .background(HomeTintedCardSurface())
            .foregroundStyle(Color.primary)
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(NikaidoPressCardStyle())
        // No separate “Todas” button on the new layout, but the existing
        // all-folders sheet remains accessible here and by VoiceOver.
        .contextMenu { Button("Todas mis carpetas") { showAllFolders = true } }
        .accessibilityAction(named: Text("Todas mis carpetas")) { showAllFolders = true }
    }

    // MARK: Vault
    private var vaultBar: some View {
        Button { onOpenVault() } label: {
            HStack(spacing: 14) {
                BloomVaultLock(enabled: motionEnabled)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Takopi Vault").font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    Text("Cifrado y privado").font(.system(size: 12)).foregroundStyle(colorScheme == .light ? BloomHomePalette.accent(colorScheme) : Color(red: 0.71, green: 0.96, blue: 0.64))
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(BloomHomePalette.accent(colorScheme))
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 16)
            .frame(minHeight: 66)
            .background(BloomVaultSurface(enabled: motionEnabled))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(NikaidoPressCardStyle())
        .accessibilityLabel("Abrir Takopi Vault, bóveda cifrada privada")
    }

    // MARK: Acceso rápido
    private var quickAccessSection: some View {
        VStack(spacing: 8) {
            HStack {
                sectionTitle("ACCESO RÁPIDO")
                Spacer()
                Button("SMB") { onOpenExplorer(.smb) }
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(BloomHomePalette.accent(colorScheme))
                    .padding(.leading, 12).frame(minHeight: 44)
                    .accessibilityLabel("Conectar a servidor SMB")
            }
            Button {
                if let location = locations.locations.first(where: { $0.kind == .local }) {
                    onOpenExplorer(.location(location.id))
                } else { onOpenExplorer(.files) }
            } label: {
                HomeQuickAccessRow(title: "Documents", enabled: motionEnabled)
            }
            .buttonStyle(NikaidoPressCardStyle())
            .contextMenu {
                let favorites = savedFavorites.favorites.compactMap { favorite in
                    savedFavorites.resolve(favorite, locations: locations.locations)
                }
                if !favorites.isEmpty {
                    Section("Favoritos") {
                        ForEach(Array(favorites.prefix(4).enumerated()), id: \.offset) { _, pair in
                            Button { onOpenExplorer(.folder(pair.0.id, pair.1)) } label: {
                                Label(pair.1.lastPathComponent, systemImage: "star.fill")
                            }
                        }
                    }
                }
                Section("Carpetas recientes") {
                    ForEach(recentFolders.prefix(4)) { item in
                        if let location = locations.locations.first(where: { $0.id == item.locationID }) {
                            let url = URL(fileURLWithPath: item.path)
                            if url.path == location.rootURL.standardizedFileURL.path || url.path.hasPrefix(location.rootURL.standardizedFileURL.path + "/") {
                                Button { onOpenExplorer(.folder(location.id, url)) } label: {
                                    Label(item.label, systemImage: "clock.fill")
                                }
                            }
                        }
                    }
                }
                Button("Todas mis carpetas") { showAllFolders = true }
            }
            .accessibilityHint("Mantén pulsado para favoritos, recientes y todas tus carpetas")
            .accessibilityAction(named: Text("Todas mis carpetas")) { showAllFolders = true }
        }
    }

    // MARK: Por tipo
    private var categoriesSection: some View {
        VStack(spacing: 8) {
            HStack {
                sectionTitle("POR TIPO")
                Spacer()
                Button("Todos los archivos") { onOpenExplorer(.global(.all)) }
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(BloomHomePalette.accent(colorScheme))
                    .frame(minHeight: 44).padding(.leading, 8)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(HomeCategory.all) { category in
                    Button { onOpenExplorer(.global(category.filter)) } label: {
                        VStack(spacing: 8) {
                            HomeAnimatedIcon(symbol: category.symbol, tint: category.color, size: 30,
                                motion: category.motion, enabled: motionEnabled, delay: category.delay)
                            Text(category.title).font(.system(size: 13, weight: .semibold))
                                .lineLimit(2).minimumScaleFactor(0.78)
                        }
                        .frame(maxWidth: .infinity).frame(minHeight: 88)
                        .foregroundStyle(Color.primary)
                        .background(HomeTintedCardSurface())
                        .contentShape(RoundedRectangle(cornerRadius: 20))
                    }
                    .buttonStyle(NikaidoPressCardStyle())
                }
            }
        }
    }
    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 13, weight: .semibold)).tracking(1).foregroundStyle(BloomHomePalette.secondary(colorScheme))
    }
    private func sectionHeading(_ title: String) -> some View {
        HStack { sectionTitle(title); Spacer() }.frame(minHeight: 30)
    }
    private var chevron: some View {
        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(BloomHomePalette.secondary(colorScheme))
    }
}

// MARK: - Tarjeta de almacenamiento (iCloud / local)
private struct HomeStorageCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let subtitle: String
    let symbol: String
    let tint: Color
    let motion: HomeIconMotion
    let enabled: Bool
    let delay: Double
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HomeAnimatedIcon(symbol: symbol, tint: tint, size: 28, motion: motion, enabled: enabled, delay: delay)
                Spacer(minLength: 4)
                Text(title).font(.system(size: 16, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.80)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(BloomHomePalette.secondary(colorScheme))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14).frame(minHeight: 104)
            .background(HomeTintedCardSurface())
            .foregroundStyle(Color.primary)
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(NikaidoPressCardStyle())
    }
}

// MARK: - Superficies de tarjetas sin bordes de color
private struct HomeTintedCardSurface: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var surface: Color {
        if colorScheme == .light {
            return reduceTransparency ? Color.white : Color.white.opacity(0.82)
        }
        return reduceTransparency ? Color(red: 0.12, green: 0.12, blue: 0.13) : Color.white.opacity(0.07)
    }

    var body: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(surface)
    }
}
private struct HomeQuickAccessRow: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let enabled: Bool
    var body: some View {
        HStack(spacing: 14) {
            HomeAnimatedIcon(symbol: "clock.fill", tint: Color(red: 0.42, green: 0.83, blue: 1), size: 26,
                motion: .clock, enabled: enabled, delay: 1.0)
            Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.primary).lineLimit(1)
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(BloomHomePalette.secondary(colorScheme))
        }
        .padding(.horizontal, 16).frame(minHeight: 52)
        .background(HomeTintedCardSurface())
        .contentShape(RoundedRectangle(cornerRadius: 20))
    }
}

// MARK: - Luz suave, contenida dentro de la tarjeta
private struct BloomVaultSurface: View {
    @Environment(\.colorScheme) private var colorScheme
    let enabled: Bool
    @State private var angle = 0.0
    @State private var shine: CGFloat = -1
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let vaultColors: [Color] = colorScheme == .light
            ? [Color(red: 0.78, green: 0.95, blue: 0.74), Color(red: 0.94, green: 0.99, blue: 0.93)]
            : [Color(red: 0.12, green: 0.42, blue: 0.13), Color(red: 0.027, green: 0.086, blue: 0.04)]
        shape.fill(RadialGradient(colors: vaultColors,
            center: UnitPoint(x: 0.12, y: 0.5), startRadius: 0, endRadius: 240))
            .overlay {
                shape.strokeBorder(AngularGradient(colors: [bloomHomeAccent, Color(red: 0.12, green: 0.84, blue: 0.76), Color(red: 0.55, green: 0.49, blue: 1), bloomHomeAccent], center: .center, angle: .degrees(angle)), lineWidth: 1.5)
            }
            .overlay {
                if enabled {
                    GeometryReader { proxy in
                        LinearGradient(colors: [.clear, .white.opacity(0.20), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 54, height: proxy.size.height * 1.5)
                            .rotationEffect(.degrees(18))
                            .offset(x: shine * (proxy.size.width + 80), y: -proxy.size.height / 4)
                    }.clipShape(shape)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: enabled) {
                withoutMotion { angle = 0 }
                guard enabled else { return }
                while !Task.isCancelled {
                    withAnimation(.linear(duration: 4)) { angle = 360 }
                    guard await homeWait(4) else { return }
                    withoutMotion { angle = 0 }
                    guard await homeWait(1.2) else { return }
                }
            }
            .task(id: enabled) {
                withoutMotion { shine = -1 }
                guard enabled, await homeWait(2.1) else { return }
                while !Task.isCancelled {
                    withAnimation(.easeInOut(duration: 0.9)) { shine = 1 }
                    guard await homeWait(0.9) else { return }
                    withoutMotion { shine = -1 }
                    guard await homeWait(2.6) else { return }
                }
            }
    }
}
private struct BloomVaultLock: View {
    let enabled: Bool
    @State private var halo = false
    var body: some View {
        ZStack {
            if enabled {
                Circle().stroke(bloomHomeAccent.opacity(halo ? 0 : 0.55), lineWidth: 2)
                    .frame(width: 40, height: 40).scaleEffect(halo ? 1.32 : 1)
            }
            Circle().fill(bloomHomeAccent).frame(width: 40, height: 40)
            Image(systemName: "lock.fill").font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Color(red: 0.02, green: 0.18, blue: 0.05))
        }.frame(width: 42, height: 42).accessibilityHidden(true)
        .task(id: enabled) {
            withoutMotion { halo = false }
            guard enabled else { return }
            while !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.85)) { halo = true }
                guard await homeWait(0.85) else { return }
                withoutMotion { halo = false }
                guard await homeWait(1.35) else { return }
            }
        }
    }
}

// MARK: - Animaciones discretas con pausa, sin TimelineView continuo
@MainActor private func withoutMotion(_ body: () -> Void) {
    var transaction = Transaction(animation: nil); transaction.disablesAnimations = true
    withTransaction(transaction, body)
}
private func homeWait(_ seconds: Double) async -> Bool {
    do { try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000)); return !Task.isCancelled }
    catch { return false }
}
private struct HomePose {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var rotation: Double = 0
    var scale: CGFloat = 1
}
private enum HomeIconMotion {
    case cloud, shake, hop, clock, music, photo, film, box
    var period: Double {
        switch self { case .cloud: return 3.6; case .shake: return 5; case .hop: return 4.5
        case .clock: return 7; case .music: return 3; case .photo: return 4; case .film: return 6; case .box: return 5 }
    }
    var steps: [(Double, HomePose)] {
        switch self {
        case .cloud: return [(0.65, HomePose(x: 1.5, y: -3)), (0.65, HomePose())]
        case .shake: return [(0.12, HomePose(rotation: -11)), (0.12, HomePose(rotation: 11)), (0.12, HomePose(rotation: -8)), (0.12, HomePose())]
        case .hop, .box: return [(0.18, HomePose(y: -5)), (0.17, HomePose()), (0.13, HomePose(y: -2)), (0.14, HomePose())]
        case .clock: return [(0.85, HomePose(rotation: 360))]
        case .music: return [(0.32, HomePose(rotation: -7)), (0.36, HomePose(y: -2, rotation: 7)), (0.3, HomePose())]
        case .photo: return [(0.23, HomePose(scale: 1.15)), (0.28, HomePose())]
        case .film: return [(0.22, HomePose(rotation: -8)), (0.24, HomePose(rotation: 6)), (0.24, HomePose())]
        }
    }
}
private struct HomeAnimatedIcon: View {
    @Environment(\.colorScheme) private var colorScheme
    let symbol: String
    let tint: Color
    let size: CGFloat
    let motion: HomeIconMotion
    let enabled: Bool
    let delay: Double
    @State private var pose = HomePose()
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size, weight: .semibold)).foregroundStyle(colorScheme == .light ? tint.nikaidoDarkened(0.72) : tint)
            .frame(width: size + 2, height: size + 4)
            .rotationEffect(.degrees(pose.rotation))
            .scaleEffect(pose.scale).offset(x: pose.x, y: pose.y)
            .accessibilityHidden(true)
            .task(id: enabled) {
                withoutMotion { pose = HomePose() }
                guard enabled, await homeWait(delay + 0.5) else { return }
                while !Task.isCancelled {
                    for (duration, target) in motion.steps {
                        withAnimation(.easeInOut(duration: duration)) { pose = target }
                        guard await homeWait(duration) else { return }
                    }
                    withoutMotion { pose = HomePose() }
                    let active = motion.steps.reduce(0.0) { $0 + $1.0 }
                    guard await homeWait(max(0.4, motion.period - active)) else { return }
                }
            }
    }
}

private struct BloomHomeMascot: View {
    let enabled: Bool
    @State private var helmet = HomePose()
    @State private var tool = HomePose()
    @State private var blink: CGFloat = 1
    var body: some View {
        ZStack {
            layer("BloomMascotBody")
            layer("BloomMascotEyes")
                .scaleEffect(x: 1, y: blink, anchor: UnitPoint(x: 0.401, y: 0.578))
                .task(id: enabled) {
                    withoutMotion { blink = 1 }
                    guard enabled else { return }
                    while await homeWait(4.3) {
                        withAnimation(.easeInOut(duration: 0.09)) { blink = 0.10 }
                        guard await homeWait(0.09) else { return }
                        withAnimation(.easeInOut(duration: 0.11)) { blink = 1 }
                        guard await homeWait(0.11) else { return }
                    }
                }
            layer("BloomMascotHelmet")
                .rotationEffect(.degrees(helmet.rotation), anchor: UnitPoint(x: 0.49, y: 0.33)).offset(y: helmet.y)
                .task(id: enabled) {
                    withoutMotion { helmet = HomePose() }
                    guard enabled else { return }
                    while await homeWait(5.25) {
                        withAnimation(.easeOut(duration: 0.25)) { helmet = HomePose(y: -4.0, rotation: -7) }
                        guard await homeWait(0.25) else { return }
                        withAnimation(.easeInOut(duration: 0.25)) { helmet = HomePose(y: 0.5, rotation: 3) }
                        guard await homeWait(0.25) else { return }
                        withAnimation(.easeOut(duration: 0.25)) { helmet = HomePose() }
                        guard await homeWait(0.25) else { return }
                    }
                }
            // The wrench and green gripping hand are one transparent layer.
            layer("BloomMascotTool")
                .rotationEffect(.degrees(tool.rotation), anchor: UnitPoint(x: 0.713, y: 0.738))
                .task(id: enabled) {
                    withoutMotion { tool = HomePose() }
                    guard enabled, await homeWait(1) else { return }
                    while await homeWait(4.25) {
                        for rotation in [-18.0, 10.0, -12.0, 0.0] {
                            withAnimation(.easeInOut(duration: 0.1875)) { tool = HomePose(rotation: rotation) }
                            guard await homeWait(0.1875) else { return }
                        }
                    }
                }
        }
        .accessibilityHidden(true)
    }
    private func layer(_ name: String) -> some View {
        Image(name).resizable().interpolation(.high).scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Recorrido para añadir carpetas

struct HomeFolderTourView: View {
    let source: HomeTourSource
    @ObservedObject var locations: SecurityScopedFolderStore

    @Environment(\.dismiss) private var dismiss
    @Environment(\.nikaidoAccent) private var nikaidoAccent
    @Environment(\.nikaidoFolderColor) private var folderColor

    @State private var step = 0
    @State private var showPicker = false
    @State private var noticeText: String?

    var body: some View {
        VStack(spacing: 22) {
            topBar

            Group {
                switch step {
                case 0:
                    introStep
                case 1:
                    pickStep
                default:
                    doneStep
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .transition(.opacity)

            Spacer(minLength: 0)

            buttons
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 24)
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .sheet(isPresented: $showPicker) {
            ExplorerFolderPicker { url in
                handlePicked(url)
            }
        }
        .alert(
            "Carpetas",
            isPresented: Binding(
                get: { noticeText != nil },
                set: { if !$0 { noticeText = nil } }
            )
        ) {
            Button("Entendido", role: .cancel) {
                noticeText = nil
            }
        } message: {
            Text(noticeText ?? "")
        }
    }

    // MARK: Piezas

    private var topBar: some View {
        HStack {
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { index in
                    Capsule()
                        .fill(index == step ? nikaidoAccent : Color.primary.opacity(0.18))
                        .frame(width: index == step ? 28 : 6, height: 6)
                }
            }

            Spacer()

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.primary.opacity(0.10)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cerrar")
        }
    }

    private var heroTile: some View {
        Image(systemName: source.symbol)
            .font(.system(size: 52, weight: .light))
            .foregroundStyle(.white)
            .frame(width: 108, height: 108)
            .background(
                RoundedRectangle(cornerRadius: 32, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: source.gradient,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
    }

    private func numberedStep(_ number: Int, _ text: String) -> some View {
        HStack(spacing: 14) {
            Text("\(number)")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(nikaidoAccent)
                .frame(width: 30, height: 30)
                .background(Circle().fill(nikaidoAccent.opacity(0.18)))

            Text(text)
                .font(.body)

            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
    }

    private var introStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            heroTile

            Text(source.title)
                .font(.system(size: 30, weight: .bold))
                .tracking(-0.6)

            Text(source.intro)
                .font(.body)
                .foregroundStyle(.secondary)

            VStack(spacing: 0) {
                ForEach(Array(source.steps.enumerated()), id: \.offset) { index, text in
                    numberedStep(index + 1, text)

                    if index < source.steps.count - 1 {
                        Divider()
                    }
                }
            }
            .padding(.horizontal, 16)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemBackground))
            )
        }
    }

    private var pickStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Elige una carpeta")
                .font(.system(size: 30, weight: .bold))
                .tracking(-0.6)

            Text("Así se verá en Archivos. Toca la carpeta y luego Abrir.")
                .font(.body)
                .foregroundStyle(.secondary)

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: source.symbol)
                        .foregroundStyle(source.gradient[0])

                    Text(source.pickerPlace)
                        .font(.system(size: 16, weight: .semibold))

                    Spacer()

                    Text("Ejemplo")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.primary.opacity(0.25), lineWidth: 1)
                        )
                }
                .padding(14)

                Divider()

                mockFolderRow("Mis proyectos", selected: true)
                Divider()
                mockFolderRow("Respaldos", selected: false)
                Divider()
                mockFolderRow("Videos", selected: false)
                Divider()

                HStack {
                    Text("Cancelar")
                        .foregroundStyle(.secondary)

                    Spacer()

                    Text("Abrir")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 26)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(nikaidoAccent)
                        )
                }
                .padding(14)
            }
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemBackground))
            )
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.orange)

                Text("Usa una carpeta que hayas creado tú. iOS no permite añadir las del sistema ni las de otras apps.")
                    .font(.subheadline)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemBackground))
            )
        }
    }

    private func mockFolderRow(_ name: String, selected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: selected ? "folder.fill" : "folder")
                .font(.system(size: 22))
                .foregroundStyle(selected ? nikaidoAccent : Color.secondary)

            Text(name)
                .font(.system(size: 16, weight: selected ? .semibold : .regular))

            Spacer()

            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(nikaidoAccent)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(selected ? nikaidoAccent.opacity(0.16) : Color.clear)
    }

    private var doneStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "checkmark")
                .font(.system(size: 44, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 96, height: 96)
                .background(
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .fill(nikaidoAccent)
                )

            Text("Carpeta añadida")
                .font(.system(size: 30, weight: .bold))
                .tracking(-0.6)

            Text("Ya aparece en el inicio. Una nube marca las de iCloud y una manzana las de este iPhone.")
                .font(.body)
                .foregroundStyle(.secondary)

            let added = locations.locations.filter { $0.kind == .authorized }

            VStack(spacing: 0) {
                ForEach(Array(added.enumerated()), id: \.element.id) { index, location in
                    HStack(spacing: 14) {
                        ExplorerLocationBadgeIcon(
                            source: location.source,
                            folderColor: folderColor,
                            size: 30
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(location.name)
                                .font(.system(size: 17, weight: .semibold))

                            Text(location.source.title)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)

                    if index < added.count - 1 {
                        Divider()
                            .padding(.leading, 76)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemBackground))
            )
        }
    }

    private var buttons: some View {
        VStack(spacing: 8) {
            Button {
                primaryAction()
            } label: {
                Text(primaryTitle)
            }
            .buttonStyle(NikaidoPrimaryButtonStyle())
            .padding(.horizontal, -28)

            Button {
                secondaryAction()
            } label: {
                Text(secondaryTitle)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
            }
            .buttonStyle(.plain)
        }
    }

    private var primaryTitle: String {
        switch step {
        case 0: return "Empezar"
        case 1: return "Elegir carpeta"
        default: return "Listo"
        }
    }

    private var secondaryTitle: String {
        switch step {
        case 0: return "Ahora no"
        case 1: return "Atrás"
        default: return "Añadir otra carpeta"
        }
    }

    private func go(to newStep: Int) {
        withAnimation(.easeInOut(duration: 0.25)) {
            step = newStep
        }
    }

    private func primaryAction() {
        switch step {
        case 0: go(to: 1)
        case 1: showPicker = true
        default: dismiss()
        }
    }

    private func secondaryAction() {
        switch step {
        case 0: dismiss()
        case 1: go(to: 0)
        default: go(to: 1)
        }
    }

    private func handlePicked(_ url: URL) {
        if locations.addAuthorizedFolder(url) != nil {
            go(to: 2)

            if let notice = locations.lastError {
                noticeText = notice
            }
        } else {
            noticeText = locations.lastError ?? "No se pudo añadir la carpeta."
        }
    }
}

// MARK: - Todas mis carpetas

struct HomeAllFoldersView: View {
    @ObservedObject var locations: SecurityScopedFolderStore
    let onOpen: (ExplorerLaunchRequest.Kind) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.nikaidoAccent) private var nikaidoAccent
    @Environment(\.nikaidoFolderColor) private var folderColor

    private enum Chip: String, CaseIterable, Identifiable {
        case all
        case iCloud
        case iPhone
        case nikaview

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "Todas"
            case .iCloud: return "iCloud"
            case .iPhone: return "iPhone"
            case .nikaview: return "Takopi"
            }
        }
    }

    private struct Entry: Identifiable {
        let id: String
        let name: String
        let source: ExplorerStorageSource
        let request: ExplorerLaunchRequest.Kind
    }

    @State private var chip: Chip = .all
    @State private var localFolders: [URL] = []

    private var entries: [Entry] {
        var result: [Entry] = []

        if let local = locations.localLocation {
            for url in localFolders {
                result.append(
                    Entry(
                        id: url.path,
                        name: url.lastPathComponent,
                        source: .app,
                        request: .folder(local.id, url)
                    )
                )
            }
        }

        for location in locations.locations where location.kind == .authorized {
            result.append(
                Entry(
                    id: location.id.uuidString,
                    name: location.name,
                    source: location.source,
                    request: .location(location.id)
                )
            )
        }

        return result.filter { entry in
            switch chip {
            case .all: return true
            case .iCloud: return entry.source == .iCloud
            case .iPhone: return entry.source == .iPhone
            case .nikaview: return entry.source == .app
            }
        }
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Chip.allCases) { option in
                            Button {
                                chip = option
                            } label: {
                                Text(option.title)
                                    .font(.system(size: 15, weight: chip == option ? .bold : .semibold))
                                    .foregroundStyle(chip == option ? Color.white : Color.primary)
                                    .padding(.horizontal, 16)
                                    .frame(height: 36)
                                    .background(
                                        Capsule().fill(
                                            chip == option
                                            ? nikaidoAccent
                                            : Color.primary.opacity(0.10)
                                        )
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                }

                let shown = entries

                if shown.isEmpty {
                    Spacer()

                    NikaidoEmptyState(
                        systemName: "folder",
                        title: "Aquí no hay carpetas",
                        message: "Añade carpetas de iCloud o de este iPhone desde el inicio."
                    )

                    Spacer()
                } else {
                    List {
                        ForEach(shown) { entry in
                            Button {
                                onOpen(entry.request)
                            } label: {
                                HStack(spacing: 14) {
                                    ExplorerLocationBadgeIcon(
                                        source: entry.source,
                                        folderColor: folderColor,
                                        size: 30
                                    )

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.name)
                                            .font(.system(size: 17, weight: .semibold))

                                        Text(entry.source.title)
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Todas mis carpetas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") {
                        dismiss()
                    }
                }
            }
            .task {
                await loadLocalFolders()
            }
        }
    }

    private func loadLocalFolders() async {
        guard let root = locations.localLocation?.rootURL else { return }

        localFolders = await Task.detached(priority: .utility) { () -> [URL] in
            let children = (try? FileManager.default.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []

            return children
                .filter { url in
                    (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                }
                .sorted {
                    $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending
                }
        }.value
    }
}


// Las secciones llegan en secuencia sin retener vistas privadas en pantalla.
private struct NikaidoHomeEntrance: ViewModifier {
    let visible: Bool
    let enabled: Bool
    let delay: Double

    func body(content: Content) -> some View {
        content
            .opacity(!enabled || visible ? 1 : 0)
            .offset(y: !enabled || visible ? 0 : 12)
            .animation(
                enabled ? .easeOut(duration: 0.36).delay(delay) : nil,
                value: visible
            )
    }
}

private extension View {
    func nikaidoHomeEntrance(
        _ visible: Bool,
        enabled: Bool,
        delay: Double
    ) -> some View {
        modifier(NikaidoHomeEntrance(visible: visible, enabled: enabled, delay: delay))
    }
}

/// The same static green/blue backdrop used by Home and its category glass.
struct BloomHomeBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var baseOpacity: Double = 1

    var body: some View {
        ZStack {
            (colorScheme == .light ? Color(red: 0.945, green: 0.96, blue: 0.955) : Color.black)
                .opacity(reduceTransparency ? 1 : baseOpacity)
            if !reduceTransparency {
                RadialGradient(colors: [colorScheme == .light ? Color(red: 0.79, green: 0.94, blue: 0.80) : Color(red: 15.0/255, green: 42.0/255, blue: 23.0/255), .clear],
                    center: UnitPoint(x: 0, y: 0.30), startRadius: 0, endRadius: 270)
                RadialGradient(colors: [colorScheme == .light ? Color(red: 0.83, green: 0.88, blue: 0.99) : Color(red: 14.0/255, green: 18.0/255, blue: 48.0/255), .clear],
                    center: UnitPoint(x: 1, y: 0.75), startRadius: 0, endRadius: 290)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
