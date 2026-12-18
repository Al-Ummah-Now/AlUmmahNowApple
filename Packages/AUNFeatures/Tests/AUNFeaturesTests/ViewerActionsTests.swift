import AUNCoreBridge
import Foundation
import Testing

@testable import AUNFeatures

/// Like, subscribe, bell, save, report and the library as the signed-in viewer: shown at once, put back when the
/// server refuses, a guest asked to sign in first, and the reason said in words.
@MainActor
struct ViewerActionsTests {
    /// A viewer who is signed in, or a guest whose sign-in succeeds (`signsIn`) or is cancelled.
    final class Account {
        var signedIn: Bool
        let signsIn: Bool
        var signInCount = 0
        var ended = false

        init(signedIn: Bool = true, signsIn: Bool = true) {
            self.signedIn = signedIn
            self.signsIn = signsIn
        }
    }

    private func actions(
        _ store: FixtureViewerService = FixtureViewerService(), account: Account = Account(),
        engagement: (any EngagementServicing)? = nil, library: (any LibraryServicing)? = nil
    ) -> ViewerActions {
        ViewerActions(
            engagement: engagement ?? store, library: library ?? store, isSignedIn: { account.signedIn },
            signIn: {
                account.signInCount += 1
                if account.signsIn { account.signedIn = true }
            },
            sessionEnded: { account.ended = true })
    }

    private var video: Video { FixtureCatalogService.videos[0] }

    // MARK: Like, subscribe, bell

    @Test func aLikeShowsAtOnceAndCounts() async {
        let actions = actions()
        let model = WatchEngagementModel(videoID: video.id, channelID: video.channelID, actions: actions)
        await model.load()
        let before = model.like.likesCount
        await model.toggleLike()
        #expect(model.like == VideoEngagement(isLiked: true, likesCount: before + 1))
        await model.toggleLike()
        #expect(model.like == VideoEngagement(isLiked: false, likesCount: before))
    }

    @Test func aRefusedLikeIsPutBackAndSaysWhy() async {
        let actions = actions(FixtureViewerService(failing: true))
        let model = WatchEngagementModel(videoID: video.id, channelID: video.channelID, actions: actions)
        await model.load()
        let before = model.like
        await model.toggleLike()
        #expect(model.like == before)
        #expect(actions.notice == "viewer.refusal.offline")
    }

    @Test func aGuestSignsInFirstThenTheLikeGoesOn() async {
        let account = Account(signedIn: false)
        let actions = actions(account: account)
        let model = WatchEngagementModel(videoID: video.id, channelID: video.channelID, actions: actions)
        await model.load()
        #expect(model.subscription == nil)
        await model.toggleLike()
        #expect(account.signInCount == 1)
        #expect(model.like.isLiked)
        #expect(model.subscription?.isSubscribed == false)
    }

    @Test func aGuestDoesNotUndoAnExistingLikeOrSubscription() async throws {
        let store = FixtureViewerService()
        let channelID = try #require(video.channelID)
        try await store.setLiked(true, videoID: video.id)
        _ = try await store.setSubscribed(true, channelID: channelID)
        let likeAccount = Account(signedIn: false)
        let subscriberAccount = Account(signedIn: false)
        let like = WatchEngagementModel(videoID: video.id, channelID: channelID, actions: actions(store, account: likeAccount))
        let subscribe = WatchEngagementModel(
            videoID: video.id, channelID: channelID, actions: actions(store, account: subscriberAccount))
        await like.toggleLike()
        await subscribe.toggleSubscription()
        #expect(likeAccount.signInCount == 1)
        #expect(subscriberAccount.signInCount == 1)
        #expect(await store.engagement(videoID: video.id).isLiked)
        #expect(await store.subscription(channelID: channelID).isSubscribed)
    }

