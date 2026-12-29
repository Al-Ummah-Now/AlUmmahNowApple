import AUNCoreBridge
import CryptoKit
import Foundation
import Testing

@testable import AUNStudio

/// The Studio routes of an upload. `failures` are thrown first, one per call; a lost answer is a call that worked.
actor LineStudio: StudioServicing {
    private(set) var initiations: [UploadInitiation] = []
    private(set) var calls: [String] = []
    private var failures: [String: [any Error]] = [:]
    private var tokens: [String] = []
    private(set) var tokenCount = 0
    private var finishBy: String?
    private(set) var finishByAsked = 0
    let endpoint: URL
    let recommended: Int

    /// What it still has of the video, which `upload/resume` names with its size, as the real server does.
    private let server: ScriptedTransfer?

    init(
        endpoint: URL = URL(string: "https://fixtures.invalid/api/videos/tus")!, recommended: Int = 64 << 20,
        server: ScriptedTransfer? = nil
    ) {
        self.endpoint = endpoint
        self.recommended = recommended
        self.server = server
    }

    func fail(_ call: String, with errors: [any Error]) { failures[call] = errors }
    /// The tokens handed out one after another; the last one stays.
    func hand(out tokens: [String]) { self.tokens = tokens }

    func name(_ day: String?) { finishBy = day }
    func uploadFinishBy(videoID: String, channelID: String, accountID: String?) async throws -> UploadFinishBy {
        finishByAsked += 1
        return UploadFinishBy(date: finishBy)
    }

    private func answer(_ call: String) throws {
        calls.append(call)
        guard let error = failures[call]?.first else { return }
        failures[call]?.removeFirst()
        throw error
    }

    func initiateUpload(_ upload: UploadInitiation, channelID: String) async throws -> UploadTicket {
        initiations.append(upload)
        try answer("initiate")
        var ticket = UploadTicket(videoID: "v1", tusSessionID: "s1", chunkSize: recommended)
        ticket.finishBy = finishBy
        return ticket
    }
    func resumeUpload(videoID: String, channelID: String) async throws -> UploadTicket {
        try answer("resume")
        let earlier = server?.latest
        var ticket = UploadTicket(
            videoID: videoID, tusSessionID: "s2", chunkSize: recommended, tusUploadID: earlier?.url.lastPathComponent,
            tusUploadFileSize: earlier?.size)
        if server?.namesFiles == true {
            ticket.tusUploadFileName = server?.metadata["filename"]
            ticket.tusUploadFileHash = server?.metadata["filehash"]
        }
        return ticket
    }
    func completeUpload(videoID: String, fileSize: Int64, channelID: String) async throws { try answer("complete") }
    func tusEndpoint() async throws -> (url: URL, headers: [String: String]) {
        try answer("token")
        tokenCount += 1
        let token = tokens.count > 1 ? tokens.removeFirst() : tokens.first
        return (endpoint, token.map { ["Authorization": $0] } ?? [:])
    }
    func setLanguage(_ language: VideoLanguage, videoID: String, channelID: String) async throws { try answer("language") }
    func addToPlaylists(_ playlistIDs: [String], videoID: String, orderKey: String, channelID: String) async throws {
        try answer("playlists")
    }
    func schedule(videoID: String, at date: Date, timeZone: TimeZone, channelID: String) async throws {
        try answer("schedule")
    }
    func channels() async throws -> [StudioChannel] { [] }
    func playlists(channelID: String) async throws -> [StudioPlaylist] { [] }
    func content(channelID: String, query: ContentQuery, cursor: String?) async throws -> ContentPage {
        ContentPage(items: [], cursor: nil)
    }
    func contentCounts(channelID: String) async throws -> ContentCounts { [:] }
    func updateVideo(_ id: String, _ edit: VideoEdit, channelID: String) async throws {}
    func deleteVideos(_ ids: [String], channelID: String) async throws -> BulkResult { BulkResult(items: []) }
    func bulkUpdate(_ ids: [String], _ changes: BulkChanges, channelID: String) async throws -> BulkResult {
        BulkResult(items: [])
    }
    func bulkSchedule(_ ids: [String], startAt: Date, intervalMinutes: Int, timeZone: TimeZone) async throws -> BulkResult {
        BulkResult(items: [])
    }
    func addToPlaylist(_ playlistID: String, videoIDs: [String], channelID: String) async throws {}
    func deletedVideos(channelID: String, cursor: String?) async throws -> (items: [DeletedVideo], cursor: String?) {
        ([], nil)
    }
    func restoreVideos(_ ids: [String]) async throws -> BulkResult { BulkResult(items: []) }
    func purgeVideos(_ ids: [String]) async throws -> BulkResult { BulkResult(items: []) }
    func channelStats(channelID: String, period: DateInterval) async throws -> ChannelStats { ChannelStats(totalViews: 0) }
    func videoStats(videoID: String, period: DateInterval) async throws -> VideoStats {
        VideoStats(videoID: videoID, title: "", views: 0)
    }
}

/// Answers without a network. Each piece first asks `onSend`, which can fail it, hang it or take its time.
final class ScriptedTransfer: TUSTransferring, @unchecked Sendable {
    struct Piece: Sendable {
        var number: Int
        var offset: Int64
        var size: Int64
        var file: URL
        var url: URL
        /// Sent as the file's last piece, for whose answer the system waits longer.
        var isLast = false
    }

