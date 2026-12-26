import SwiftUI
import UIKit
import Combine
import AVKit
import AVFoundation
import VisionKit
import CryptoKit
import ImageIO
import Network
import Security

private struct RemotePair {
    let host: IPv4Address
    let port: NWEndpoint.Port
    let pin: Data
    let token: Data

    init(_ payload: String) throws {
        let fields = payload.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 5, fields[0] == "TKRV1",
              let ip = IPv4Address(fields[1]),
              let number = UInt16(fields[2]), number > 0,
              let port = NWEndpoint.Port(rawValue: number) else { throw RemoteError.qr }
        let octets = Array(ip.rawValue)
        guard octets.map({ String($0) }).joined(separator: ".") == fields[1] else {
            throw RemoteError.qr
        }
        guard octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1]))
                || (octets[0] == 192 && octets[1] == 168) else { throw RemoteError.qr }
        func decode(_ s: String) throws -> Data {
            let bytes = Array(s.utf8)
            guard bytes.count == 64,
                  bytes.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
            else { throw RemoteError.qr }
            var value = Data()
            for i in stride(from: 0, to: 64, by: 2) {
                guard let byte = UInt8(String(decoding: bytes[i...i+1], as: UTF8.self), radix: 16)
                else { throw RemoteError.qr }
                value.append(byte)
            }
            return value
        }
        self.host = ip
        self.port = port
        pin = try decode(fields[3])
        token = try decode(fields[4])
    }
}

// The reader and AVAssetResourceLoader run on worker queues. NWConnection
// callbacks use a separate queue, never the caller's serial request queue.
private final class RemoteWire: @unchecked Sendable {
    private final class Reply: @unchecked Sendable {
        let ready = DispatchSemaphore(value: 0)
        var data: Data?
        func finish(_ bytes: Data?) {
            data = bytes
            ready.signal()
        }
    }

    private let connection: NWConnection
    private let queue = DispatchQueue(label: "takopi.remote.tls")
    private let transaction = NSLock()
    private let state = NSLock()
    private var closed = false
    private var lastIO = ProcessInfo.processInfo.systemUptime

    init(pair: RemotePair) {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv13)
        let pin = pair.pin
        sec_protocol_options_set_verify_block(options, { _, trust, complete in
            let server = sec_trust_copy_ref(trust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(server) as? [SecCertificate],
                  let leaf = chain.first else { complete(false); return }
            complete(Data(SHA256.hash(data: SecCertificateCopyData(leaf) as Data)) == pin)
        }, queue)
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        parameters.requiredInterfaceType = .wifi
        parameters.preferNoProxies = true
        connection = NWConnection(host: .ipv4(pair.host), port: pair.port, using: parameters)
    }

    func close() {
        state.lock()
        closed = true
        state.unlock()
        connection.cancel()
    }

    var expired: Bool {
        state.lock()
        defer { state.unlock() }
        return closed || ProcessInfo.processInfo.systemUptime - lastIO >= 290
    }

    private func wait(_ reply: Reply, until deadline: DispatchTime) throws -> Data {
        guard reply.ready.wait(timeout: deadline) == .success, let data = reply.data else {
            close()
            throw RemoteError.connection
        }
        state.lock()
        defer { state.unlock() }
        guard !closed else { throw RemoteError.connection }
        lastIO = ProcessInfo.processInfo.systemUptime
        return data
    }

    private func send(_ bytes: Data) throws {
        guard !expired else { throw RemoteError.connection }
        let reply = Reply()
        connection.send(content: bytes, completion: .contentProcessed { error in
            reply.finish(error == nil ? Data() : nil)
        })
        _ = try wait(reply, until: .now() + 15)
    }

    private func receive(_ count: Int) throws -> Data {
        var result = Data()
        let deadline = DispatchTime.now() + 20
        while result.count < count {
            let reply = Reply()
            connection.receive(minimumIncompleteLength: 1, maximumLength: count - result.count) {
                data, _, _, error in
                reply.finish(error == nil && data?.isEmpty == false ? data : nil)
            }
            result.append(try wait(reply, until: deadline))
        }
        return result
    }

