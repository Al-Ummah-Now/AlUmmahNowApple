import Foundation

public struct UploadAlreadyCompleted: Error, Equatable { public init() {} }

/// The 409s of an upload's requests, known by the server's `code`: its `error` can be a sentence.
extension Refusal {
    /// Something else is changing the video at this moment; the same request works a little later.
    public static let jobInProgress = "job_in_progress"
    /// The video has its publish time, is public already, or waits for its premiere.
    public static let publishIsSet: Set<String> = ["SCH004", "SCH005", "premiere_scheduled"]
    /// The server does not take this publish time (400): it is past or less than 5 minutes ahead, or wrong in another way.
    public static let badPublishTime = "SCH001"
}

/// Creator Studio calls to api-videos, the same routes the web Studio uses. Every call acts as the active account.
public protocol StudioServicing: Sendable {
    /// Channels the person owns or helps run, owned first (`GET /api/channels/access`).
    func channels() async throws -> [StudioChannel]
    func channels(accountID: String?) async throws -> [StudioChannel]
    func createChannel(name: String, accountID: String) async throws -> StudioChannel
    /// A channel's playlists, private ones included for its owner.
    func playlists(channelID: String) async throws -> [StudioPlaylist]
    func playlists(channelID: String, accountID: String?) async throws -> [StudioPlaylist]

    func reportUploadFailure(videoID: String, reason: String, channelID: String, accountID: String?) async throws

    // MARK: Upload (initiate → TUS through the api-videos proxy → complete)
    func initiateUpload(_ upload: UploadInitiation, channelID: String) async throws -> UploadTicket
    func initiateUpload(_ upload: UploadInitiation, channelID: String, accountID: String?) async throws -> UploadTicket
    /// A new TUS session for an unfinished upload (`GET /api/videos/upload/resume/:id`).
    func resumeUpload(videoID: String, channelID: String) async throws -> UploadTicket
    func resumeUpload(videoID: String, channelID: String, accountID: String?) async throws -> UploadTicket
    /// The last day to finish an unfinished upload (`GET /api/videos/:id/upload-status`).
    func uploadFinishBy(videoID: String, channelID: String, accountID: String?) async throws -> UploadFinishBy
    func completeUpload(videoID: String, fileSize: Int64, channelID: String) async throws
    func completeUpload(videoID: String, fileSize: Int64, channelID: String, accountID: String?) async throws
    /// The TUS endpoint and the headers every TUS request needs (a fresh bearer token).
    func tusEndpoint() async throws -> (url: URL, headers: [String: String])
    /// Sets the language, which initiate does not take.
    func setLanguage(_ language: VideoLanguage, videoID: String, channelID: String) async throws
    func setLanguage(_ language: VideoLanguage, videoID: String, channelID: String, accountID: String?) async throws
    /// Queues the new video for these playlists, in batch order.
    func addToPlaylists(_ playlistIDs: [String], videoID: String, orderKey: String, channelID: String) async throws
    func addToPlaylists(_ playlistIDs: [String], videoID: String, orderKey: String, channelID: String, accountID: String?)
        async throws
    func schedule(videoID: String, at date: Date, timeZone: TimeZone, channelID: String) async throws
    func schedule(videoID: String, at date: Date, timeZone: TimeZone, channelID: String, accountID: String?) async throws