    var onOrphanCompletion: (@Sendable () -> Void)?
    private let lock = NSLock()
    private var _pieces: [Piece] = []
    private var _creates = 0
    private var lastPieces: Set<URL> = []
    private var _latest: (url: URL, size: Int64)?
    private var _refused = 0
    private var _metadata: [String: String] = [:]
    /// What came with the upload made last. A server that `namesFiles` says it when asked for the upload.
    var metadata: [String: String] { lock.withLock { _metadata } }
    var namesFiles = false
    /// Making a new upload fails while this is set.
    var refusesCreate = false
    /// The server says that the video has its file already.
    var createIsConflict = false
    /// How many were refused.
    var refused: Int { lock.withLock { _refused } }
    /// The upload made last, and the size of its file.
    var latest: (url: URL, size: Int64)? { lock.withLock { _latest } }
    func stored(_ name: String) -> Int64? { lock.withLock { stored.first { $0.key.lastPathComponent == name }?.value } }
    private var _running = 0
    private var _mostAtOnce = 0
    private var stored: [URL: Int64] = [:]
    /// No internet for the question where the upload is.
    var isUnreachable = false
    /// A piece that is sent while the server loses something is answered with what is left.
    var answersLess = false
    /// What the server has of a piece whose answer was lost.
    var onLost: (@Sendable (Piece) -> Int64)?
    let onSend: @Sendable (Piece, @Sendable (Int64) -> Void) async throws -> Void

    init(onSend: @escaping @Sendable (Piece, @Sendable (Int64) -> Void) async throws -> Void = { _, _ in }) {
        self.onSend = onSend
    }

    /// The server has less than it said: it lost something.
    func lose(downTo offset: Int64) { lock.withLock { for url in stored.keys { stored[url] = min(offset, stored[url]!) } } }

    var pieces: [Piece] { lock.withLock { _pieces } }
    var creates: Int { lock.withLock { _creates } }
    var mostAtOnce: Int { lock.withLock { _mostAtOnce } }

    func create(endpoint: URL, headers: [String: String], size: Int64, metadata: [String: String]) async throws -> URL {
        if refusesCreate {
            lock.withLock { _refused += 1 }
            throw URLError(.cannotConnectToHost)
        }
        if createIsConflict { throw CoreError.http(status: 409) }
        return lock.withLock {
            _creates += 1
            let url = endpoint.appending(path: "upload-\(_creates)")
            _latest = (url, size)
            _metadata = metadata
            return url
        }
    }
    func offset(of url: URL, headers: [String: String]) async throws -> Int64 {
        if isUnreachable { throw URLError(.notConnectedToInternet) }
        return lock.withLock { stored[url] ?? 0 }
    }
    func sendLast(
        chunk file: URL, to url: URL, offset: Int64, headers: [String: String], progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> Int64 {
        lock.withLock { _ = lastPieces.insert(file) }
        return try await send(chunk: file, to: url, offset: offset, headers: headers, progress: progress)
    }
    func send(
        chunk file: URL, to url: URL, offset: Int64, headers: [String: String], progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> Int64 {
        let size = ((try? FileManager.default.attributesOfItem(atPath: file.path)[.size]) as? NSNumber)?.int64Value ?? 0
        let piece = lock.withLock { () -> Piece in
            let piece = Piece(
                number: _pieces.count + 1, offset: offset, size: size, file: file, url: url,
                isLast: lastPieces.remove(file) != nil)
            _pieces.append(piece)
            _running += 1
            _mostAtOnce = max(_mostAtOnce, _running)
            return piece
        }
        defer { lock.withLock { _running -= 1 } }
        let before = lock.withLock { stored[url] ?? 0 }
        do {
            try await onSend(piece, progress)
        } catch {
            if let onLost { lock.withLock { stored[url] = onLost(piece) } }
            throw error
        }
        return lock.withLock {
            if answersLess, let left = stored[url], left < before { return left }
            stored[url] = offset + size
            return offset + size
        }
    }
}

enum SlowUploads {
    static func store() -> UploadStore {
        let home = FileManager.default.temporaryDirectory.appending(path: "slow-\(UUID().uuidString)")
        return UploadStore(url: home.appending(path: "uploads.json"))
    }

    /// Its own memory of the line, so no test learns from another one's breaks.
    static func defaults() -> UserDefaults { UserDefaults(suiteName: "slow-\(UUID().uuidString)") ?? .standard }

    /// A file whose bytes are all different places apart, so a piece at the wrong place changes the hash.
    static func file(bytes: Int) throws -> URL {
        var state: UInt64 = 88_172_645_463_325_252
        var data = Data(capacity: bytes + 8)
        while data.count < bytes {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            withUnsafeBytes(of: state) { data.append(contentsOf: $0) }
        }
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
        try data.prefix(bytes).write(to: url)
        return url
    }

    static func job(_ file: URL, title: String = "Clip", settings: UploadSettings = UploadSettings()) -> UploadJob {
        let size = ((try? FileManager.default.attributesOfItem(atPath: file.path)[.size]) as? NSNumber)?.int64Value ?? 0
        return UploadJob(
            batchID: UUID(), index: 0, file: file, ownsFile: true, fileSize: size, mimeType: "video/mp4", title: title,
            settings: settings, channelID: "c1", accountID: "a1")
    }

    static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String($0, radix: 16) }.joined(separator: "-") }
}

@MainActor
func settled(_ queue: UploadQueue, within limit: Duration = .seconds(100)) async throws {
    let end = ContinuousClock.now + limit
    while ContinuousClock.now < end {
        if !queue.jobs.contains(where: { $0.state == .waiting || $0.isActive }) { return }
        try await Task.sleep(for: .milliseconds(10))
    }
}