    func connect(_ token: Data) throws -> TakopiVaultBackup.Manifest {
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.close() }
        }
        connection.start(queue: queue)
        try send(token) // Network.framework releases application data only after TLS verification.
        let size = try receive(4).reduce(0) { ($0 << 8) | Int($1) }
        guard (1...16_777_216).contains(size) else { throw RemoteError.damaged }
        let manifest = try JSONDecoder().decode(TakopiVaultBackup.Manifest.self, from: receive(size))
        _ = try TakopiPCBridge.validate(manifest)
        return manifest
    }

    func read(_ id: Int, _ offset: UInt64, _ count: Int) throws -> Data {
        guard (1...1_048_608).contains(count) else { throw RemoteError.damaged }
        transaction.lock()
        defer { transaction.unlock() }
        var request = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.bigEndian) { request.append(contentsOf: $0) }
        }
        append(UInt32(id))
        append(offset)
        append(UInt32(count))
        try send(request)
        return try receive(count)
    }
}

private struct RemoteCatalog {
    let wire: RemoteWire
    let files: [String: (id: Int, record: TakopiVaultBackup.FileRecord)]

    init(wire: RemoteWire, token: Data) throws {
        self.wire = wire
        let manifest = try wire.connect(token)
        files = Dictionary(uniqueKeysWithValues: manifest.files.enumerated().map {
            ($0.element.path, ($0.offset, $0.element))
        })
    }

    private func metadata(_ path: String, limit: Int64) throws -> Data {
        guard let file = files[path], file.record.size <= limit else { throw RemoteError.size }
        var result = Data()
        while result.count < Int(file.record.size) {
            let n = min(1_048_576, Int(file.record.size) - result.count)
            result.append(try wire.read(file.id, UInt64(result.count), n))
        }
        let hex = SHA256.hash(data: result).map { String(format: "%02x", $0) }.joined()
        guard hex == file.record.sha256 else { throw RemoteError.damaged }
        return result
    }

    func unlock(_ password: String) throws -> RemoteContents {
        let config = try metadata("vault.json", limit: 1_048_576)
        let key: Data
        do {
            key = try PrivateVaultSession.authenticatedBackupKey(configData: config, password: password)
        } catch { throw RemoteError.password }
        let encrypted = try metadata("index.ssv", limit: 32 * 1024 * 1024)
        let entries = try JSONDecoder().decode([PrivateVaultEntry].self,
            from: PrivateVaultCrypto.openSmall(encrypted, key: key))
        guard entries.count <= 100_000 else { throw RemoteError.size }
        try PrivateVaultSession.validateLoadedIndex(entries)
        for entry in entries where entry.kind == .file {
            guard let name = entry.blobName, files["blobs/" + name] != nil else {
                throw RemoteError.damaged
            }
        }
        return RemoteContents(catalog: self, key: key, entries: entries)
    }
}

private enum RemotePreview {
    case video(any PrivateVaultVideoRangeReader)
    case image(CGImage)
    case text(String)
}

// Listing previews never write plaintext to disk. Budget the *encrypted* network
// reads too, so scrolling a folder cannot download entire legacy videos.
private final class RemotePosterBudget: @unchecked Sendable {
    private let lock = NSLock()
    private var remaining = 24 * 1024 * 1024
    private var stopped = false
    private let deadline = ProcessInfo.processInfo.systemUptime + 12

    var cancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return stopped || ProcessInfo.processInfo.systemUptime >= deadline
    }

    func consume(_ bytes: Int) throws {
        lock.lock(); defer { lock.unlock() }
        guard !stopped, ProcessInfo.processInfo.systemUptime < deadline,
              bytes > 0, bytes <= remaining else { throw RemoteError.size }
        remaining -= bytes
    }

    func cancel() {
        lock.lock(); stopped = true; lock.unlock()
    }
}

private struct RemoteContents {
    let catalog: RemoteCatalog
    var key: Data
    let entries: [PrivateVaultEntry]

    private func source(_ entry: PrivateVaultEntry, posterBudget: RemotePosterBudget? = nil) throws -> (PrivateVaultCrypto.RandomAccessReader.RangeSource, Int64) {
        guard entry.kind == .file, let name = entry.blobName,
              let file = catalog.files["blobs/" + name] else { throw RemoteError.damaged }
        let read: PrivateVaultCrypto.RandomAccessReader.RangeSource = { [wire = catalog.wire] in
            try posterBudget?.consume($1)
            return try wire.read(file.id, $0, $1)
        }
        return (read, file.record.size)
    }