    // MARK: Content (the web Studio's Videos tab)
    func content(channelID: String, query: ContentQuery, cursor: String?) async throws -> ContentPage
    func content(channelID: String, query: ContentQuery, cursor: String?, accountID: String?) async throws -> ContentPage
    func contentCounts(channelID: String) async throws -> ContentCounts
    func contentCounts(channelID: String, accountID: String?) async throws -> ContentCounts
    /// Counts per status plus Needs attention and duplicates, where the server has them.
    func contentSummary(channelID: String, accountID: String?) async throws -> ContentSummary
    /// One video as its editor shows it, whichever of the account's channels it is in.
    func video(_ id: String, accountID: String?) async throws -> StudioVideo
    func updateVideo(_ id: String, _ edit: VideoEdit, channelID: String) async throws
    func updateVideo(_ id: String, _ edit: VideoEdit, channelID: String, accountID: String?) async throws
    /// Processes a failed video again from its stored original (needs `video.upload`).
    func reprocessVideo(_ id: String, channelID: String, accountID: String?) async throws -> ReprocessOutcome
    /// Publishes a video whose scheduled publish failed (needs `video.schedule`).
    func publishNow(_ id: String, channelID: String, accountID: String?) async throws
    /// Soft delete: hidden at once, restorable for 30 days from Recently deleted.
    /// `bulk-delete` and `bulk-update` take the `channelId` header, as the web sends it (bulk-delete requires it).
    func deleteVideos(_ ids: [String], channelID: String) async throws -> BulkResult
    func deleteVideos(_ ids: [String], channelID: String, accountID: String?) async throws -> BulkResult
    func bulkUpdate(_ ids: [String], _ changes: BulkChanges, channelID: String) async throws -> BulkResult
    func bulkUpdate(_ ids: [String], _ changes: BulkChanges, channelID: String, accountID: String?) async throws -> BulkResult
    func bulkSchedule(_ ids: [String], startAt: Date, intervalMinutes: Int, timeZone: TimeZone) async throws -> BulkResult
    func bulkSchedule(_ ids: [String], startAt: Date, intervalMinutes: Int, timeZone: TimeZone, accountID: String?)
        async throws -> BulkResult
    func addToPlaylist(_ playlistID: String, videoIDs: [String], channelID: String) async throws
    func addToPlaylist(_ playlistID: String, videoIDs: [String], channelID: String, accountID: String?) async throws
    func deletedVideos(channelID: String, cursor: String?) async throws -> (items: [DeletedVideo], cursor: String?)
    func deletedVideos(channelID: String, cursor: String?, accountID: String?) async throws
        -> (items: [DeletedVideo], cursor: String?)
    func restoreVideos(_ ids: [String]) async throws -> BulkResult
    func restoreVideos(_ ids: [String], accountID: String?) async throws -> BulkResult
    /// "Delete permanently": queued for the next hourly cleanup.
    func purgeVideos(_ ids: [String]) async throws -> BulkResult
    func purgeVideos(_ ids: [String], accountID: String?) async throws -> BulkResult

    // MARK: Analytics
    func channelStats(channelID: String, period: DateInterval) async throws -> ChannelStats
    func channelStats(channelID: String, period: DateInterval, accountID: String?) async throws -> ChannelStats
    /// The daily numbers alone, without the lifetime view total: a cheaper read for the server.
    func channelDays(channelID: String, period: DateInterval, accountID: String?) async throws -> ChannelStats
    /// The videos most watched in the period, with their views and watch time in it.
    func topVideos(channelID: String, period: DateInterval, limit: Int, accountID: String?) async throws -> [VideoStats]
    func videoStats(videoID: String, period: DateInterval) async throws -> VideoStats
    func videoStats(videoID: String, period: DateInterval, accountID: String?) async throws -> VideoStats

    // Creator tier and account state
    func creatorAccess() async throws -> CreatorAccess
    func creatorAccess(accountID: String?) async throws -> CreatorAccess
    /// Records acceptance of the Terms of Service and Community Guidelines (`POST /api/me/creator/terms`) for the version shown.
    func acceptCreatorTerms(version: String) async throws
    func acceptCreatorTerms(version: String, accountID: String?) async throws
    /// Which features this person sees (`GET /api/me/features`); with a channel, judged by that channel's owner's tier
    /// and the person's role there.
    func features(channelID: String?) async throws -> UserFeatures
    func features(channelID: String?, accountID: String?) async throws -> UserFeatures

    // MARK: Comments
    /// The newest comments waiting for review and their total (needs `comment.moderate` on the channel).
    func heldComments(channelID: String, limit: Int, accountID: String) async throws -> HeldComments
    func moderateHeldComment(_ comment: HeldComment, action: HeldCommentModeration, channelID: String, accountID: String)
        async throws
    func reportHeldComment(id: String, reason: CommentReportReason, description: String?, accountID: String) async throws
    func hideCommentAuthor(userID: String, channelID: String, accountID: String) async throws
}

extension StudioServicing {
    public func createChannel(name: String, accountID: String) async throws -> StudioChannel { throw CoreError.featureOff }

