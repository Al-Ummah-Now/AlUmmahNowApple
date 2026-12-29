import AUNCoreBridge
import Foundation

@testable import AUNStudio

/// Records what the queue asks Studio for, so a re-upload can be told from a new upload.
actor ReuploadStudio: StudioServicing {
    var calls: [String] = []
    var reportReasons: [String] = []
    var rejectReport = false
    func rejectReports() { rejectReport = true }
    var holdReport = false
    func setHoldReport(_ held: Bool) { holdReport = held }
    var completed = false
    func markCompleted() { completed = true }
    let earlier: (id: String, size: Int64?)?
    private let name: String?
    private let hash: String?

    /// `name` and `hash`: what the server says of the earlier upload's file.
    init(earlier: (id: String, size: Int64?)? = nil, name: String? = "khutbah.mp4", hash: String? = nil) {
        self.earlier = earlier
        self.name = name
        self.hash = hash
    }

    func channels() async throws -> [StudioChannel] { FixtureStudioService.channels }
    func playlists(channelID: String) async throws -> [StudioPlaylist] { [] }
    func initiateUpload(_ upload: UploadInitiation, channelID: String) async throws -> UploadTicket {
        calls.append("initiate")
        return UploadTicket(videoID: "new", tusSessionID: "s", chunkSize: 1 << 20)
    }
    func resumeUpload(videoID: String, channelID: String) async throws -> UploadTicket {
        calls.append("resume:\(videoID)")
        if completed { throw UploadAlreadyCompleted() }
        var ticket = UploadTicket(
            videoID: videoID, tusSessionID: "s2", chunkSize: 1 << 20, tusUploadID: earlier?.id,
            tusUploadFileSize: earlier?.size)
        guard earlier != nil else { return ticket }
        ticket.tusUploadFileName = name
        ticket.tusUploadFileHash = hash
        return ticket
    }
    func reportUploadFailure(videoID: String, reason: String, channelID: String, accountID: String?) async throws {
        reportReasons.append(reason)
        if rejectReport { throw CoreError.offline }
        calls.append("failed:\(videoID)")
        while holdReport && !Task.isCancelled { try await Task.sleep(for: .milliseconds(10)) }
    }
    func completeUpload(videoID: String, fileSize: Int64, channelID: String) async throws {
        calls.append("complete:\(videoID):\(fileSize)")
    }
    func tusEndpoint() async throws -> (url: URL, headers: [String: String]) {
        (URL(string: "https://fixtures.invalid/api/videos/tus")!, [:])
    }
    func setLanguage(_ language: VideoLanguage, videoID: String, channelID: String) async throws {}
    func addToPlaylists(_ playlistIDs: [String], videoID: String, orderKey: String, channelID: String) async throws {}
    func schedule(videoID: String, at date: Date, timeZone: TimeZone, channelID: String) async throws {
        calls.append("schedule:" + videoID)
    }
}

/// Accepts every chunk and records which uploads were created or asked about.
final class RecordingTransfer: TUSTransferring, @unchecked Sendable {
    var onOrphanCompletion: (@Sendable () -> Void)?
    private let lock = NSLock()
    private var _log: [String] = []
    var onOffset: (@Sendable () async throws -> Void)?
    let stale: Bool
    init(stale: Bool = false) { self.stale = stale }
    var log: [String] { lock.withLock { _log } }

    func create(endpoint: URL, headers: [String: String], size: Int64, metadata: [String: String]) async throws -> URL {
        lock.withLock { _log.append("create:\(metadata["videoId"] ?? "")") }
        if stale && log.count == 1 { throw CoreError.notFound }
        return endpoint.appending(path: "fresh")
    }
    func offset(of url: URL, headers: [String: String]) async throws -> Int64 {
        lock.withLock { _log.append("offset:\(url.lastPathComponent)") }
        try await onOffset?()
        return 0
    }
    func send(
        chunk file: URL, to url: URL, offset: Int64, headers: [String: String],
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> Int64 {
        let size = ((try? FileManager.default.attributesOfItem(atPath: file.path())[.size]) as? NSNumber)?.int64Value ?? 0
        progress(size)
        return offset + size
    }
}

/// The queue never calls these.
extension ReuploadStudio {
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
