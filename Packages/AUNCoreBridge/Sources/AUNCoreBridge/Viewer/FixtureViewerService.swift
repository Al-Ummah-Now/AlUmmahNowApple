import Foundation

/// The signed-in viewer's likes, subscriptions, reports and library in memory, for UI tests, snapshots and previews.
/// One store answers both protocols, so a like on the watch page is in Liked videos and a subscription is in
/// Subscriptions, as on the site. The channel is the fixture channel.
public actor FixtureViewerService: EngagementServicing, LibraryServicing {
    public struct Report: Hashable, Sendable {
        public var target: ReportTarget
        public var id: String
        public var reason: ReportReason
        public var details: String?
    }

    private var liked: [String] = []
    private var likes: [String: Int] = [:]
    private var subscribed: [String: Bool] = [:]
    private var bells: [String: BellLevel] = [:]
    public private(set) var reports: [Report] = []
    private var playlists: [ViewerPlaylist]
    private var watchLaterIDs: [String] = []
    private var historyEntries: [HistoryEntry]
    private var paused = false
    private var nextPlaylist = 1
    private let failing: Bool
    private let now: Date

    /// `failing`: every write is refused as if offline. `seeded`: a playlist and three watched videos to start with.
    public init(
        failing: Bool = false, seeded: Bool = true, now: Date = Date(), additionalPlaylist: Bool = false
    ) {
        self.failing = failing
        self.now = now
        let videos = FixtureCatalogService.videos
        playlists =
            seeded
            ? [
                ViewerPlaylist(
                    id: "fixture-playlist-friday", title: "Friday reminders",
                    titleLocalized: LocalizedText(en: "Friday reminders", ar: "تذكيرات الجمعة"),
                    videoIDs: videos.prefix(2).map(\.id), visibility: .private, dateModified: now)
            ] : []
        if additionalPlaylist {
            playlists.append(
                ViewerPlaylist(
                    id: "fixture-playlist-ramadan", title: "Ramadan nights",
                    titleLocalized: LocalizedText(en: "Ramadan nights", ar: "ليالي رمضان"),
                    videoIDs: [videos[4].id], visibility: .private, dateModified: now))
        }
        historyEntries =
            seeded
            ? videos.prefix(3).enumerated().map { index, video in
                HistoryEntry(
                    videoID: video.id, title: video.title, titleLocalized: video.titleLocalized,
                    thumbnailURL: video.thumbnailURL, durationSeconds: video.durationSeconds,
                    channelName: video.channelName, lastWatchedAt: now.addingTimeInterval(-Double(index + 1) * 3_600),
                    percentageWatched: [40, 100, 15][index])
            } : []
    }

    private func write() throws { if failing { throw CoreError.offline } }

    private static func video(_ id: String) -> Video? { FixtureCatalogService.videos.first { $0.id == id } }

    // MARK: Engagement

    private static func baseLikes(_ videoID: String) -> Int {
        FixtureLibrary.items.first { $0.viewerID == videoID }?.likes ?? 128
    }

    public func channel(id: String) -> ChannelSummary {
        ChannelSummary(
            id: id, name: FixtureLibrary.channelName.en ?? "", nameLocalized: FixtureLibrary.channelName,
            handle: AppBrand.current.urlSchemes.viewer, subscribersCount: subscription(channelID: id).subscriberCount)
    }

    public func engagement(videoID: String) -> VideoEngagement {
        VideoEngagement(isLiked: liked.contains(videoID), likesCount: likes[videoID] ?? Self.baseLikes(videoID))
    }

    public func setLiked(_ value: Bool, videoID: String) throws {
        try write()
        let count = likes[videoID] ?? Self.baseLikes(videoID)
        if value, !liked.contains(videoID) {
            liked.insert(videoID, at: 0)
            likes[videoID] = count + 1
        }
        if !value, let index = liked.firstIndex(of: videoID) {
            liked.remove(at: index)
            likes[videoID] = max(0, count - 1)
        }
    }

    public func subscription(channelID: String) -> SubscriptionState {
        let on = subscribed[channelID] ?? false
        return SubscriptionState(
            channelID: channelID, isSubscribed: on, subscriberCount: FixtureLibrary.subscribers + (on ? 1 : 0))
    }

    public func setSubscribed(_ value: Bool, channelID: String) throws -> SubscriptionState {
        try write()
        subscribed[channelID] = value
        if value, bells[channelID] == nil { bells[channelID] = .highlights }
        if !value { bells[channelID] = nil }
        return subscription(channelID: channelID)
    }

    public func bell(channelID: String) -> BellLevel? {
        subscribed[channelID] == true ? bells[channelID] ?? .highlights : nil
    }

    public func setBell(_ level: BellLevel, channelID: String) throws {
        try write()
        guard subscribed[channelID] == true else { throw CoreError.refused(Refusal(code: Refusal.notSubscribed)) }
        bells[channelID] = level
    }

    public func report(_ target: ReportTarget, id: String, reason: ReportReason, details: String?) throws {
        try write()
        if reports.contains(where: { $0.target == target && $0.id == id }) {
            throw CoreError.refused(Refusal(code: Refusal.alreadyReported))
        }
        reports.append(Report(target: target, id: id, reason: reason, details: details))
    }

    // MARK: Playlists

    public func playlists(cursor: String?) -> ViewerPage<ViewerPlaylist> { ViewerPage(items: playlists) }

    public func playlist(id: String) throws -> ViewerPlaylist {
        guard let playlist = playlists.first(where: { $0.id == id }) else { throw CoreError.notFound }
        return playlist
    }

    public func createPlaylist(title: String, visibility: PlaylistVisibility) throws -> ViewerPlaylist {
        try write()
        let text = String(ViewerText.trimmed(title).unicodeScalars.prefix(ViewerText.playlistTitleLimit))
        guard !text.isEmpty else { throw CoreError.invalid("title") }
        let playlist = ViewerPlaylist(
            id: "fixture-playlist-new-\(nextPlaylist)", title: text, visibility: visibility, dateModified: now)
        nextPlaylist += 1
        playlists.insert(playlist, at: 0)
        return playlist
    }

    private func change(_ id: String, _ edit: (inout ViewerPlaylist) throws -> Void) throws {
        try write()
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { throw CoreError.notFound }
        try edit(&playlists[index])
    }

    public func updatePlaylist(id: String, title: String, visibility: PlaylistVisibility) throws {
        let text = String(ViewerText.trimmed(title).unicodeScalars.prefix(ViewerText.playlistTitleLimit))
        guard !text.isEmpty else { throw CoreError.invalid("title") }
        try change(id) {
            $0.title = text
            $0.titleLocalized = nil
            $0.visibility = visibility
        }
    }

    public func deletePlaylist(id: String) throws {
        try write()
        playlists.removeAll { $0.id == id }
    }

    public func add(videoID: String, toPlaylist id: String) throws {
        try change(id) { playlist in
            guard !playlist.videoIDs.contains(videoID) else { throw CoreError.conflict("already_in_playlist") }
            playlist.videoIDs.append(videoID)
        }
    }

    public func remove(videoID: String, fromPlaylist id: String) throws {
        try change(id) { $0.videoIDs.removeAll { $0 == videoID } }
    }

    public func reorder(playlist id: String, videoIDs: [String]) throws {
        try change(id) { $0.videoIDs = videoIDs }
    }

    public func playlistVideos(id: String) throws -> [Video] {
        try playlist(id: id).videoIDs.compactMap(Self.video)
    }

    // MARK: Watch later

    public func watchLater(cursor: String?) -> ViewerPage<Video> {
        ViewerPage(items: watchLaterIDs.compactMap(Self.video))
    }

    public func isInWatchLater(videoID: String) -> Bool { watchLaterIDs.contains(videoID) }

    public func setWatchLater(_ saved: Bool, videoID: String) throws {
        try write()
        watchLaterIDs.removeAll { $0 == videoID }
        if saved { watchLaterIDs.insert(videoID, at: 0) }
    }

    // MARK: History

    public func history(cursor: String?) -> ViewerPage<HistoryEntry> { ViewerPage(items: historyEntries) }

    public func removeFromHistory(videoID: String) throws {
        try write()
        historyEntries.removeAll { $0.videoID == videoID }
    }

    public func clearHistory() throws {
        try write()
        historyEntries = []
    }

    public func isHistoryPaused() -> Bool { paused }

    public func setHistoryPaused(_ value: Bool) throws {
        try write()
        paused = value
    }

    public func recordWatch(videoID: String, durationSeconds: Double, progressSeconds: Double) throws {
        try write()
        guard !paused, durationSeconds > 0, let video = Self.video(videoID) else { return }
        historyEntries.removeAll { $0.videoID == videoID }
        historyEntries.insert(
            HistoryEntry(
                videoID: video.id, title: video.title, titleLocalized: video.titleLocalized,
                thumbnailURL: video.thumbnailURL, durationSeconds: durationSeconds, channelName: video.channelName,
                lastWatchedAt: Date(), percentageWatched: min(100, progressSeconds / durationSeconds * 100)),
            at: 0)
    }

    // MARK: Liked and subscriptions

    public func liked(cursor: String?) -> ViewerPage<Video> { ViewerPage(items: liked.compactMap(Self.video)) }

    public func subscriptions(page: Int) -> ViewerPage<ChannelSummary> {
        ViewerPage(items: subscribed.filter(\.value).keys.sorted().map { channel(id: $0) })
    }
}