    public func video(_ id: String, accountID: String?) async throws -> StudioVideo { throw CoreError.notFound }

    /// Services that cannot tell allow everything; the server still refuses with a code.
    public func creatorAccess() async throws -> CreatorAccess { CreatorAccess(termsAccepted: true) }
    public func acceptCreatorTerms(version: String) async throws {}
    /// Services that cannot tell show nothing gated (fail closed).
    public func features(channelID: String?) async throws -> UserFeatures { .none }
    /// Services without the comments routes answer "not found".
    public func heldComments(channelID: String, limit: Int, accountID: String) async throws -> HeldComments {
        throw CoreError.notFound
    }
    public func moderateHeldComment(_ comment: HeldComment, action: HeldCommentModeration, channelID: String, accountID: String)
        async throws
    {
        throw CoreError.notFound
    }
    public func reportHeldComment(id: String, reason: CommentReportReason, description: String?, accountID: String) async throws {
        throw CoreError.notFound
    }
    public func hideCommentAuthor(userID: String, channelID: String, accountID: String) async throws { throw CoreError.notFound }
}

/// api-videos over URLSession with the active account's bearer token.
public struct NativeStudioService: StudioServicing {
    let client: StudioHTTPClient

    /// `proofs` attaches `X-AUN-Native-Proof` to writes when attestation is on (App Attest on iOS); nil sends none.
    public init(
        baseURL: URL, accounts: any AccountServicing, session: URLSession = .shared, proofs: (any NativeProofProviding)? = nil
    ) {
        client = StudioHTTPClient(baseURL: baseURL, accounts: accounts, session: session, proofs: proofs)
    }

    struct DataEnvelope<T: Decodable>: Decodable { let data: T }

    struct ResultEnvelope<T: Decodable>: Decodable { let result: T }
    struct PlaylistPage: Decodable {
        let data: [StudioPlaylist]
        let cursor: String?
    }

    public func channels() async throws -> [StudioChannel] { try await channels(accountID: nil) }

    public func channels(accountID: String?) async throws -> [StudioChannel] {
        try await client.send(.get, "/api/channels/access", accountID: accountID, as: DataEnvelope<[StudioChannel]>.self).data
    }

    struct CreatorEnvelope: Decodable {
        let data: CreatorAccess?
        let result: CreatorAccess?
    }

    public func creatorAccess() async throws -> CreatorAccess { try await creatorAccess(accountID: nil) }

    public func creatorAccess(accountID: String?) async throws -> CreatorAccess {
        let data = try await client.sendRaw(.get, "/api/me/creator", accountID: accountID)
        // The fields may sit at the top level or under `data`/`result`.
        if let envelope = try? StudioHTTPClient.decoder.decode(CreatorEnvelope.self, from: data),
            let access = envelope.data ?? envelope.result
        {
            return access
        }
        do {
            return try StudioHTTPClient.decoder.decode(CreatorAccess.self, from: data)
        } catch {
            throw CoreError.decoding
        }
    }

    private struct AcceptTermsBody: Encodable {
        let version: String
    }

    public func acceptCreatorTerms(version: String) async throws {
        try await acceptCreatorTerms(version: version, accountID: nil)
    }

    public func acceptCreatorTerms(version: String, accountID: String?) async throws {
        try await client.sendRaw(.post, "/api/me/creator/terms", body: AcceptTermsBody(version: version), accountID: accountID)
    }

    public func features(channelID: String?) async throws -> UserFeatures {
        try await features(channelID: channelID, accountID: nil)
    }

    public func features(channelID: String?, accountID: String?) async throws -> UserFeatures {
        let query = channelID.map { [URLQueryItem(name: "channelId", value: $0)] } ?? []
        return try await client.send(.get, "/api/me/features", query: query, accountID: accountID, as: UserFeatures.self)
    }

    struct HeldPage: Decodable {
        let items: [HeldComment]
        let total: Int?
    }

    static func checkedSegment(_ value: String) throws -> String {
        guard SafeInput.isSafePathSegment(value) else { throw CoreError.notFound }
        return value
    }