    func reader(_ entry: PrivateVaultEntry, verifyLegacy: Bool = false, posterBudget: RemotePosterBudget? = nil) throws -> PrivateVaultCrypto.RandomAccessReader {
        let (read, encryptedSize) = try source(entry, posterBudget: posterBudget)
        let hashes: [Data]
        if let existing = entry.blobChunkSHA256 { hashes = existing }
        else if verifyLegacy, let digest = entry.contentSHA256 {
            // Authenticate the selected legacy file in bounded memory before any
            // preview. Keep only its frame hashes; never modify the backup/index.
            hashes = try PrivateVaultCrypto.RandomAccessReader.verifiedRemoteFrameHashes(
                remote: read, encryptedSize: encryptedSize, key: key,
                size: entry.originalSize, digest: digest, cancelled: { catalog.wire.expired || posterBudget?.cancelled == true })
        } else { throw RemoteError.legacy }
        return try PrivateVaultCrypto.RandomAccessReader(remote: read,
            encryptedSize: encryptedSize, key: key,
            expectedPlaintextSize: entry.originalSize, frameSHA256: hashes)
    }

    func boundedOuter(_ entry: PrivateVaultEntry, limit: Int64) throws -> Data {
        guard entry.originalSize >= 0, entry.originalSize <= limit else { throw RemoteError.size }
        if entry.blobChunkSHA256 != nil {
            let r = try reader(entry)
            defer { r.invalidate() }
            return try r.read(offset: 0, length: Int(entry.originalSize))
        }
        guard let digest = entry.contentSHA256 else { throw RemoteError.legacy }
        let (read, encryptedSize) = try source(entry)
        return try PrivateVaultCrypto.RandomAccessReader.legacyPreview(remote: read,
            encryptedSize: encryptedSize, key: key, size: entry.originalSize, digest: digest)
    }

    // Older videos need full digest verification before range previews. Do not
    // silently scan a large legacy video just because its row becomes visible.
    func posterReader(_ entry: PrivateVaultEntry, budget: RemotePosterBudget) throws -> PrivateVaultCrypto.RandomAccessReader {
        guard !budget.cancelled, entry.blobChunkSHA256 != nil || entry.originalSize <= 12 * 1024 * 1024 else {
            throw RemoteError.size
        }
        return try reader(entry, verifyLegacy: true, posterBudget: budget)
    }

    func preview(_ entry: PrivateVaultEntry) throws -> RemotePreview {
        let format = RemoteFileFormat(name: entry.name)
        guard format.video || format.image || format.text else { throw RemoteError.unsupported }
        if format.video { return .video(try reader(entry)) }
        return try format.render(boundedOuter(entry, limit: format.previewLimit))
    }

    func unlockSec(_ folder: PrivateVaultEntry, password: String) throws -> RemoteSecCollection {
        try RemoteSecCollection.open(folder: folder, entries: entries, password: password,
            cancelled: { catalog.wire.expired },
            marker: { try boundedOuter($0, limit: Int64(SecCollectionCrypto.headerSize)) })
    }
}

private struct RemoteFileFormat {
    let name: String
    var ext: String { (name as NSString).pathExtension.lowercased() }
    var video: Bool { ["mp4", "mov", "m4v", "mkv", "webm", "avi", "3gp", "ts", "m2ts", "mpg", "mpeg"].contains(ext) }
    var image: Bool { ["jpg", "jpeg", "png", "webp", "bmp", "gif", "heic", "heif", "tif", "tiff"].contains(ext) }
    var text: Bool { ["txt", "md", "json", "csv", "log"].contains(ext) }
    var previewLimit: Int64 { text ? 1_048_576 : 16_777_216 }

