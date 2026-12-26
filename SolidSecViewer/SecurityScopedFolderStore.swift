import Foundation
import Combine

private struct SavedExplorerLocation: Codable {
    let id: UUID
    let name: String
    let bookmarkData: Data
}

@MainActor
final class SecurityScopedFolderStore: ObservableObject {
    @Published private(set) var locations: [ExplorerStorageLocation] = []
    @Published var lastError: String?
    @Published private(set) var unavailable: [ExplorerUnavailableLocation] = []

    private let defaultsKey = "NikaidoExplorer.AuthorizedLocations.v1"
    private var scopedURLs: [UUID: URL] = [:]

    init() {
        installLocalLocation()
        restoreSavedLocations()
    }

    deinit {
        for url in scopedURLs.values {
            url.stopAccessingSecurityScopedResource()
        }
    }

    var localLocation: ExplorerStorageLocation? {
        locations.first(where: { $0.kind == .local })
    }

    @discardableResult
    func addAuthorizedFolder(_ url: URL) -> ExplorerStorageLocation? {
        lastError = nil

        // The picker returns a capability-bearing URL. Acquire its security
        // scope before canonicalization, probing resource values or bookmarking.
        // Keep the original URL for the lifetime of the acquired scope.
        var authorizedURL = url
        var startedScope = authorizedURL.startAccessingSecurityScopedResource()
        let originalScope = startedScope
        var retainedScope = false
        defer {
            if startedScope && !retainedScope {
                authorizedURL.stopAccessingSecurityScopedResource()
            }
        }

        // Use canonical paths only to compare identities, never as new grants.
        if let existing = locations.first(where: {
            isSameFolder($0.rootURL, authorizedURL)
        }) {
            return existing
        }
        if let local = localLocation,
           isDescendant(canonical(authorizedURL), of: canonical(local.rootURL))
        {
            return local
        }

        var probe = probeDirectoryAccessDetailed(authorizedURL)
        let originalProbe = probe.detail
        var bookmarkAttempt = "no requerido"

        // Some File Providers expose a valid selection via a resolved bookmark
        // even if the original URL did not open. Do not manufacture paths or
        // consider a successful scope alone proof that enumeration works.
        if !startedScope && !probe.ok {
            bookmarkAttempt = "no se pudo crear o resolver"
            if let data = try? makeBookmark(for: authorizedURL) {
                var stale = false
                if let candidate = try? URL(
                    resolvingBookmarkData: data,
                    options: [.withoutUI],
                    relativeTo: nil,
                    bookmarkDataIsStale: &stale
                ), !stale {
                    let candidateScope = candidate.startAccessingSecurityScopedResource()
                    let candidateProbe = probeDirectoryAccessDetailed(candidate)
                    bookmarkAttempt = "permiso = "
                        + (candidateScope ? "sí" : "no")
                        + "; lectura = " + candidateProbe.detail
                    if candidateProbe.ok {
                        authorizedURL = candidate
                        startedScope = candidateScope
                        probe = candidateProbe
                    } else if candidateScope {
                        candidate.stopAccessingSecurityScopedResource()
                    }
                }
            }
        }

        guard probe.ok else {
            lastError = "No se pudo leer la carpeta elegida en Archivos. "
                + "Comprueba el permiso de Archivos y carpetas en Ajustes "
                + "y vuelve a seleccionarla. iOS solo permite las ubicaciones "
                + "que autorices.\n\n"
                + "Diagnóstico: permiso URL original = "
                + (originalScope ? "sí" : "no")
                + "; lectura original = " + originalProbe
                + "; bookmark = " + bookmarkAttempt
                + "; lectura final = " + probe.detail
            return nil
        }

        let id = UUID()
        let name = authorizedURL.lastPathComponent.isEmpty
            ? "Ubicación autorizada"
            : authorizedURL.lastPathComponent

        if startedScope {
            scopedURLs[id] = authorizedURL
            retainedScope = true
        }

        var persistent = false

        do {
            let bookmark = try makeBookmark(for: authorizedURL)
            var saved = loadSavedRecords()

            saved.removeAll(where: {
                resolvedPath(for: $0) == authorizedURL.path
            })

            // Volver a autorizar una carpeta cuya referencia había caducado
            // reemplaza esa referencia en lugar de dejar un duplicado.
            let replacedIDs = Set(
                unavailable.filter { $0.name == name }.map(\.id)
            )

            if !replacedIDs.isEmpty {
                saved.removeAll(where: { replacedIDs.contains($0.id) })
                unavailable.removeAll(where: { replacedIDs.contains($0.id) })
            }

            saved.append(
                SavedExplorerLocation(
                    id: id,
                    name: name,
                    bookmarkData: bookmark
                )
            )
            persist(saved)
            persistent = true
        } catch {
            // The security scope remains valid for the current process. Make
            // that explicit instead of discarding a folder the user just chose.
            lastError = "La carpeta quedó autorizada para esta sesión, pero "
                + "iOS no permitió guardar el acceso para próximos inicios: "
                + ExplorerErrorText.message(for: error)
        }

        let location = ExplorerStorageLocation(
            id: id,
            name: name,
            rootURL: authorizedURL,
            kind: .authorized,
            isPersistentReference: persistent
        )
        locations.append(location)
        return location
    }