    public func heldComments(channelID: String, limit: Int, accountID: String) async throws -> HeldComments {
        let query = [URLQueryItem(name: "tab", value: "held"), URLQueryItem(name: "limit", value: String(limit))]
        let page = try await client.send(
            .get, "/api/channels/\(try Self.checkedSegment(channelID))/comments", query: query, channelID: channelID,
            accountID: accountID,
            as: HeldPage.self)
        return HeldComments(items: page.items, total: page.total ?? page.items.count)
    }

    public func playlists(channelID: String) async throws -> [StudioPlaylist] {
        try await playlists(channelID: channelID, accountID: nil)
    }

    public func playlists(channelID: String, accountID: String?) async throws -> [StudioPlaylist] {
        let safeChannel = try Self.checkedSegment(channelID)
        var all: [StudioPlaylist] = []
        var cursor: String?
        repeat {
            var query = [URLQueryItem(name: "limit", value: "100")]
            if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
            let page = try await client.send(
                .get, "/api/channels/\(safeChannel)/playlists", query: query, channelID: channelID, accountID: accountID,
                as: PlaylistPage.self)
            all += page.data
            // The last page has `"cursor": ""`; sending `cursor=` back is a 400.
            cursor = page.data.isEmpty || (page.cursor ?? "").isEmpty ? nil : page.cursor
        } while cursor != nil && all.count < 1000
        return all
    }

    public func initiateUpload(_ upload: UploadInitiation, channelID: String) async throws -> UploadTicket {
        try await initiateUpload(upload, channelID: channelID, accountID: nil)
    }

    public func initiateUpload(_ upload: UploadInitiation, channelID: String, accountID: String?) async throws -> UploadTicket {
        try await client.send(
            .post, "/api/videos/upload/initiate", channelID: channelID, body: upload, accountID: accountID,
            refusals: [Refusal.jobInProgress], as: ResultEnvelope<UploadTicket>.self
        ).result
    }

    public func resumeUpload(videoID: String, channelID: String) async throws -> UploadTicket {
        try await resumeUpload(videoID: videoID, channelID: channelID, accountID: nil)
    }

    public func resumeUpload(videoID: String, channelID: String, accountID: String?) async throws -> UploadTicket {
        try await client.send(
            .get, "/api/videos/upload/resume/\(try Self.checkedSegment(videoID))", channelID: channelID, accountID: accountID,
            refusals: [Refusal.jobInProgress], as: ResultEnvelope<UploadTicket>.self
        ).result
    }

    public func uploadFinishBy(videoID: String, channelID: String, accountID: String?) async throws -> UploadFinishBy {
        try await client.send(
            .get, "/api/videos/\(try Self.checkedSegment(videoID))/upload-status", channelID: channelID, accountID: accountID,
            as: ResultEnvelope<UploadFinishBy>.self
        ).result
    }

    public func reportUploadFailure(videoID: String, reason: String, channelID: String, accountID: String?) async throws {
        let path = "/api/videos/upload/failed/\(try Self.checkedSegment(videoID))"
        for delay in [0, 2, 10, 30] {
            try Task.checkCancellation()
            if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
            do {
                try await client.sendRaw(
                    .post, path, channelID: channelID, body: ["reason": String(reason.prefix(500))], accountID: accountID)
                return
            } catch {
                guard delay < 30 else { throw error }
                switch error {
                case CoreError.offline, is URLError: continue
                case CoreError.http(let status) where status >= 500 || [408, 429].contains(status): continue
                default: throw error
                }
            }
        }
    }

    private struct Complete: Encodable {
        let videoId: String
        let fileSize: Int64
    }

    public func completeUpload(videoID: String, fileSize: Int64, channelID: String) async throws {
        try await completeUpload(videoID: videoID, fileSize: fileSize, channelID: channelID, accountID: nil)
    }

    public func completeUpload(videoID: String, fileSize: Int64, channelID: String, accountID: String?) async throws {
        try await client.sendRaw(
            .post, "/api/videos/upload/complete", channelID: channelID,
            body: Complete(videoId: videoID, fileSize: fileSize), accountID: accountID, refusals: [Refusal.jobInProgress])
    }

    public func tusEndpoint() async throws -> (url: URL, headers: [String: String]) {
        guard let token = try await client.token(for: nil) else { throw CoreError.signInRequired }
        return (client.baseURL.appending(path: "/api/videos/tus"), ["Authorization": "Bearer \(token)"])
    }