    func render(_ bytes: Data) throws -> RemotePreview {
        if text, let value = String(data: bytes, encoding: .utf8) { return .text(value) }
        let noCache = [kCGImageSourceShouldCache: false] as CFDictionary
        if image, let source = CGImageSourceCreateWithData(bytes as CFData, noCache) {
            guard let info = CGImageSourceCopyPropertiesAtIndex(source, 0, noCache) as? [CFString: Any],
                  let width = info[kCGImagePropertyPixelWidth] as? Int,
                  let height = info[kCGImagePropertyPixelHeight] as? Int,
                  (1...32768).contains(width), (1...32768).contains(height),
                  width * height <= 64_000_000 else { throw RemoteError.size }
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2560]
            if let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) { return .image(thumb) }
        }
        throw RemoteError.unsupported
    }
}

private extension RemoteSecEntry {
    var format: RemoteFileFormat { RemoteFileFormat(name: name) }
}

private extension RemoteSecCollection {
    func posterReader(_ item: RemoteSecEntry, contents: RemoteContents, budget: RemotePosterBudget) throws -> RemoteSecVideoReader {
        let outer = try contents.posterReader(item.source, budget: budget)
        do { return try RemoteSecVideoReader(outer: outer, key: key, salt: salt, iv: iv) }
        catch { outer.invalidate(); throw error }
    }

    func preview(_ item: RemoteSecEntry, contents: RemoteContents) throws -> RemotePreview {
        let entry = item.source, format = item.format
        let headerSize = Int64(SecCollectionCrypto.headerSize)
        guard entry.kind == .file, entry.originalSize >= headerSize else { throw RemoteError.secFormat }
        guard format.video || format.image || format.text else { throw RemoteError.unsupported }
        if format.video {
            let outer = try contents.reader(entry, verifyLegacy: true)
            do { return .video(try RemoteSecVideoReader(outer: outer, key: key, salt: salt, iv: iv)) }
            catch { outer.invalidate(); throw error }
        }
        guard entry.originalSize - headerSize <= format.previewLimit else { throw RemoteError.size }
        // Legacy fallback has a hard cap including the .sec header.
        let raw = try contents.boundedOuter(entry, limit: min(format.previewLimit + headerSize, 16_777_216))
        guard !contents.catalog.wire.expired else { throw RemoteError.connection }
        return try format.render(plaintext(raw, limit: format.previewLimit))
    }
}

extension RemoteSecVideoReader: PrivateVaultVideoRangeReader {}

// A 100 KB threshold refers to visible plaintext bytes, never disk deletion.
private enum RemoteListingPolicy {
    static let minimumBytes: Int64 = 100_000
    static func visible(_ entry: PrivateVaultEntry, sec: Bool = false) -> Bool {
        if entry.kind == .folder { return true }
        let header = sec ? Int64(SecCollectionCrypto.headerSize) : 0
        return entry.originalSize >= header + minimumBytes
    }
}

@MainActor
private final class RemoteBrowser: ObservableObject {
    @Published var busy: String?
    @Published var notice: String?
    @Published var catalog: RemoteCatalog?
    @Published var contents: RemoteContents?
    @Published var preview: RemotePreview?
    @Published var playback: PrivateVaultVideoPlayback?
    @Published var path: [PrivateVaultEntry] = []
    @Published var title: String?
    @Published var secPending: PrivateVaultEntry?
    @Published var secCollection: RemoteSecCollection?
    @Published var secPath: [RemoteSecEntry] = []
    private var wire: RemoteWire?
    private var selection = UUID()
    @Published private(set) var posters: [UUID: CGImage] = [:]
    private struct PosterRequest {
        let id: UUID
        let name: String
        let reader: (RemotePosterBudget) throws -> any PrivateVaultVideoRangeReader
    }
    private var posterQueue: [PosterRequest] = []
    private var posterAttempted = Set<UUID>()
    private var posterOrder: [UUID] = []
    private var posterBudget: RemotePosterBudget?
    private var posterWorker: Task<CGImage?, Never>?
    private var posterGeneration = UUID()
    private var previousAudio: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?

    // The user explicitly opened a video. Playback category enables its audio
    // even when the silent switch is enabled, without changing volume or routing.
    private func beginAudio() {
        guard previousAudio == nil else { return }
        let session = AVAudioSession.sharedInstance()
        previousAudio = (session.category, session.mode, session.categoryOptions)
        do {
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
        } catch {
            endAudio()
            notice = "No se pudo activar el audio. Comprueba la salida de sonido."
        }
    }