    /// Quita una referencia caducada de la lista y de los datos guardados.
    func removeUnavailable(_ item: ExplorerUnavailableLocation) {
        unavailable.removeAll(where: { $0.id == item.id })

        var saved = loadSavedRecords()
        saved.removeAll(where: { $0.id == item.id })
        persist(saved)
    }

    /// Vuelve a intentar abrir las referencias que no estaban disponibles
    /// (por ejemplo, porque un disco o iCloud tardó en responder).
    func retryUnavailable() {
        let pending = Set(unavailable.map(\.id))
        guard !pending.isEmpty else { return }

        let records = loadSavedRecords().filter { pending.contains($0.id) }
        var stillUnavailable: [ExplorerUnavailableLocation] = []

        for record in records {
            var stale = false

            guard let resolved = try? URL(
                resolvingBookmarkData: record.bookmarkData,
                options: [.withoutUI],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) else {
                stillUnavailable.append(
                    ExplorerUnavailableLocation(
                        id: record.id,
                        name: record.name,
                        reason: "La carpeta se movió, se eliminó o su referencia caducó."
                    )
                )
                continue
            }

            let url = resolved
            let startedScope = url.startAccessingSecurityScopedResource()

            guard probeDirectoryAccessDetailed(url).ok else {
                if startedScope { url.stopAccessingSecurityScopedResource() }
                stillUnavailable.append(
                    ExplorerUnavailableLocation(
                        id: record.id,
                        name: record.name,
                        reason: "iOS no da acceso a esta carpeta ahora. Vuelve a añadirla desde Archivos."
                    )
                )
                continue
            }

            if startedScope {
                scopedURLs[record.id] = url
            }

            if stale, let refreshed = try? makeBookmark(for: url) {
                var saved = loadSavedRecords()

                if let index = saved.firstIndex(where: { $0.id == record.id }) {
                    saved[index] = SavedExplorerLocation(
                        id: record.id,
                        name: record.name,
                        bookmarkData: refreshed
                    )
                    persist(saved)
                }
            }

            locations.append(
                ExplorerStorageLocation(
                    id: record.id,
                    name: record.name,
                    rootURL: url,
                    kind: .authorized,
                    isPersistentReference: !stale
                )
            )
        }

        unavailable = stillUnavailable
    }

    func remove(_ location: ExplorerStorageLocation) {
        guard location.kind == .authorized else { return }

        if let url = scopedURLs.removeValue(forKey: location.id) {
            url.stopAccessingSecurityScopedResource()
        }

        locations.removeAll(where: { $0.id == location.id })

        var saved = loadSavedRecords()
        saved.removeAll(where: { $0.id == location.id })
        persist(saved)
    }

    func location(containing url: URL) -> ExplorerStorageLocation? {
        let candidate = canonical(url)

        return locations
            .filter { isDescendant(candidate, of: canonical($0.rootURL)) }
            .max(by: {
                $0.rootURL.path.count < $1.rootURL.path.count
            })
    }

    func isAuthorized(_ url: URL) -> Bool {
        location(containing: url) != nil
    }

    /// Re-acquires any security scopes that may have been released by a future
    /// lifecycle change. Every successful start is retained in scopedURLs so
    /// there is a matching stop in deinit/remove.
    func refreshPersistentReferences() {
        for location in locations where location.kind == .authorized {
            guard scopedURLs[location.id] == nil else {
                continue
            }

            if location.rootURL.startAccessingSecurityScopedResource() {
                scopedURLs[location.id] = location.rootURL
            }
        }

        if !unavailable.isEmpty {
            retryUnavailable()
        }
    }

    private func installLocalLocation() {
        let documents = FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory

        try? FileManager.default.createDirectory(
            at: documents,
            withIntermediateDirectories: true
        )

        locations = [
            ExplorerStorageLocation(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
                name: "BloomExplorer",
                rootURL: documents.standardizedFileURL,
                kind: .local,
                isPersistentReference: true
            )
        ]
    }