    public func setLanguage(_ language: VideoLanguage, videoID: String, channelID: String) async throws {
        try await setLanguage(language, videoID: videoID, channelID: channelID, accountID: nil)
    }

    public func setLanguage(_ language: VideoLanguage, videoID: String, channelID: String, accountID: String?) async throws {
        try await client.sendRaw(
            .put, "/api/videos/\(try Self.checkedSegment(videoID))", channelID: channelID,
            body: ["language": language.rawValue], accountID: accountID, refusals: [Refusal.jobInProgress])
    }

    private struct PlaylistAdds: Encodable {
        let videoId: String
        let playlistIds: [String]
        let orderKey: String
    }

    public func addToPlaylists(_ playlistIDs: [String], videoID: String, orderKey: String, channelID: String) async throws {
        try await addToPlaylists(playlistIDs, videoID: videoID, orderKey: orderKey, channelID: channelID, accountID: nil)
    }

    public func addToPlaylists(
        _ playlistIDs: [String], videoID: String, orderKey: String, channelID: String, accountID: String?
    ) async throws {
        guard !playlistIDs.isEmpty else { return }
        try await client.sendRaw(
            .post, "/api/playlists/upload-adds", channelID: channelID,
            body: PlaylistAdds(videoId: videoID, playlistIds: playlistIDs, orderKey: orderKey), accountID: accountID,
            refusals: [Refusal.jobInProgress])
    }

    private struct Schedule: Encodable {
        let scheduledPublishDate: Date
        let timezone: String
    }

    public func schedule(videoID: String, at date: Date, timeZone: TimeZone, channelID: String) async throws {
        try await schedule(videoID: videoID, at: date, timeZone: timeZone, channelID: channelID, accountID: nil)
    }

    public func schedule(videoID: String, at date: Date, timeZone: TimeZone, channelID: String, accountID: String?) async throws {
        try await client.sendRaw(
            .post, "/api/videos/\(try Self.checkedSegment(videoID))/schedule", channelID: channelID,
            body: Schedule(scheduledPublishDate: date, timezone: timeZone.identifier), accountID: accountID,
            refusals: Refusal.publishIsSet.union([Refusal.jobInProgress, Refusal.badPublishTime]))
    }

    // MARK: Content

    struct Page<T: ServerRow>: Decodable {
        let items: [T]
        let cursor: String?
    }

    /// An empty cursor means the last page, as for playlists.
    static func nextCursor(_ cursor: String?) -> String? { (cursor ?? "").isEmpty ? nil : cursor }

    public func content(channelID: String, query: ContentQuery, cursor: String?) async throws -> ContentPage {
        try await content(channelID: channelID, query: query, cursor: cursor, accountID: nil)
    }

