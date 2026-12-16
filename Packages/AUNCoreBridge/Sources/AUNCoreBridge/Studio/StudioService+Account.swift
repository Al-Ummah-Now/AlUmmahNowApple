import Foundation

/// Default `accountID:` overloads forward to the account-implicit methods so fixtures and test stubs keep conforming
/// without boilerplate, while `NativeStudioService` verifies the active account and token before sending.
extension StudioServicing {
    public func reportUploadFailure(videoID: String, reason: String, channelID: String, accountID: String?) async throws {}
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