    @Test func firstTapAfterAFailedReadKeepsAnExistingLikeAndSubscription() async {
        let service = RetryingEngagement()
        let model = WatchEngagementModel(
            videoID: video.id, channelID: "ch1", actions: actions(engagement: service))
        await model.load()
        #expect(!model.like.isLiked)
        #expect(!model.isSubscribed)
        await model.toggleLike()
        await model.toggleSubscription()
        #expect(model.like == VideoEngagement(isLiked: true, likesCount: 42))
        #expect(model.isSubscribed)
        #expect(await service.writes.isEmpty)
    }

    /// Signing in reloads the page while the like that asked for it goes on: the reload's older answer must not put
    /// the like back.
    @Test func aReadOvertakenByALikeDoesNotPutItBack() async {
        let barrier = ReadBarrier()
        let model = WatchEngagementModel(
            videoID: video.id, channelID: video.channelID, actions: actions(engagement: SlowReadEngagement(barrier: barrier)))
        let reading = Task { await model.load() }
        await barrier.waitUntilStarted()
        await model.toggleLike()
        await barrier.release()
        await reading.value
        #expect(model.like == VideoEngagement(isLiked: true, likesCount: 5))
    }

    @Test func aCancelledSignInChangesNothing() async {
        let account = Account(signedIn: false, signsIn: false)
        let actions = actions(account: account)
        let model = WatchEngagementModel(videoID: video.id, channelID: video.channelID, actions: actions)
        await model.load()
        await model.toggleLike()
        await model.toggleSubscription()
        #expect(account.signInCount == 2)
        #expect(!model.like.isLiked)
        #expect(!model.isSubscribed)
        #expect(actions.notice == nil)
    }

    @Test func subscribingTurnsOnHighlightsAndTheBellChanges() async {
        let actions = actions()
        let model = WatchEngagementModel(videoID: video.id, channelID: video.channelID, actions: actions)
        await model.load()
        let count = model.subscriberCount ?? 0
        await model.toggleSubscription()
        #expect(model.isSubscribed)
        #expect(model.subscriberCount == count + 1)
        #expect(model.bell == .highlights)
        await model.setBell(.all)
        #expect(model.bell == .all)
        await model.setBell(.none)
        #expect(model.bell == BellLevel.none)
        #if os(iOS) || os(macOS)
            #expect(SubscribeControls.bellIcon(model.bell) == "bell.slash")
        #endif
        await model.toggleSubscription()
        #expect(!model.isSubscribed)
        #expect(model.bell == nil)
        #expect(model.subscriberCount == count)
    }

    @Test func aSwitchedOffControlDisappearsWithoutWords() async {
        let actions = actions(engagement: OffEngagement(refuseLikeRead: false))
        let model = WatchEngagementModel(videoID: video.id, channelID: "ch1", actions: actions)
        await model.load()
        #expect(!actions.isHidden(.like))
        await model.toggleLike()
        #expect(actions.isHidden(.like))
        #expect(!model.like.isLiked)
        #expect(actions.notice == nil)
    }

    @Test func featureRefusalsHideControlsOnRead() async {
        let actions = actions(engagement: OffEngagement())
        let model = WatchEngagementModel(videoID: video.id, channelID: "ch1", actions: actions)
        await model.load()
        #expect(actions.isHidden(.like))
        #expect(actions.isHidden(.bell))
        #expect(!actions.isHidden(.subscribe))
        #expect(actions.notice == nil)
    }

    @Test(arguments: [CoreError.featureOff, .refused(Refusal(code: Refusal.upgradeRequired))])
    func refusedLibraryReadsHideTheSection(error: CoreError) async {
        let actions = actions(library: nativeLibrary(auth: RefusedAuth(error: error)))
        let model = HistoryModel(actions: actions)
        let playlist = PlaylistModel(playlist: ViewerPlaylist(id: "p1", title: "Friday"), actions: actions)
        await model.load()
        await playlist.load()
        #expect(model.list.phase == .hidden)
        #expect(playlist.phase == .hidden)
        #expect(actions.notice == nil)
        #if os(iOS) || os(macOS)
            let library = ViewerLibraryView(actions: actions) { _ in }
            #expect(!library.visibleRoutes.contains(.history))
            #expect(!library.visibleRoutes.contains(.playlists))
            #expect(library.visibleRoutes.contains(.liked))
        #endif
    }