    public func content(channelID: String, query: ContentQuery, cursor: String?, accountID: String?) async throws -> ContentPage {
        var items = query.queryItems
        if let cursor = Self.nextCursor(cursor) { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        let page = try await client.send(
            .get, "/api/channels/\(try Self.checkedSegment(channelID))/content", query: items, channelID: channelID,
            accountID: accountID, as: ResultEnvelope<Page<StudioVideo>>.self
        ).result
        return ContentPage(items: page.items, cursor: Self.nextCursor(page.cursor))
    }

    public func video(_ id: String, accountID: String?) async throws -> StudioVideo {
        var video = try await client.send(
            .get, "/api/videos/\(try Self.checkedSegment(id))", query: [URLQueryItem(name: "for", value: "edit")],
            accountID: accountID, as: StudioVideo.self)
        // This route says why processing failed, and not that it was the upload, as the list does.
        if video.failureKind == nil, video.failureReason != nil { video.failureKind = "upload" }
        return video
    }

    private struct Counts: Decodable { let counts: [String: Int] }

    public func contentCounts(channelID: String) async throws -> ContentCounts {
        try await contentCounts(channelID: channelID, accountID: nil)
    }

    public func contentCounts(channelID: String, accountID: String?) async throws -> ContentCounts {
        try await contentSummary(channelID: channelID, accountID: accountID).counts
    }

    public func contentSummary(channelID: String, accountID: String?) async throws -> ContentSummary {
        let counts = try await client.send(
            .get, "/api/channels/\(try Self.checkedSegment(channelID))/content/summary", channelID: channelID,
            accountID: accountID, as: ResultEnvelope<Counts>.self
        ).result.counts
        return ContentSummary(raw: counts)
    }

    public func updateVideo(_ id: String, _ edit: VideoEdit, channelID: String) async throws {
        try await updateVideo(id, edit, channelID: channelID, accountID: nil)
    }

    public func updateVideo(_ id: String, _ edit: VideoEdit, channelID: String, accountID: String?) async throws {
        try await client.sendRaw(
            .put, "/api/videos/\(try Self.checkedSegment(id))", channelID: channelID, body: edit, accountID: accountID)
    }

    private struct Reprocessed: Decodable {
        struct Item: Decodable { let outcome: String }
        let results: [Item]
    }

    /// An outcome this app does not know yet reads as one the video could not take.
    public func reprocessVideo(_ id: String, channelID: String, accountID: String?) async throws -> ReprocessOutcome {
        let reply = try await client.send(
            .post, "/api/channels/\(try Self.checkedSegment(channelID))/content/reprocess", channelID: channelID,
            body: ["videoId": id], accountID: accountID, as: ResultEnvelope<Reprocessed>.self
        ).result
        return reply.results.first.flatMap { ReprocessOutcome(rawValue: $0.outcome) } ?? .skipped
    }

    public func publishNow(_ id: String, channelID: String, accountID: String?) async throws {
        try await client.sendRaw(
            .post, "/api/videos/\(try Self.checkedSegment(id))/publish-now", channelID: channelID, accountID: accountID)
    }

    private struct BulkBody: Decodable {
        struct Item: Decodable {
            let videoId: String
            let success: Bool
            let error: String?
        }
        let results: [Item]
    }

    private struct IDs: Encodable { let videoIds: [String] }

    /// Restore, purge and schedule check each video's own channel and take no `channelId` header, as on the web.
    private func bulk(_ path: String, _ body: some Encodable, channelID: String? = nil, accountID: String? = nil) async throws
        -> BulkResult
    {
        let reply = try await client.send(
            .post, path, channelID: channelID, body: body, accountID: accountID, as: BulkBody.self)
        return BulkResult(items: reply.results.map { .init(videoID: $0.videoId, success: $0.success, error: $0.error) })
    }

    public func deleteVideos(_ ids: [String], channelID: String) async throws -> BulkResult {
        try await deleteVideos(ids, channelID: channelID, accountID: nil)
    }

    public func deleteVideos(_ ids: [String], channelID: String, accountID: String?) async throws -> BulkResult {
        try await bulk("/api/videos/bulk-delete", IDs(videoIds: ids), channelID: channelID, accountID: accountID)
    }

    private struct BulkUpdate: Encodable {
        let videoIds: [String]
        let changes: BulkChanges
    }

    public func bulkUpdate(_ ids: [String], _ changes: BulkChanges, channelID: String) async throws -> BulkResult {
        try await bulkUpdate(ids, changes, channelID: channelID, accountID: nil)
    }

    public func bulkUpdate(_ ids: [String], _ changes: BulkChanges, channelID: String, accountID: String?) async throws
        -> BulkResult
    {
        try await bulk(
            "/api/videos/bulk-update", BulkUpdate(videoIds: ids, changes: changes), channelID: channelID, accountID: accountID)
    }

    private struct BulkSchedule: Encodable {
        let videoIds: [String]
        let startAt: Date
        let intervalMinutes: Int
        let timezone: String
    }

    public func bulkSchedule(_ ids: [String], startAt: Date, intervalMinutes: Int, timeZone: TimeZone) async throws
        -> BulkResult
    {
        try await bulkSchedule(ids, startAt: startAt, intervalMinutes: intervalMinutes, timeZone: timeZone, accountID: nil)
    }

    public func bulkSchedule(
        _ ids: [String], startAt: Date, intervalMinutes: Int, timeZone: TimeZone, accountID: String?
    ) async throws -> BulkResult {
        try await bulk(
            "/api/videos/bulk-schedule",
            BulkSchedule(videoIds: ids, startAt: startAt, intervalMinutes: intervalMinutes, timezone: timeZone.identifier),
            accountID: accountID)
    }

    public func addToPlaylist(_ playlistID: String, videoIDs: [String], channelID: String) async throws {
        try await addToPlaylist(playlistID, videoIDs: videoIDs, channelID: channelID, accountID: nil)
    }

    public func addToPlaylist(_ playlistID: String, videoIDs: [String], channelID: String, accountID: String?) async throws {
        try await client.sendRaw(
            .post, "/api/playlists/\(try Self.checkedSegment(playlistID))/videos/bulk", channelID: channelID,
            body: IDs(videoIds: videoIDs), accountID: accountID)
    }

    public func deletedVideos(channelID: String, cursor: String?) async throws -> (items: [DeletedVideo], cursor: String?) {
        try await deletedVideos(channelID: channelID, cursor: cursor, accountID: nil)
    }

    public func deletedVideos(channelID: String, cursor: String?, accountID: String?) async throws -> (
        items: [DeletedVideo], cursor: String?
    ) {
        var query: [URLQueryItem] = []
        if let cursor = Self.nextCursor(cursor) { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        let page = try await client.send(
            .get, "/api/channels/\(try Self.checkedSegment(channelID))/content/deleted", query: query, channelID: channelID,
            accountID: accountID, as: ResultEnvelope<Page<DeletedVideo>>.self
        ).result
        return (page.items, Self.nextCursor(page.cursor))
    }

    public func restoreVideos(_ ids: [String]) async throws -> BulkResult { try await restoreVideos(ids, accountID: nil) }

    public func restoreVideos(_ ids: [String], accountID: String?) async throws -> BulkResult {
        try await bulk("/api/videos/bulk-restore", IDs(videoIds: ids), accountID: accountID)
    }

    public func purgeVideos(_ ids: [String]) async throws -> BulkResult { try await purgeVideos(ids, accountID: nil) }

    public func purgeVideos(_ ids: [String], accountID: String?) async throws -> BulkResult {
        try await bulk("/api/videos/bulk-purge", IDs(videoIds: ids), accountID: accountID)
    }

    // MARK: Analytics (raw objects, no envelope)

    func range(_ period: DateInterval) -> [URLQueryItem] {
        [
            URLQueryItem(name: "dateFrom", value: period.start.ISO8601Format()),
            URLQueryItem(name: "dateTo", value: period.end.ISO8601Format()),
        ]
    }

    public func channelStats(channelID: String, period: DateInterval) async throws -> ChannelStats {
        try await channelStats(channelID: channelID, period: period, accountID: nil)
    }

    public func channelStats(channelID: String, period: DateInterval, accountID: String?) async throws -> ChannelStats {
        try await client.send(
            .get, "/api/analytics/channels/\(try Self.checkedSegment(channelID))", query: range(period), accountID: accountID,
            as: ChannelStats.self)
    }

    public func channelDays(channelID: String, period: DateInterval, accountID: String?) async throws -> ChannelStats {
        try await client.send(
            .get, "/api/analytics/channels/\(try Self.checkedSegment(channelID))",
            query: range(period) + [URLQueryItem(name: "includeLifetime", value: "false")], accountID: accountID,
            as: ChannelStats.self)
    }

    public func topVideos(
        channelID: String, period: DateInterval, limit: Int, accountID: String?
    ) async throws -> [VideoStats] {
        try await client.send(
            .get, "/api/channels/\(try Self.checkedSegment(channelID))/analytics/top-content",
            query: range(period) + [URLQueryItem(name: "limit", value: String(limit))], accountID: accountID,
            as: ResultEnvelope<Page<VideoStats>>.self
        ).result.items
    }

    public func videoStats(videoID: String, period: DateInterval) async throws -> VideoStats {
        try await videoStats(videoID: videoID, period: period, accountID: nil)
    }

    public func videoStats(videoID: String, period: DateInterval, accountID: String?) async throws -> VideoStats {
        try await client.send(
            .get, "/api/analytics/videos/\(try Self.checkedSegment(videoID))", query: range(period), accountID: accountID,
            as: VideoStats.self)
    }
}
