import Foundation
import Combine
import SwiftUI

@MainActor
final class ExplorerTrashManager: ObservableObject {
    static let shared = ExplorerTrashManager()
    weak var locations: SecurityScopedFolderStore?
    let failures = PassthroughSubject<String, Never>()
    private var busy = false
    private var unreadable = false

    struct Entry: Identifiable, Codable, Hashable, Sendable {
        let id: UUID
        let rootPath: String
        let originalRelativePath: String
        let trashRelativePath: String
        let deletedAt: Date
        let displayName: String
    }

    @Published private(set) var entries: [Entry] = []

    private let metadataURL: URL

    #if DEBUG
    private var testRoot: URL?

    init(testRoot: URL, index: URL) {
        self.testRoot = testRoot
        metadataURL = index
        load()
    }
    #endif

    init() {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent("NikaidoExplorer", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        metadataURL = directory.appendingPathComponent("trash-index.json")
        load()
    }

    var canUndo: Bool { !entries.isEmpty }

    private func root(for path: String) throws -> URL {
        guard path.hasPrefix("/") else { throw ExplorerOperationError.outsideAuthorizedRoot }
        let storedPath = URL(fileURLWithPath: path, isDirectory: true)
        #if DEBUG
        if let testRoot, ExplorerFileEngine.sameLiteralPath(testRoot, storedPath) { return testRoot }
        #endif
        guard let root = locations?.locations.first(where: {
            ExplorerFileEngine.sameLiteralPath($0.rootURL, storedPath)
        })?.rootURL else {
            throw ExplorerOperationError.operationFailed(
                "Vuelve a seleccionar la carpeta autorizada que contiene la papelera en Archivos."
            )
        }
        return root
    }

    private func begin() throws {
        guard !unreadable else {
            throw ExplorerOperationError.operationFailed("No se pudo leer el índice de la papelera. Se conserva sin cambios.")
        }
        guard !busy else {
            throw ExplorerOperationError.operationFailed("La papelera está ocupada. Inténtalo de nuevo.")
        }
        busy = true
    }

    private func persist(_ next: [Entry], publish: Bool = true) async throws {
        let url = metadataURL
        try await Task.detached(priority: .utility) {
            try JSONEncoder().encode(next).write(to: url, options: .atomic)
        }.value
        if publish { entries = next }
    }

    func moveToTrash(_ items: [ExplorerFileItem], root: URL, meter: ExplorerMeter) async throws {
        try begin()
        defer { busy = false }
        let base = try self.root(for: root.standardizedFileURL.path)
        var committed = entries
        defer { entries = committed }
        for item in items {
            try meter.check()
            // Compare only the literal hierarchy, allowing the known /var
            // alias. ResourceValues.name can be a display name, not the
            // filesystem leaf. Never use the display name as a path.
            let relative: [String]
            do {
                relative = try ExplorerFileEngine.literalRelativeComponents(item.url, root: base)
                try ExplorerFileEngine.checkedPath(item.url, root: base)
            } catch ExplorerOperationError.outsideAuthorizedRoot {
                throw ExplorerOperationError.operationFailed(
                    "No se pudo verificar que el archivo esté dentro de la carpeta autorizada (T01)."
                )
            }
            guard let leaf = relative.last,
                  leaf == item.url.lastPathComponent,
                  relative.first?.lowercased() != ".nikaidotrash",
                  relative.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  !leaf.contains("/") else {
                throw ExplorerOperationError.operationFailed("La ruta relativa del archivo no es válida (T04).")
            }
            let id = UUID()
            let entry = Entry(
                id: id, rootPath: base.standardizedFileURL.path,
                originalRelativePath: relative.joined(separator: "/"),
                trashRelativePath: ".NikaidoTrash/\(id.uuidString)/\(leaf)",
                deletedAt: Date(), displayName: leaf
            )
            // Write ahead so a crash or a full disk after a successful move
            // can never strand an unindexed file. Keep earlier successes.
            let next = [entry] + committed
            try await persist(next, publish: false)
            do {
                let saved = try await Self.relocate(entry, root: base, restoring: false)
                committed = next
                meter.processed(item.url.path + " → " + saved.path)
            } catch {
                try await persist(committed, publish: false)
                throw error
            }
        }
    }

    func undoLast(meter: ExplorerMeter) async throws {
        guard let entry = entries.first else { return }
        try await restore(entry, meter: meter)
    }

    func restore(_ entry: Entry, meter: ExplorerMeter) async throws {
        try begin()
        defer { busy = false }
        guard entries.contains(entry) else { throw CocoaError(.fileNoSuchFile) }
        let root = try root(for: entry.rootPath)
        let saved = try await Self.relocate(entry, root: root, restoring: true)
        meter.published(at: saved)
        meter.processed(saved.path)
        try await persist(entries.filter { $0.id != entry.id })
    }

    private nonisolated static func paths(_ entry: Entry, _ root: URL) throws -> (URL, URL) {
        let parts = entry.originalRelativePath.components(separatedBy: "/")
        guard parts.last == entry.displayName,
              parts.first?.lowercased() != ".nikaidotrash",
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              entry.trashRelativePath == ".NikaidoTrash/\(entry.id.uuidString)/\(entry.displayName)" else {
            throw ExplorerOperationError.outsideAuthorizedRoot
        }
        // Append each verified component separately, including the physical
        // leaf, so percent escapes/spaces and directory URLs remain unambiguous.
        let original = parts.reduce(root) { $0.appendingPathComponent($1) }
        let trash = root.appendingPathComponent(".NikaidoTrash", isDirectory: true)
            .appendingPathComponent(entry.id.uuidString, isDirectory: true)
            .appendingPathComponent(entry.displayName)
        do {
            try ExplorerFileEngine.checkedPath(trash, root: root)
        } catch ExplorerOperationError.outsideAuthorizedRoot {
            throw ExplorerOperationError.operationFailed("No se pudo validar la ruta de destino de la papelera (T05).")
        }
        return (original, trash)
    }

    private nonisolated static func relocate(_ entry: Entry, root: URL, restoring: Bool) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let (original, trash) = try Self.paths(entry, root)
            do {
                try ExplorerFileEngine.checkedPath(original, root: root)
            } catch ExplorerOperationError.outsideAuthorizedRoot {
                throw ExplorerOperationError.operationFailed("No se pudo validar la ruta original del archivo (T06).")
            }
            let source = restoring ? trash : original
            let target = restoring ? original : trash
            let parent = target.deletingLastPathComponent()
            let fm = FileManager.default

            // Only coordinate existing folders. Providers can reject a write
            // claim on the as-yet nonexistent destination file.
            if !fm.fileExists(atPath: parent.path) {
                try ExplorerFileEngine.coordinatedWrite(at: root) { granted in
                    guard ExplorerFileEngine.sameLiteralPath(granted, root) else {
                        throw ExplorerOperationError.operationFailed(
                            "El proveedor devolvió una raíz distinta para crear la papelera (T02)."
                        )
                    }
                    do {
                        try ExplorerFileEngine.checkedPath(parent, root: root)
                    } catch ExplorerOperationError.outsideAuthorizedRoot {
                        throw ExplorerOperationError.operationFailed("No se pudo validar la carpeta nueva de papelera (T07).")
                    }
                    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                }
            }
            let coordinator = NSFileCoordinator(filePresenter: nil)
            var failure: NSError?
            var result: Result<URL, Error>?
            coordinator.coordinate(
                writingItemAt: source, options: .forMoving,
                writingItemAt: parent, options: [], error: &failure
            ) { from, folder in
                result = Result {
                    guard ExplorerFileEngine.sameLiteralPath(from, source),
                          ExplorerFileEngine.sameLiteralPath(folder, parent) else {
                        throw ExplorerOperationError.operationFailed(
                            "El proveedor devolvió una ubicación distinta al mover el archivo (T03)."
                        )
                    }
                    do {
                        try ExplorerFileEngine.checkedPath(from, root: root)
                    } catch ExplorerOperationError.outsideAuthorizedRoot {
                        throw ExplorerOperationError.operationFailed("El origen del movimiento no pasó la validación (T08).")
                    }
                    let to = restoring
                        ? ExplorerFileEngine.uniqueDestination(for: target, in: folder)
                        : folder.appendingPathComponent(target.lastPathComponent)
                    do {
                        try ExplorerFileEngine.checkedPath(to, root: root)
                    } catch ExplorerOperationError.outsideAuthorizedRoot {
                        throw ExplorerOperationError.operationFailed("El destino del movimiento no pasó la validación (T09).")
                    }
                    try fm.moveItem(at: from, to: to)
                    coordinator.item(at: from, didMoveTo: to)
                    return to
                }
            }
            if let result { return try result.get() }
            if let failure { throw failure }
            throw CocoaError(.fileWriteNoPermission)
        }.value
    }

    func totalBytes() async -> Int64 {
        let current = entries.compactMap { entry in
            (try? root(for: entry.rootPath)).map { (entry, $0) }
        }
        return await Task.detached(priority: .utility) {
            var total: Int64 = 0
            for (entry, root) in current {
                guard let (_, file) = try? Self.paths(entry, root) else { continue }
                total += ExplorerStorageUsage.size(of: file)
            }
            return total
        }.value
    }

    func empty() async {
        do {
            try begin()
            defer { busy = false }
            for entry in entries {
                let base = try root(for: entry.rootPath)
                try await Task.detached(priority: .utility) {
                    let (_, source) = try Self.paths(entry, base)
                    try ExplorerFileEngine.coordinatedWrite(at: source, options: .forDeleting) { url in
                        guard ExplorerFileEngine.sameLiteralPath(url, source) else {
                            throw ExplorerOperationError.outsideAuthorizedRoot
                        }
                        try ExplorerFileEngine.checkedPath(url, root: base)
                        try FileManager.default.removeItem(at: url)
                    }
                }.value
                try await persist(entries.filter { $0.id != entry.id })
            }
        } catch {
            failures.send(ExplorerErrorText.message(for: error))
        }
    }

    private func load() {
        do {
            entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: metadataURL))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return
        } catch {
            unreadable = true
        }
    }
}

struct ExplorerTrashView: View {
    @ObservedObject var trash: ExplorerTrashManager
    let onRestore: (ExplorerTrashManager.Entry) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirmEmpty = false

    var body: some View {
        NavigationStack {
            List {
                if trash.entries.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "trash")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("Papelera vacía").font(.headline)
                        Text("Los archivos eliminados por BloomExplorer aparecerán aquí.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
                }
                ForEach(trash.entries) { entry in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(entry.displayName)
                            Text(entry.deletedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Restaurar") {
                            onRestore(entry)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Papelera")
            .confirmationDialog("¿Eliminar definitivamente lo que hay en la papelera?", isPresented: $confirmEmpty) {
                Button("Vaciar papelera", role: .destructive) { Task { await trash.empty() } }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Vaciar", role: .destructive) {
                        confirmEmpty = true
                    }
                    .disabled(trash.entries.isEmpty)
                }
            }
        }
    }
}