    @Test func aRefusedLibrarySessionEndsIt() async {
        let account = Account()
        let actions = actions(account: account, library: nativeLibrary(auth: RefusedAuth(error: .signInRequired)))
        let model = HistoryModel(actions: actions)
        await model.list.load()
        #expect(account.ended)
        #expect(actions.notice == nil)
    }

    @Test func aRefusedSessionEndsIt() async {
        let account = Account()
        let actions = actions(account: account, engagement: ExpiredEngagement())
        let model = WatchEngagementModel(videoID: video.id, channelID: "ch1", actions: actions)
        await model.toggleLike()
        #expect(account.ended)
        #expect(actions.notice == nil)
    }

    @Test func everyKnownRefusalHasItsOwnWords() {
        func key(_ code: String) -> String { ViewerActions.notice(for: CoreError.refused(Refusal(code: code))) }
        #expect(key(Refusal.banned) == "viewer.refusal.banned")
        #expect(key(Refusal.accountPendingDeletion) == "viewer.refusal.pendingDeletion")
        #expect(key(Refusal.rateLimited) == "viewer.refusal.rateLimited")
        #expect(key(Refusal.watchLaterFull) == "viewer.refusal.watchLaterFull")
        #expect(key(Refusal.playlistFull) == "viewer.refusal.playlistFull")
        #expect(key(Refusal.notSubscribed) == "viewer.refusal.notSubscribed")
        #expect(key(Refusal.alreadyReported) == "viewer.report.already")
        #expect(key("something_new") == "viewer.refusal.failed")
        #expect(ViewerActions.notice(for: CoreError.offline) == "viewer.refusal.offline")
    }

    // MARK: Save

    @Test func saveTogglesWatchLaterAndPlaylistsAndMakesANewOne() async throws {
        let store = FixtureViewerService()
        let actions = actions(store)
        let other = FixtureCatalogService.videos[3].id
        let model = SavePlaylistsModel(videoID: other, actions: actions)
        await model.load()
        #expect(model.phase == .loaded)
        #expect(!model.inWatchLater)
        await model.toggleWatchLater()
        #expect(model.inWatchLater)
        #expect(await store.isInWatchLater(videoID: other))
        let friday = try #require(model.playlists.first)
        #expect(!model.contains(friday))
        await model.toggle(friday)
        #expect(model.contains(model.playlists[0]))
        #expect(try await store.playlist(id: friday.id).videoIDs.contains(other))
        #expect(await model.create(title: "  Ramadan  ", visibility: .unlisted))
        #expect(model.playlists.first?.title == "Ramadan")
        #expect(model.playlists.first.map(model.contains) == true)
        #expect(await !model.create(title: "   ", visibility: .private))
    }

    @Test func aRefusedSaveIsPutBack() async {
        let actions = actions(FixtureViewerService(failing: true))
        let model = SavePlaylistsModel(videoID: video.id, actions: actions)
        await model.load()
        await model.toggleWatchLater()
        #expect(!model.inWatchLater)
        #expect(actions.notice == "viewer.refusal.offline")
        actions.notice = nil
        await model.toggle(model.playlists[0])
        #expect(model.contains(model.playlists[0]))
        #expect(actions.notice == "viewer.refusal.offline")
    }

    // MARK: Report

    @Test func aReportIsSentOnceThenSaysItWasAlreadySent() async {
        let store = FixtureViewerService()
        let actions = actions(store)
        let first = ReportModel(target: .video, id: video.id, actions: actions)
        #expect(!first.canSend)
        first.reason = .misinformation
        first.details = "Wrong date"
        await first.send()
        #expect(first.phase == .sent)
        #expect(await store.reports.first?.reason == .misinformation)
        let second = ReportModel(target: .video, id: video.id, actions: actions)
        second.reason = .spam
        await second.send()
        #expect(second.phase == .alreadyReported)
        let long = ReportModel(target: .channel, id: "ch1", actions: actions)
        long.reason = .other
        long.details = String(repeating: "a", count: ViewerText.reportLimit + 1)
        #expect(!long.canSend)
    }