    private func endAudio() {
        guard let previous = previousAudio else { return }
        previousAudio = nil
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(previous.0, mode: previous.1, options: previous.2)
    }

    func requestPoster(_ entry: PrivateVaultEntry) {
        guard let contents, RemoteListingPolicy.visible(entry), entry.isVideo,
              entry.parentID == path.last?.id, secPending == nil else { return }
        enqueue(PosterRequest(id: entry.id, name: entry.name,
            reader: { try contents.posterReader(entry, budget: $0) }))
    }

    func requestSecPoster(_ item: RemoteSecEntry) {
        guard let contents, let collection = secCollection, RemoteListingPolicy.visible(item.source, sec: true),
              item.format.video, item.source.parentID == (secPath.last?.id ?? collection.folder.id) else { return }
        enqueue(PosterRequest(id: item.id, name: item.name,
            reader: { try collection.posterReader(item, contents: contents, budget: $0) }))
    }

    private func enqueue(_ request: PosterRequest) {
        guard busy == nil, preview == nil, posters[request.id] == nil,
              !posterAttempted.contains(request.id), posterQueue.count < 32 else { return }
        posterAttempted.insert(request.id)
        posterQueue.append(request)
        nextPoster()
    }

    func dropQueuedPoster(_ id: UUID) {
        if posterQueue.contains(where: { $0.id == id }) {
            posterQueue.removeAll { $0.id == id }
            posterAttempted.remove(id)
        }
    }

    private func nextPoster() {
        guard posterWorker == nil, !posterQueue.isEmpty, busy == nil, preview == nil,
              wire?.expired == false else { return }
        let request = posterQueue.removeFirst(), generation = posterGeneration
        let budget = RemotePosterBudget()
        posterBudget = budget
        let worker = Task.detached(priority: .utility) { () -> CGImage? in
            do {
                guard !budget.cancelled else { return nil }
                let reader = try request.reader(budget)
                let loader = PrivateVaultVideoResourceLoader(reader: reader, filename: request.name, failure: {})
                let operation = try PrivateVaultVideoThumbnailOperation(loader: loader)
                defer { operation.invalidate() }
                let jpeg = try await operation.generateJPEG(seconds: 0.25)
                guard !budget.cancelled, !Task.isCancelled,
                      let source = CGImageSourceCreateWithData(jpeg as CFData, nil) else { return nil }
                return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
            } catch { return nil }
        }
        posterWorker = worker
        Task { [weak self] in
            let image = await worker.value
            guard let self, self.posterGeneration == generation else { return }
            self.posterWorker = nil
            self.posterBudget = nil
            if let image {
                if self.posterOrder.count >= 24 {
                    let oldest = self.posterOrder.removeFirst()
                    self.posters.removeValue(forKey: oldest)
                    self.posterAttempted.remove(oldest)
                }
                self.posters[request.id] = image
                self.posterOrder.append(request.id)
            }
            self.nextPoster()
        }
    }

    private func stopPosters() {
        posterGeneration = UUID()
        posterBudget?.cancel()
        posterWorker?.cancel()
        posterBudget = nil
        posterWorker = nil
        posterQueue.removeAll()
        posterAttempted.removeAll()
        posterOrder.removeAll()
        posters.removeAll()
    }

    deinit { wire?.close() }

    func closePreview() {
        selection = UUID()
        stopPosters()
        playback?.invalidate()
        playback = nil
        endAudio()
        preview = nil
        title = nil
    }

    func closeSec() {
        stopPosters()
        secCollection?.clearKey()
        secCollection = nil
        secPending = nil
        secPath.removeAll()
    }

    func back() {
        stopPosters()
        if preview != nil { closePreview() }
        else if !secPath.isEmpty { _ = secPath.popLast() }
        else if secPending != nil || secCollection != nil { closeSec() }
        else { _ = path.popLast() }
        notice = nil
    }

    func lock(_ reason: String? = nil) {
        wire?.close()
        wire = nil
        closePreview()
        closeSec()
        path.removeAll()
        if contents != nil { contents?.key.resetBytes(in: 0..<PrivateVaultCrypto.keySize) }
        contents = nil
        catalog = nil
        busy = nil
        notice = reason
    }

