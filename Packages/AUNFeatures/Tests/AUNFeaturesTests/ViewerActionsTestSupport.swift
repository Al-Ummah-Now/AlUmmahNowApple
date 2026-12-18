import AUNCoreBridge
import Foundation

actor ControlledLibrary: LibraryServicing {
    private let store = FixtureViewerService()
    private var pauseRead: ReadBarrier?
    private var pauseWrite: ReadBarrier?
    private var pauseReadFails = false
    private var removal: (String, ReadBarrier, CoreError)?
    private var createBarrier: ReadBarrier?
    private var watchLaterBarrier: ReadBarrier?
    private(set) var watchLaterWrites: [Bool] = []
    private(set) var createCalls = 0
    private(set) var addCalls = 0

    func holdPause(read: ReadBarrier, write: ReadBarrier) { (pauseRead, pauseWrite) = (read, write) }
    func failPauseRead() { pauseReadFails = true }
    func holdRemoval(of videoID: String, barrier: ReadBarrier, error: CoreError) { removal = (videoID, barrier, error) }
    func holdCreate(_ barrier: ReadBarrier) { createBarrier = barrier }
    func holdWatchLater(_ barrier: ReadBarrier) { watchLaterBarrier = barrier }

    func isHistoryPaused() async throws -> Bool {
        if pauseReadFails { throw CoreError.offline }
        let paused = await store.isHistoryPaused()
        if let pauseRead { await pauseRead.pause() }
        return paused
    }

    func setHistoryPaused(_ paused: Bool) async throws {
        if let pauseWrite { await pauseWrite.pause() }
        try await store.setHistoryPaused(paused)
    }

    func createPlaylist(title: String, visibility: PlaylistVisibility) async throws -> ViewerPlaylist {
        createCalls += 1
        if let barrier = createBarrier {
            createBarrier = nil
            await barrier.pause()
        }
        return try await store.createPlaylist(title: title, visibility: visibility)
    }

    func add(videoID: String, toPlaylist id: String) async throws {
        addCalls += 1
        try await store.add(videoID: videoID, toPlaylist: id)
    }

    func remove(videoID: String, fromPlaylist id: String) async throws {
        if let (heldID, barrier, error) = removal, heldID == videoID {
            removal = nil
            await barrier.pause()
            throw error
        }
        try await store.remove(videoID: videoID, fromPlaylist: id)
    }

    func playlists(cursor: String?) async -> ViewerPage<ViewerPlaylist> { await store.playlists(cursor: cursor) }
    func playlist(id: String) async throws -> ViewerPlaylist { try await store.playlist(id: id) }
    func playlistVideos(id: String) async throws -> [Video] { try await store.playlistVideos(id: id) }
    func updatePlaylist(id: String, title: String, visibility: PlaylistVisibility) async throws {
        try await store.updatePlaylist(id: id, title: title, visibility: visibility)
    }
    func deletePlaylist(id: String) async throws { try await store.deletePlaylist(id: id) }
    func reorder(playlist id: String, videoIDs: [String]) async throws {
        try await store.reorder(playlist: id, videoIDs: videoIDs)
    }
    func watchLater(cursor: String?) async -> ViewerPage<Video> { await store.watchLater(cursor: cursor) }
    func isInWatchLater(videoID: String) async -> Bool { await store.isInWatchLater(videoID: videoID) }
    func setWatchLater(_ saved: Bool, videoID: String) async throws {
        watchLaterWrites.append(saved)
        if let barrier = watchLaterBarrier {
            watchLaterBarrier = nil
            await barrier.pause()
        }
        try await store.setWatchLater(saved, videoID: videoID)
    }
    func history(cursor: String?) async -> ViewerPage<HistoryEntry> { await store.history(cursor: cursor) }
    func removeFromHistory(videoID: String) async throws { try await store.removeFromHistory(videoID: videoID) }
    func clearHistory() async throws { try await store.clearHistory() }
    func recordWatch(videoID: String, durationSeconds: Double, progressSeconds: Double) async throws {
        try await store.recordWatch(videoID: videoID, durationSeconds: durationSeconds, progressSeconds: progressSeconds)
    }
    func liked(cursor: String?) async -> ViewerPage<Video> { await store.liked(cursor: cursor) }
    func subscriptions(page: Int) async -> ViewerPage<ChannelSummary> { await store.subscriptions(page: page) }
}

actor RetryingEngagement: EngagementServicing {
    let fixture = FixtureViewerService()
    private var readLike = false
    private var readSubscription = false
    private(set) var writes: [Bool] = []

    func channel(id: String) async -> ChannelSummary { await fixture.channel(id: id) }

    func engagement(videoID: String) throws -> VideoEngagement {
        defer { readLike = true }
        guard readLike else { throw CoreError.offline }
        return VideoEngagement(isLiked: true, likesCount: 42)
    }

    func subscription(channelID: String) throws -> SubscriptionState {
        defer { readSubscription = true }
        guard readSubscription else { throw CoreError.offline }
        return SubscriptionState(channelID: channelID, isSubscribed: true, subscriberCount: 8)
    }

    func setLiked(_ liked: Bool, videoID: String) { writes.append(liked) }
    func setSubscribed(_ subscribed: Bool, channelID: String) -> SubscriptionState {
        writes.append(subscribed)
        return SubscriptionState(channelID: channelID, isSubscribed: subscribed, subscriberCount: 7)
    }
    func bell(channelID: String) -> BellLevel? { .highlights }
    func setBell(_ level: BellLevel, channelID: String) {}
    func report(_ target: ReportTarget, id: String, reason: ReportReason, details: String?) {}
}

actor ReadBarrier {
    private var started = false
    private var observer: CheckedContinuation<Void, Never>?
    private var gate: CheckedContinuation<Void, Never>?

    func pause() async {
        started = true
        observer?.resume()
        observer = nil
        await withCheckedContinuation { gate = $0 }
    }

    func waitUntilStarted() async {
        if !started { await withCheckedContinuation { observer = $0 } }
    }

    func release() {
        gate?.resume()
        gate = nil
    }
}