    // MARK: Library

    @Test func historyRemovesClearsAndPauses() async {
        let store = FixtureViewerService()
        let model = HistoryModel(actions: actions(store))
        await model.load()
        #expect(model.list.items.count == 3)
        await model.remove(model.list.items[0])
        #expect(model.list.items.count == 2)
        await model.setPaused(true)
        #expect(model.isPaused)
        #expect(await store.isHistoryPaused())
        await model.clear()
        #expect(model.list.items.isEmpty)
        #expect(await store.history(cursor: nil).items.isEmpty)
    }

    @Test func aRefusedClearPutsTheHistoryBackInOrder() async {
        let auth = HistoryTestAuth()
        let actions = actions(library: nativeLibrary(auth: auth))
        let model = HistoryModel(actions: actions)
        await model.load()
        let before = model.list.items.map(\.id)
        #expect(before == ["a", "b"])
        let barrier = ReadBarrier()
        await auth.refuseAfter(barrier)
        let clearing = Task { await model.clear() }
        await barrier.waitUntilStarted()
        #expect(model.list.items.isEmpty)
        await barrier.release()
        await clearing.value
        #expect(model.list.items.map(\.id) == before)
        #expect(actions.notice == "viewer.refusal.offline")
    }

    private func nativeLibrary(auth: any AuthSessionProviding) -> NativeLibraryService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HistoryTestProtocol.self]
        return NativeLibraryService(
            baseURL: URL(string: "https://viewer.example")!, auth: auth, session: URLSession(configuration: configuration))
    }

    @Test func aPlaylistReordersRemovesRenamesAndIsDeleted() async throws {
        let store = FixtureViewerService()
        let actions = actions(store)
        let playlist = await store.playlists(cursor: nil).items[0]
        let model = PlaylistModel(playlist: playlist, actions: actions)
        await model.load()
        let ids = model.videos.map(\.id)
        #expect(ids.count == 2)
        await model.move(from: IndexSet(integer: 1), to: 0)
        #expect(try await store.playlist(id: playlist.id).videoIDs == ids.reversed())
        await model.remove(model.videos[0])
        #expect(model.videos.count == 1)
        #expect(await model.update(title: "Fridays", visibility: .public))
        #expect(model.playlist.visibility == .public)
        await model.delete()
        #expect(model.isDeleted)
        #expect(await store.playlists(cursor: nil).items.isEmpty)
    }

    @Test func pagesLoadOnceEach() async {
        let pages = Pager()
        let list = LibraryList<HistoryEntry> { await pages.page($0) }
        await list.load()
        await list.loadMore()
        await list.loadMore()
        #expect(list.items.map(\.id) == ["a", "b"])
        #expect(list.next == nil)
        #expect(await pages.calls == [nil, "2"])
    }

    // MARK: History cadence

    @Test func historyCadenceCountsDoubleSpeedWithSamplingJitter() {
        var cadence = HistoryCadence()
        let saves = [0.0, 10.5, 20.8, 31.2].map { cadence.tick(time: $0, isPlaying: true) }
        #expect(saves == [true, false, false, true])
    }

    @Test func historyIsSavedOnStartEveryThirtySecondsAndOnLeave() {
        var cadence = HistoryCadence()
        func tick(_ time: Double, _ playing: Bool = true) -> Bool { cadence.tick(time: time, isPlaying: playing) }
        #expect(!cadence.leaves())
        let paused = tick(0, false)
        let started = tick(0)
        let early = tick(5)
        // A seek forward is not playback.
        let seek = tick(600)
        #expect([paused, started, early, seek] == [false, true, false, false])
        var time = 600.0
        var saves = 0
        for _ in 0..<6 {
            time += 5
            if tick(time) { saves += 1 }
        }
        #expect(saves == 1)
        let stopped = tick(time + 5, false)
        #expect(!stopped)
        #expect(cadence.leaves())
    }
}