    func poll() {
        if wire?.expired == true { lock(RemoteError.connection.localizedDescription) }
        if playback?.player.currentItem?.status == .failed {
            closePreview()
            notice = "No se pudo reproducir el video. Comprueba el formato y la conexión."
        }
    }

    private func perform<T>(_ label: String, wire current: RemoteWire,
                            work: @escaping () throws -> T,
                            done: @escaping (T) -> Void) {
        busy = label
        notice = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try work() }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.wire === current else { return }
                guard !current.expired else {
                    self.lock(RemoteError.connection.localizedDescription)
                    return
                }
                self.busy = nil
                switch result {
                case .success(let value): done(value)
                case .failure(let error):
                    let problem = error as? RemoteError ?? .damaged
                    if self.catalog == nil || problem == .connection || problem == .damaged {
                        self.lock(problem.localizedDescription)
                    } else {
                        self.notice = problem.localizedDescription
                    }
                }
            }
        }
    }

    func connect(_ payload: String) {
        guard wire == nil else { return }
        do {
            let pair = try RemotePair(payload)
            let current = RemoteWire(pair: pair)
            wire = current
            perform("Comprobando identidad de Windows…", wire: current) {
                try RemoteCatalog(wire: current, token: pair.token)
            } done: { [weak self] in self?.catalog = $0 }
        } catch { notice = RemoteError.qr.localizedDescription }
    }

    func unlock(_ password: String) {
        guard let catalog, contents == nil, busy == nil else { return }
        perform("Autenticando índice en el iPhone…", wire: catalog.wire) {
            try catalog.unlock(password)
        } done: { [weak self] in self?.contents = $0 }
    }

    func unlockSec(_ password: String) {
        guard let contents, let folder = secPending, busy == nil, secCollection == nil else { return }
        perform("Desbloqueando colección .sec…", wire: contents.catalog.wire) {
            try contents.unlockSec(folder, password: password)
        } done: { [weak self] collection in
            guard let self, self.secPending?.id == folder.id else { return }
            self.secCollection = collection
            self.secPath = []
        }
    }

    func select(_ entry: PrivateVaultEntry) {
        guard let contents, busy == nil, preview == nil, secPending == nil,
              entry.parentID == path.last?.id, RemoteListingPolicy.visible(entry) else { return }
        stopPosters()
        notice = nil
        if entry.isSecCollectionFolder { closeSec(); secPending = entry; return }
        if entry.kind == .folder { path.append(entry); return }
        openPreview(name: entry.name, wire: contents.catalog.wire) { try contents.preview(entry) }
    }

    func selectSec(_ item: RemoteSecEntry) {
        guard let contents, let collection = secCollection, busy == nil, preview == nil,
              item.source.parentID == (secPath.last?.id ?? collection.folder.id), RemoteListingPolicy.visible(item.source, sec: true) else { return }
        stopPosters()
        notice = nil
        if let nested = item.nestedFolder {
            // Do not keep a stack of unlocked collections or parent keys.
            closeSec()
            secPending = nested
            return
        }
        if item.source.kind == .folder { secPath.append(item); return }
        openPreview(name: item.name, wire: contents.catalog.wire) {
            try collection.preview(item, contents: contents)
        }
    }

    private func openPreview(name: String, wire current: RemoteWire, work: @escaping () throws -> RemotePreview) {
        let ticket = UUID(); selection = ticket
        perform("Verificando archivo…", wire: current, work: work) { [weak self] preview in
            guard let self, self.selection == ticket else { return }
            if case .video(let reader) = preview {
                let loader = PrivateVaultVideoResourceLoader(reader: reader, filename: name) { [weak self] in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.selection == ticket else { return }
                        self.lock("No se pudo verificar el video o se perdió la conexión.")
                    }
                }
                do {
                    let playback = try PrivateVaultVideoPlayback(loader: loader)
                    playback.player.allowsExternalPlayback = false
                    playback.player.currentItem?.preferredForwardBufferDuration = 4
                    self.playback = playback
                    self.beginAudio()
                    playback.play()
                } catch {
                    loader.invalidate()
                    self.notice = RemoteError.unsupported.localizedDescription
                    return
                }
            }
            self.title = name; self.preview = preview
        }
    }

}

