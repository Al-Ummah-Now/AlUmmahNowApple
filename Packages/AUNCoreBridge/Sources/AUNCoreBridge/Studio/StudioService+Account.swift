import Foundation

/// Default `accountID:` overloads forward to the account-implicit methods so fixtures and test stubs keep conforming
/// without boilerplate, while `NativeStudioService` verifies the active account and token before sending.
extension StudioServicing {
    public func reportUploadFailure(videoID: String, reason: String, channelID: String, accountID: String?) async throws {}
    public func uploadFinishBy(videoID: String, channelID: String, accountID: String?) async throws -> UploadFinishBy {
        UploadFinishBy(date: nil)
    }
    public func reprocessVideo(_ id: String, channelID: String, accountID: String?) async throws -> ReprocessOutcome { .skipped }
    public func publishNow(_ id: String, channelID: String, accountID: String?) async throws {}
    public func channels(accountID: String?) async throws -> [StudioChannel] { try await channels() }

    public func playlists(channelID: String, accountID: String?) async throws -> [StudioPlaylist] {
        try await playlists(channelID: channelID)
    }

    public func initiateUpload(_ upload: UploadInitiation, channelID: String, accountID: String?) async throws -> UploadTicket {
        try await initiateUpload(upload, channelID: channelID)
    }

    public func resumeUpload(videoID: String, channelID: String, accountID: String?) async throws -> UploadTicket {
        try await resumeUpload(videoID: videoID, channelID: channelID)
    }

    public func completeUpload(videoID: String, fileSize: Int64, channelID: String, accountID: String?) async throws {
        try await completeUpload(videoID: videoID, fileSize: fileSize, channelID: channelID)
    }

    public func setLanguage(_ language: VideoLanguage, videoID: String, channelID: String, accountID: String?) async throws {
        try await setLanguage(language, videoID: videoID, channelID: channelID)
    }

    public func addToPlaylists(
        _ playlistIDs: [String], videoID: String, orderKey: String, channelID: String, accountID: String?
    ) async throws {
        try await addToPlaylists(playlistIDs, videoID: videoID, orderKey: orderKey, channelID: channelID)
    }

    public func schedule(videoID: String, at date: Date, timeZone: TimeZone, channelID: String, accountID: String?) async throws {
        try await schedule(videoID: videoID, at: date, timeZone: timeZone, channelID: channelID)
    }

    public func content(channelID: String, query: ContentQuery, cursor: String?, accountID: String?) async throws -> ContentPage {
        try await content(channelID: channelID, query: query, cursor: cursor)
    }

    public func contentCounts(channelID: String, accountID: String?) async throws -> ContentCounts {
        try await contentCounts(channelID: channelID)
    }

    /// A service that only counts statuses is an older server: no Needs attention, no duplicates count.
    public func contentSummary(channelID: String, accountID: String?) async throws -> ContentSummary {
        ContentSummary(counts: try await contentCounts(channelID: channelID, accountID: accountID))
    }

    public func updateVideo(_ id: String, _ edit: VideoEdit, channelID: String, accountID: String?) async throws {
        try await updateVideo(id, edit, channelID: channelID)
    }

    public func deleteVideos(_ ids: [String], channelID: String, accountID: String?) async throws -> BulkResult {
        try await deleteVideos(ids, channelID: channelID)
    }

    public func bulkUpdate(_ ids: [String], _ changes: BulkChanges, channelID: String, accountID: String?) async throws
        -> BulkResult
    {
        try await bulkUpdate(ids, changes, channelID: channelID)
    }

    public func bulkSchedule(
        _ ids: [String], startAt: Date, intervalMinutes: Int, timeZone: TimeZone, accountID: String?
    ) async throws -> BulkResult {
        try await bulkSchedule(ids, startAt: startAt, intervalMinutes: intervalMinutes, timeZone: timeZone)
    }

    public func addToPlaylist(_ playlistID: String, videoIDs: [String], channelID: String, accountID: String?) async throws {
        try await addToPlaylist(playlistID, videoIDs: videoIDs, channelID: channelID)
    }

    public func deletedVideos(channelID: String, cursor: String?, accountID: String?) async throws -> (
        items: [DeletedVideo], cursor: String?
    ) {
        try await deletedVideos(channelID: channelID, cursor: cursor)
    }

    public func restoreVideos(_ ids: [String], accountID: String?) async throws -> BulkResult {
        try await restoreVideos(ids)
    }

    public func purgeVideos(_ ids: [String], accountID: String?) async throws -> BulkResult {
        try await purgeVideos(ids)
    }

    public func channelStats(channelID: String, period: DateInterval, accountID: String?) async throws -> ChannelStats {
        try await channelStats(channelID: channelID, period: period)
    }

    public func channelDays(channelID: String, period: DateInterval, accountID: String?) async throws -> ChannelStats {
        try await channelStats(channelID: channelID, period: period, accountID: accountID)
    }

    public func topVideos(
        channelID: String, period: DateInterval, limit: Int, accountID: String?
    ) async throws -> [VideoStats] {
        let stats = try await channelStats(channelID: channelID, period: period, accountID: accountID)
        return Array(stats.topVideos.prefix(limit))
    }

    public func videoStats(videoID: String, period: DateInterval, accountID: String?) async throws -> VideoStats {
        try await videoStats(videoID: videoID, period: period)
    }

    public func creatorAccess(accountID: String?) async throws -> CreatorAccess { try await creatorAccess() }

    public func acceptCreatorTerms(version: String, accountID: String?) async throws {
        try await acceptCreatorTerms(version: version)
    }

    public func features(channelID: String?, accountID: String?) async throws -> UserFeatures {
        try await features(channelID: channelID)
    }
}

extension NativeStudioService {
    /// The create response omits the role. The account making this request is the owner.
    public func createChannel(name: String, accountID: String) async throws -> StudioChannel {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw CoreError.invalid("name") }
        let data = try await client.sendRaw(
            .post, "/api/channels", body: ["name": name], accountID: accountID, idempotencyKey: UUID())
        guard var channel = try? StudioHTTPClient.decoder.decode(CreatedChannel.self, from: data).channel,
            !channel.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw CoreError.decoding }
        channel.role = .owner
        if channel.name.isEmpty { channel.name = name }
        return channel
    }

    private struct CreatedChannel: Decodable {
        let channel: StudioChannel

        private enum Keys: CodingKey { case result, data, channel }

        init(from decoder: any Decoder) throws {
            let root = try decoder.container(keyedBy: Keys.self)
            let result =
                try root.contains(.result)
                ? root.superDecoder(forKey: .result)
                : root.contains(.data) ? root.superDecoder(forKey: .data) : decoder
            let body = try result.container(keyedBy: Keys.self)
            channel = try body.decodeIfPresent(StudioChannel.self, forKey: .channel) ?? StudioChannel(from: result)
        }
    }
}