extension ViewerActionsTests {
    @Test func failedHistoryReloadKeepsPause() async {
        let library = ControlledLibrary()
        let history = HistoryModel(actions: actions(library: library))
        await history.setPaused(true)
        await library.failPauseRead()
        await history.load()
        #expect(history.isPaused)
    }

    @Test func historyReadOvertakenByPauseDoesNotReplaceIt() async {
        let library = ControlledLibrary()
        let history = HistoryModel(actions: actions(library: library))
        let read = ReadBarrier()
        let write = ReadBarrier()
        await library.holdPause(read: read, write: write)
        let loading = Task { await history.load() }
        await read.waitUntilStarted()
        let pausing = Task { await history.setPaused(true) }
        await write.waitUntilStarted()
        await read.release()
        await loading.value
        #expect(history.isPaused)
        await write.release()
        await pausing.value
        #expect(history.isPaused)
    }

    @Test func refusedPlaylistRemovalKeepsAConcurrentSuccessfulRemoval() async throws {
        let library = ControlledLibrary()
        let actions = actions(library: library)
        let playlist = try await library.playlist(id: "fixture-playlist-friday")
        let model = PlaylistModel(playlist: playlist, actions: actions)
        await model.load()
        let first = try #require(model.videos.first)
        let second = try #require(model.videos.last)
        #expect(first.id != second.id)
        let barrier = ReadBarrier()
        await library.holdRemoval(of: first.id, barrier: barrier, error: .offline)
        let removing = Task { await model.remove(first) }
        await barrier.waitUntilStarted()
        await model.remove(second)
        #expect(model.videos.isEmpty)
        await barrier.release()
        await removing.value
        #expect(model.videos.map(\.id) == [first.id])
        #expect(actions.notice == "viewer.refusal.offline")
    }

    @Test func saveSerializesTogglesAndRollsBackAConflictOnRemove() async throws {
        let library = ControlledLibrary()
        let actions = actions(library: library)
        let model = SavePlaylistsModel(videoID: video.id, actions: actions)
        await model.load()
        let playlist = try #require(model.playlists.first)
        #expect(model.contains(playlist))
        let barrier = ReadBarrier()
        await library.holdRemoval(of: video.id, barrier: barrier, error: .conflict("remove_conflict"))
        let removing = Task { await model.toggle(playlist) }
        await barrier.waitUntilStarted()
        #expect(!model.contains(model.playlists[0]))
        await model.toggle(playlist)
        #expect(!model.contains(model.playlists[0]))
        #expect(await library.addCalls == 0)
        await barrier.release()
        await removing.value
        #expect(model.contains(model.playlists[0]))
        #expect(actions.notice == "viewer.refusal.failed")
    }

    @Test func saveSerializesWatchLaterToggles() async {
        let library = ControlledLibrary()
        let model = SavePlaylistsModel(videoID: video.id, actions: actions(library: library))
        let barrier = ReadBarrier()
        await library.holdWatchLater(barrier)
        let saving = Task { await model.toggleWatchLater() }
        await barrier.waitUntilStarted()
        await model.toggleWatchLater()
        #expect(model.inWatchLater)
        await barrier.release()
        await saving.value
        #expect(await library.watchLaterWrites == [true])
    }

    @Test func saveIgnoresADoubleTapOnCreate() async {
        let library = ControlledLibrary()
        let model = SavePlaylistsModel(videoID: video.id, actions: actions(library: library))
        let barrier = ReadBarrier()
        await library.holdCreate(barrier)
        let creating = Task { await model.create(title: "First", visibility: .private) }
        await barrier.waitUntilStarted()
        #expect(model.isCreating)
        #expect(await !model.create(title: "Second", visibility: .private))
        await barrier.release()
        #expect(await creating.value)
        #expect(await library.createCalls == 1)
        #expect(model.playlists.map(\.title) == ["First"])
        #expect(!model.isCreating)
    }
}