// Avoid system extraction menus for paused frames and keep remote media
// out of Picture in Picture and Now Playing, including during dismissal.
private struct RemotePlayerView: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.allowsPictureInPicturePlayback = false
        controller.canStartPictureInPictureAutomaticallyFromInline = false
        controller.updatesNowPlayingInfoCenter = false
        controller.allowsVideoFrameAnalysis = false
        controller.player = player
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: ()) {
        controller.player = nil
    }
}

struct TakopiRemoteVaultView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.nikaidoAccent) private var accent
    @StateObject private var browser = RemoteBrowser()
    @State private var scanner = false
    @State private var exiting = false
    @State private var password = ""
    @State private var secPassword = ""
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            Group {
                if let status = browser.busy {
                    VStack(spacing: 22) {
                        ProgressView(status)
                        Button("Cancelar y bloquear") { exit() }
                    }
                } else if let preview = browser.preview {
                    switch preview {
                    case .video:
                        if let player = browser.playback?.player { RemotePlayerView(player: player) }
                    case .image(let image):
                        Image(decorative: image, scale: 1).resizable().scaledToFit()
                    case .text(let text):
                        ScrollView { Text(verbatim: text).font(.body.monospaced()).padding() }
                    }
                } else {
                    Form {
                        if let notice = browser.notice {
                            Section { Text(notice).foregroundStyle(.red).font(.footnote) }
                        }
                        if let collection = browser.secCollection {
                            secListing(collection)
                        } else if let pending = browser.secPending {
                            secAccess(pending)
                        } else if let vault = browser.contents {
                            listing(vault.entries)
                        } else {
                            access
                        }
                    }
                }
            }
            .navigationTitle(browser.title ?? browser.secPath.last?.name ?? browser.secPending?.name ?? browser.path.last?.name ?? "Remote Vault")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if browser.busy == nil && (browser.preview != nil || browser.secPending != nil || !browser.path.isEmpty) {
                        Button("Atrás") {
                            secPassword = ""
                            browser.back()
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Cerrar", action: exit)
                }
            }
        }
        .privacySensitive()
        .overlay { if phase != .active { Color.black.ignoresSafeArea() } }
        .sheet(isPresented: $scanner) {
            NavigationStack {
                TakopiPCPairingScanner { code in
                    guard scanner, !exiting, phase == .active else { return }
                    scanner = false
                    browser.connect(code)
                }
                .toolbar { Button("Cancelar") { scanner = false } }
            }
        }
        .onReceive(clock) { _ in browser.poll() }
        .onReceive(browser.$catalog) { catalog in
            // Includes internal expiry, disconnects and failed media reads.
            if catalog == nil { password = ""; secPassword = "" }
        }
        .onReceive(NotificationCenter.default.publisher(for: .nikaidoVaultDidLock)) { _ in
            // Global privacy lock includes screenshots, recording and protected-data loss.
            exit()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            exit()
        }
        .onDisappear {
            password = ""
            secPassword = ""
            scanner = false
            browser.lock()
        }
    }

    private func listing(_ entries: [PrivateVaultEntry]) -> some View {
        let children = entries.filter { $0.parentID == browser.path.last?.id && RemoteListingPolicy.visible($0) }.sorted {
            if $0.kind != $1.kind { return $0.kind == .folder }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return Section("Windows · solo lectura") {
            if children.isEmpty { Text("Carpeta vacía").foregroundStyle(.secondary) }
            ForEach(children) { entry in
                Button { browser.select(entry) } label: {
                    HStack {
                        posterIcon(id: entry.id, video: entry.isVideo, folder: entry.kind == .folder,
                            symbol: entry.isSecCollectionFolder ? "lock.fill" : entry.kind == .folder ? "folder.fill" :
                            entry.isVideo ? "play.rectangle" : entry.isImage ? "photo" : "doc")
                        Text(verbatim: entry.name).lineLimit(2).foregroundStyle(.primary)
                        Spacer()
                        if entry.kind == .folder { Image(systemName: "chevron.right") }
                        else {
                            Text(ByteCountFormatter.string(fromByteCount: entry.originalSize, countStyle: .file))
                                .foregroundStyle(.secondary).font(.caption)
                        }
                    }
                }
                .onAppear { browser.requestPoster(entry) }
                .onDisappear { browser.dropQueuedPoster(entry.id) }
            }
        }
    }

    private func secAccess(_ folder: PrivateVaultEntry) -> some View {
        Section {
            Label("Colección .sec cifrada", systemImage: "lock.shield")
                .font(.headline)
            Text("Introduce la contraseña propia de esta carpeta .sec, no la de Takopi Vault.")
                .foregroundStyle(.secondary)
            SecureField("Contraseña original .sec", text: $secPassword)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Desbloquear carpeta") {
                browser.unlockSec(secPassword); secPassword = ""
            }.disabled(secPassword.isEmpty)
        } footer: {
            Text("Se descifra únicamente en el iPhone. Tu respaldo de Windows permanece intacto.")
        }
    }

    private func secListing(_ collection: RemoteSecCollection) -> some View {
        let entries = (collection.children[browser.secPath.last?.id ?? collection.folder.id] ?? []).filter { RemoteListingPolicy.visible($0.source, sec: true) }
        return Section {
            if entries.isEmpty { Text("Carpeta vacía").foregroundStyle(.secondary) }
            ForEach(entries) { item in
                Button { browser.selectSec(item) } label: {
                    HStack {
                        posterIcon(id: item.id, video: item.format.video, folder: item.source.kind == .folder,
                            symbol: item.nestedFolder != nil ? "lock.fill" : item.source.kind == .folder ? "folder.fill" :
                            item.format.video ? "play.rectangle" : item.format.image ? "photo" : "doc")
                        Text(verbatim: item.name).lineLimit(2).foregroundStyle(.primary)
                        Spacer()
                        if item.source.kind == .folder { Image(systemName: "chevron.right") }
                        else { Text(ByteCountFormatter.string(fromByteCount: max(0, item.source.originalSize - Int64(SecCollectionCrypto.headerSize)), countStyle: .file)).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .onAppear { browser.requestSecPoster(item) }
                .onDisappear { browser.dropQueuedPoster(item.id) }
            }
        } header: {
            Text("Colección .sec · solo lectura")
        } footer: {
            Text("Los videos antiguos se verifican completos antes de permitir la reproducción por rangos. Puede tardar en archivos grandes.")
        }
    }

    @ViewBuilder
    private func posterIcon(id: UUID, video: Bool, folder: Bool, symbol: String) -> some View {
        if video && !folder {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.12))
                if let image = browser.posters[id] {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                } else {
                    Image(systemName: "play.rectangle").foregroundStyle(accent)
                }
            }
            .frame(width: 56, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityHidden(true)
        } else {
            Image(systemName: symbol).foregroundStyle(folder ? Color.orange : accent)
                .accessibilityHidden(true)
        }
    }

    private var access: some View {
        Section {
            HStack {
                NikaidoVaultMark(tint: accent, size: 46)
                Text("Takopi Vault · solo lectura").font(.headline)
            }
            if browser.catalog == nil {
                Text("En PC Bridge selecciona Remote Vault y elige tu respaldo. Escanea el QR solo desde tu propia PC en la misma Wi-Fi.")
                Button { scan() } label: {
                    Label("Escanear QR de Windows", systemImage: "qrcode.viewfinder")
                }
            } else {
                Label("Identidad del QR verificada", systemImage: "lock.shield")
                SecureField("Contraseña original de la bóveda", text: $password)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Abrir en el iPhone") {
                    browser.unlock(password)
                    password = ""
                }.disabled(password.isEmpty)
            }
        } footer: {
            Text("Tu contraseña se usa solo aquí. Al cerrar o pasar a segundo plano se bloquea la sesión.")
        }
    }

    private func scan() {
        guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil,
              DataScannerViewController.isSupported else {
            browser.notice = "Este dispositivo o contenedor no admite el lector QR."
            return
        }
        Task {
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard !exiting else { return }
            if allowed, DataScannerViewController.isAvailable {
                scanner = true
            } else {
                browser.notice = "Permite el acceso a la cámara en Ajustes y vuelve a intentarlo."
            }
        }
    }

    private func exit() {
        guard !exiting else { return }
        exiting = true
        password = ""
        secPassword = ""
        scanner = false
        browser.lock()
        dismiss()
    }
}