    private func restoreSavedLocations() {
        var records = loadSavedRecords()
        var refreshedRecords: [SavedExplorerLocation] = []
        var changed = false

        for record in records {
            var stale = false

            do {
                let url = try URL(
                    resolvingBookmarkData: record.bookmarkData,
                    options: [.withoutUI],
                    relativeTo: nil,
                    bookmarkDataIsStale: &stale
                )

                let startedScope = url.startAccessingSecurityScopedResource()

                guard probeDirectoryAccessDetailed(url).ok else {
                    if startedScope { url.stopAccessingSecurityScopedResource() }
                    // Keep the bookmark so the user can retry or remove it;
                    // it is listed as unavailable, not as a live location.
                    refreshedRecords.append(record)
                    unavailable.append(
                        ExplorerUnavailableLocation(
                            id: record.id,
                            name: record.name,
                            reason: "iOS no da acceso a esta carpeta ahora. Vuelve a añadirla desde Archivos."
                        )
                    )
                    continue
                }

                if startedScope {
                    scopedURLs[record.id] = url
                }

                var effectiveRecord = record
                var persistent = !stale

                if stale {
                    do {
                        effectiveRecord = SavedExplorerLocation(
                            id: record.id,
                            name: record.name,
                            bookmarkData: try makeBookmark(for: url)
                        )
                        persistent = true
                        changed = true
                    } catch {
                        persistent = false
                    }
                }

                refreshedRecords.append(effectiveRecord)
                locations.append(
                    ExplorerStorageLocation(
                        id: record.id,
                        name: record.name,
                        rootURL: url,
                        kind: .authorized,
                        isPersistentReference: persistent
                    )
                )
            } catch {
                // The folder was moved/deleted or the bookmark expired. Keep
                // the record visible so the user can see it and remove it.
                refreshedRecords.append(record)
                unavailable.append(
                    ExplorerUnavailableLocation(
                        id: record.id,
                        name: record.name,
                        reason: "La carpeta se movió, se eliminó o su referencia caducó."
                    )
                )
            }
        }

        // De-duplicate old records that may have accumulated before v0.9.
        let unavailableIDs = Set(unavailable.map(\.id))
        var seenPaths = Set<String>()
        records = refreshedRecords.filter { record in
            if unavailableIDs.contains(record.id) {
                return true
            }

            guard let path = resolvedPath(for: record) else {
                return false
            }
            return seenPaths.insert(path).inserted
        }

        if changed || records.count != loadSavedRecords().count {
            persist(records)
        }
    }

    /// Probe the capability that Explorer actually needs: enumeration. The
    /// coordinator is the official File Provider access mechanism. A direct
    /// read is retained as a compatibility fallback, never a permission bypass.
    private func probeDirectoryAccessDetailed(_ url: URL) -> (ok: Bool, detail: String) {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var accessorError: NSError?
        var readable = false
        var isDirectory = false

        coordinator.coordinate(
            readingItemAt: url,
            options: [],
            error: &coordinationError
        ) { coordinatedURL in
            do {
                let values = try coordinatedURL.resourceValues(
                    forKeys: [.isDirectoryKey]
                )
                isDirectory = values.isDirectory == true
                guard isDirectory else { return }
                _ = try FileManager.default.contentsOfDirectory(
                    at: coordinatedURL,
                    includingPropertiesForKeys: nil,
                    options: []
                )
                readable = true
            } catch {
                accessorError = error as NSError
            }
        }

        if coordinationError == nil && readable {
            return (true, "coordinada ok")
        }

        let coordinatedDetail: String
        if let error = coordinationError ?? accessorError {
            coordinatedDetail = "coordinada: " + error.domain + " " + String(error.code)
        } else {
            coordinatedDetail = isDirectory ? "coordinada: falló" : "coordinada: sin directorio accesible"
        }

        do {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey])
            guard values.isDirectory == true else {
                return (false, coordinatedDetail + "; directa: no es carpeta")
            }
            _ = try FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: nil,
                options: []
            )
            return (true, coordinatedDetail + "; directa ok")
        } catch {
            let ns = error as NSError
            return (false, coordinatedDetail + "; directa: " + ns.domain + " " + String(ns.code))
        }
    }

    private func makeBookmark(for url: URL) throws -> Data {
        try url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: [
                .nameKey,
                .isDirectoryKey
            ],
            relativeTo: nil
        )
    }

    private func loadSavedRecords() -> [SavedExplorerLocation] {
        guard
            let data = UserDefaults.standard.data(forKey: defaultsKey),
            let records = try? JSONDecoder().decode(
                [SavedExplorerLocation].self,
                from: data
            )
        else {
            return []
        }

        return records
    }

    private func persist(_ records: [SavedExplorerLocation]) {
        guard let data = try? JSONEncoder().encode(records) else {
            return
        }

        UserDefaults.standard.set(data, forKey: defaultsKey)
    }

    private func resolvedPath(
        for record: SavedExplorerLocation
    ) -> String? {
        var stale = false

        return try? URL(
            resolvingBookmarkData: record.bookmarkData,
            options: [.withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ).standardizedFileURL.path
    }

    private func resourceIdentifier(_ url: URL) -> NSObjectProtocol? {
        (try? url.resourceValues(
            forKeys: [.fileResourceIdentifierKey]
        ))?.fileResourceIdentifier
    }

    private func isSameFolder(_ lhs: URL, _ rhs: URL) -> Bool {
        if canonical(lhs) == canonical(rhs) {
            return true
        }

        guard
            let first = resourceIdentifier(lhs),
            let second = resourceIdentifier(rhs)
        else {
            return false
        }

        return first.isEqual(second)
    }

    private func canonical(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    private func isDescendant(
        _ candidate: URL,
        of root: URL
    ) -> Bool {
        let rootPath = root.path.hasSuffix("/")
            ? root.path
            : root.path + "/"

        return candidate.path == root.path ||
            candidate.path.hasPrefix(rootPath)
    }
}