private struct OffEngagement: EngagementServicing {
    var refuseLikeRead = true
    func channel(id: String) async throws -> ChannelSummary { throw CoreError.notFound }
    func engagement(videoID: String) async throws -> VideoEngagement {
        if refuseLikeRead { throw CoreError.featureOff }
        return VideoEngagement(isLiked: false, likesCount: 4)
    }
    func setLiked(_ liked: Bool, videoID: String) async throws { throw CoreError.featureOff }
    func subscription(channelID: String) async throws -> SubscriptionState {
        SubscriptionState(channelID: channelID, isSubscribed: true, subscriberCount: 1)
    }
    func setSubscribed(_ subscribed: Bool, channelID: String) async throws -> SubscriptionState {
        throw CoreError.featureOff
    }
    func bell(channelID: String) async throws -> BellLevel? { throw CoreError.refused(Refusal(code: Refusal.upgradeRequired)) }
    func setBell(_ level: BellLevel, channelID: String) async throws { throw CoreError.featureOff }
    func report(_ target: ReportTarget, id: String, reason: ReportReason, details: String?) async throws {
        throw CoreError.featureOff
    }
}

/// Reads take a while and answer "not liked"; writes answer at once.
private struct SlowReadEngagement: EngagementServicing {
    let barrier: ReadBarrier
    func channel(id: String) async throws -> ChannelSummary { throw CoreError.notFound }
    func engagement(videoID: String) async throws -> VideoEngagement {
        await barrier.pause()
        return VideoEngagement(isLiked: false, likesCount: 4)
    }
    func setLiked(_ liked: Bool, videoID: String) async throws {}
    func subscription(channelID: String) async throws -> SubscriptionState { throw CoreError.notFound }
    func setSubscribed(_ subscribed: Bool, channelID: String) async throws -> SubscriptionState {
        throw CoreError.notFound
    }
    func bell(channelID: String) async throws -> BellLevel? { nil }
    func setBell(_ level: BellLevel, channelID: String) async throws {}
    func report(_ target: ReportTarget, id: String, reason: ReportReason, details: String?) async throws {}
}

private struct ExpiredEngagement: EngagementServicing {
    func channel(id: String) async throws -> ChannelSummary { throw CoreError.signInRequired }
    func engagement(videoID: String) async throws -> VideoEngagement { VideoEngagement() }
    func setLiked(_ liked: Bool, videoID: String) async throws { throw CoreError.signInRequired }
    func subscription(channelID: String) async throws -> SubscriptionState { throw CoreError.signInRequired }
    func setSubscribed(_ subscribed: Bool, channelID: String) async throws -> SubscriptionState {
        throw CoreError.signInRequired
    }
    func bell(channelID: String) async throws -> BellLevel? { nil }
    func setBell(_ level: BellLevel, channelID: String) async throws { throw CoreError.signInRequired }
    func report(_ target: ReportTarget, id: String, reason: ReportReason, details: String?) async throws {
        throw CoreError.signInRequired
    }
}

/// Two pages: "a" then "b".
private actor Pager {
    private(set) var calls: [String?] = []

    func page(_ cursor: String?) -> ViewerPage<HistoryEntry> {
        calls.append(cursor)
        return cursor == nil
            ? ViewerPage(items: [HistoryEntry(videoID: "a", title: "A")], next: "2")
            : ViewerPage(items: [HistoryEntry(videoID: "b", title: "B"), HistoryEntry(videoID: "a", title: "A")])
    }
}

private struct RefusedAuth: AuthSessionProviding {
    let error: CoreError
    func accessToken() async throws -> String? { throw error }
}

private actor HistoryTestAuth: AuthSessionProviding {
    private var barrier: ReadBarrier?

    func refuseAfter(_ barrier: ReadBarrier) { self.barrier = barrier }

    func accessToken() async throws -> String? {
        guard let barrier else { return "viewer" }
        await barrier.pause()
        throw CoreError.offline
    }
}

private final class HistoryTestProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url,
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else { return }
        let json =
            url.path.hasSuffix("/settings")
            ? #"{"paused":false}"#
            : #"{"entries":[{"videoId":"a","videoTitle":"A"},{"videoId":"b","videoTitle":"B"}]}"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
