import AUNCoreBridge
import AUNPlayer
import Foundation
import Testing

@testable import AUNFeatures

private func short(_ id: String, channel: String = "c") -> Video {
    var video = Video(id: id, title: id, channelID: channel, channelName: channel)
    video.isShort = true
    return video
}

/// Pages in order, each held until the test lets it go.
@MainActor private final class HeldShorts: ShortsServing {
    private(set) var asked: [String?] = []
    private var waiting: [CheckedContinuation<ShortsPage, any Error>] = []

    func shorts(after: String?, limit: Int) async throws -> ShortsPage {
        asked.append(after)
        return try await withCheckedThrowingContinuation { waiting.append($0) }
    }

    func answer(_ result: Result<ShortsPage, any Error>) async {
        for _ in 0..<1000 where waiting.isEmpty { await Task.yield() }
        guard !waiting.isEmpty else {
            Issue.record("Nothing was asked for")
            return
        }
        waiting.removeFirst().resume(with: result)
        await settle()
    }

    func settle() async { for _ in 0..<50 { await Task.yield() } }
}

/// `shown`, then `blocked` pages of a blocked channel alone, then `last`.
private struct BlockedStretch: ShortsServing {
    var shown: [Video] = []
    let blocked: Int
    let last: Video

    func shorts(after: String?, limit: Int) async throws -> ShortsPage {
        let page = after.flatMap { $0.hasPrefix("p") ? Int($0.dropFirst()) : nil }
        guard let page else {
            return shown.isEmpty || after != nil
                ? ShortsPage(items: [short("b0", channel: "blocked")], next: "p1") : ShortsPage(items: shown, next: "s")
        }
        if page == blocked { return ShortsPage(items: [last], next: nil) }
        return ShortsPage(items: [short("b\(page)", channel: "blocked")], next: "p\(page + 1)")
    }
}

@MainActor @Suite struct ShortsReadingTests {
    private let isShown: (Video) -> Bool = { $0.channelID != "blocked" }

    /// An empty page or one that only repeats is not the end: `next` says so.
    @Test func theListEndsOnlyWhereNextIsNull() async {
        let service = HeldShorts()
        let feed = ShortsFeedModel(service: service, isShown: isShown)
        feed.read()
        await service.answer(.success(ShortsPage(items: [short("a")], next: "x")))
        await service.answer(.success(ShortsPage(items: [], next: "x")))
        #expect(feed.hasMore)
        #expect(feed.hasNext)
        await service.answer(.success(ShortsPage(items: [short("b")], next: nil)))
        #expect(!feed.hasMore)
        #expect(feed.videos.map(\.id) == ["a", "b"])
        #expect(service.asked == [nil, "x", "x"])
    }

    @Test func fivePagesOfBlockedChannelsPauseAndTheNextMoveGoesOn() async {
        let feed = ShortsFeedModel(service: BlockedStretch(blocked: 7, last: short("z")), isShown: isShown)
        await feed.fill()
        #expect(feed.pages == 5)
        #expect(feed.isPaused)
        #expect(feed.current == nil)
        #expect(feed.saysNothingNew)
        await feed.fill()
        #expect(feed.pages == 5, "nothing is read before the next move")
        feed.next()
        #expect(!feed.saysNothingNew)
        await feed.fill()
        #expect(feed.current?.id == "z", "the first one that may be shown")
        #expect(!feed.hasPrevious)
        #expect(!feed.hasNext)
    }

    /// With a Short on screen nothing is said until the viewer wants the next one.
    @Test func aShortOnScreenStaysWhileTheNextIsLookedFor() async {
        let feed = ShortsFeedModel(
            service: BlockedStretch(shown: [short("a")], blocked: 12, last: short("z")), isShown: isShown)
        await feed.fill()
        #expect(feed.current?.id == "a")
        #expect(feed.isPaused)
        #expect(!feed.saysNothingNew)
        feed.next()
        await feed.fill()
        #expect(feed.current?.id == "a")
        #expect(feed.saysNothingNew)
        feed.previous()
        #expect(!feed.saysNothingNew)
        feed.next()
        await feed.fill()
        #expect(feed.current?.id == "z")
    }

    @Test func anAnswerAfterClosingDoesNothing() async {
        let service = HeldShorts()
        let feed = ShortsFeedModel(service: service, isShown: isShown)
        feed.read()
        await service.settle()
        feed.close()
        await service.answer(.success(ShortsPage(items: [short("late")], next: "late")))
        #expect(feed.videos.isEmpty)
        #expect(!feed.isLoading)
        feed.read()
        await service.answer(.success(ShortsPage(items: [short("a")], next: nil)))
        #expect(feed.current?.id == "a")
        #expect(service.asked == [nil, nil])
    }

    @Test func aFailedPageIsReadAgainByTheNextMove() async {
        let service = HeldShorts()
        let feed = ShortsFeedModel(service: service, queue: ShortsQueue(id: "s1"), isShown: isShown)
        feed.read()
        await service.answer(.failure(CoreError.http(status: 500)))
        #expect(feed.failed)
        #expect(feed.current?.id == "s1")
        feed.next()
        await service.answer(.success(ShortsPage(items: [short("s2")], next: nil)))
        #expect(!feed.failed)
        #expect(feed.current?.id == "s2")
        #expect(service.asked == ["s1", "s1"])
    }

    /// Next pressed twice while a page is read goes on by one: there was nothing to skip.
    @Test func nextWhileReadingAsksOnce() async {
        let service = HeldShorts()
        let feed = ShortsFeedModel(service: service, queue: ShortsQueue(id: "s1"), isShown: isShown)
        feed.read()
        feed.next()
        feed.next()
        await service.answer(.success(ShortsPage(items: [short("s2"), short("s3")], next: nil)))
        #expect(service.asked == ["s1"])
        #expect(feed.current?.id == "s2")
    }

    /// Next was waiting for a page when Comments opened: the Short stays, with what is being written.
    @Test func nothingMovesOnUnderAnOpenSheet() async {
        let service = HeldShorts()
        let feed = ShortsFeedModel(service: service, queue: ShortsQueue(id: "s1"), isShown: isShown)
        feed.next()
        #expect(feed.awaitsNext)
        feed.stay()
        await service.answer(.success(ShortsPage(items: [short("s2")], next: nil)))
        #expect(feed.current?.id == "s1")
        feed.next()
        #expect(feed.current?.id == "s2")
    }

    /// "See all" stops too, and goes on from there when asked.
    @Test func theListOfAllPausesAsWell() async {
        let feed = ShortsFeedModel(service: BlockedStretch(blocked: 5, last: short("z")), isShown: isShown)
        for _ in 0..<5 { await feed.loadMore() }
        #expect(feed.isPaused)
        await feed.loadOn()
        #expect(!feed.isPaused)
        #expect(feed.visible.map(\.id) == ["z"])
    }
}

/// Answers a video once the test lets it go.
@MainActor private final class HeldVideo: CatalogServicing {
    private var waiting: CheckedContinuation<Void, Never>?
    var isAsked: Bool { waiting != nil }

    func release() { waiting?.resume() }

    func video(id: String) async throws -> Video {
        await withCheckedContinuation { waiting = $0 }
        var video = short(id)
        video.playURL = URL(string: "https://fixtures.invalid/a.m3u8")
        return video
    }
    func homeRails(limit: Int) async throws -> [HomeRail] { [] }
    func subtitles(videoID: String) async throws -> [SubtitleTrack] { [] }
    func chapters(videoID: String) async throws -> [Chapter] { [] }
    func subtitleText(url: URL) async throws -> String { "" }
}

@MainActor @Suite struct ShortLateAnswerTests {
    @Test func aVideoAnsweredAfterItsPageClosedNeitherOpensNorPlays() async {
        let catalog = HeldVideo()
        let model = WatchViewModel(videoID: "s1", catalog: catalog)
        var opened = false
        let load = Task { await model.load(language: .en, openShort: { _ in opened = true }) }
        for _ in 0..<1000 where !catalog.isAsked { await Task.yield() }
        load.cancel()
        catalog.release()
        await load.value
        #expect(!opened)
        #expect(model.player.item == nil)
    }
}

/// A channel whose next Shorts are held until the test lets them go; every other Short is `public`.
@MainActor private final class HeldChannel: ShortsServing, ViewerCollectionsServing {
    private(set) var asked: [String] = []
    private var waiting: [CheckedContinuation<ViewerChannelPage, any Error>] = []
    private let base = FixtureCatalogService()

    func answer(_ result: Result<ViewerChannelPage, any Error>) async {
        for _ in 0..<1000 where waiting.isEmpty { await Task.yield() }
        guard !waiting.isEmpty else {
            Issue.record("The channel was not asked")
            return
        }
        waiting.removeFirst().resume(with: result)
        for _ in 0..<50 { await Task.yield() }
    }

    func channelPage(id: String, shelf: ViewerChannelShelf, cursor: String?) async throws -> ViewerChannelPage {
        asked.append("channel \(cursor ?? "-")")
        return try await withCheckedThrowingContinuation { waiting.append($0) }
    }
    func shorts(after: String?, limit: Int) async throws -> ShortsPage {
        asked.append("public")
        return ShortsPage(items: [short("public")], next: nil)
    }

    func channelSubscription(id: String) async throws -> ViewerChannelSubscription { try await base.channelSubscription(id: id) }
    func setChannelSubscription(id: String, subscribed: Bool) async throws -> ViewerChannelSubscription {
        try await base.setChannelSubscription(id: id, subscribed: subscribed)
    }
    func ownsChannel(profile: ViewerChannelProfile) async throws -> Bool { false }
    func channelProfile(id: String) async throws -> ViewerChannelProfile { try await base.channelProfile(id: id) }
    func viewerPlaylist(id: String) async throws -> ViewerPlaylistDetails { try await base.viewerPlaylist(id: id) }
    func channelSections(id: String) async throws -> [ViewerChannelSection] { [] }
    func search(_ query: ViewerSearchQuery) async throws -> ViewerSearchPage { try await base.search(query) }
    func suggestions(for text: String) async throws -> [ViewerSuggestion] { [] }
    func homeRails(limit: Int) async throws -> [HomeRail] { [] }
    func video(id: String) async throws -> Video { short(id) }
    func subtitles(videoID: String) async throws -> [SubtitleTrack] { [] }
    func chapters(videoID: String) async throws -> [Chapter] { [] }
    func subtitleText(url: URL) async throws -> String { "" }
}

@MainActor @Suite struct ShortsStayInTheirListTests {
    private func page(_ ids: [String], cursor: String? = nil) throws -> ViewerChannelPage {
        let items = ids.map { #"{"id":"\#($0)","isShort":true}"# }.joined(separator: ",")
        let next = cursor.map { #","cursor":"\#($0)""# } ?? ""
        return try JSONDecoder().decode(ViewerChannelPage.self, from: Data(#"{"data":[\#(items)]\#(next)}"#.utf8))
    }

    private func feed(_ service: HeldChannel, _ rest: ShortsQueue.ChannelRest) throws -> ShortsFeedModel {
        let queue = try #require(ShortsQueue([short("a")], openedID: "a", source: .channel(id: "c", rest: rest)))
        return ShortsFeedModel(service: service, queue: queue, isShown: { _ in true })
    }

    /// Next pressed before the channel answered: not out of the channel.
    @Test func nextWaitsForTheListItIsIn() async throws {
        let service = HeldChannel()
        let feed = try feed(service, .from("n"))
        feed.read()
        feed.next()
        #expect(feed.current?.id == "a")
        await service.answer(.success(try page(["b"])))
        #expect(feed.current?.id == "b")
        #expect(service.asked == ["channel n", "public"])
        feed.next()
        #expect(feed.current?.id == "public")
    }

    /// A channel's Home tab and its sections show only some of its Shorts: the whole list is read, without those again.
    @Test func aFewOfAChannelsShortsGoOnThroughAllOfThem() async throws {
        let service = HeldChannel()
        let feed = try feed(service, .unread)
        feed.read()
        await service.answer(.success(try page(["z", "a", "b"], cursor: "2")))
        await service.answer(.success(try page(["c"])))
        #expect(service.asked == ["channel -", "channel 2"])
        #expect(feed.videos.map(\.id) == ["a", "z", "b", "c"])
    }

    /// A channel's list that cannot be read: on with all Shorts, as on the website, and never asked again.
    @Test func anUnreadableChannelGivesWayToAllShorts() async throws {
        let service = HeldChannel()
        let feed = try feed(service, .from("n"))
        feed.next()
        await service.answer(.failure(CoreError.http(status: 500)))
        #expect(feed.current?.id == "public")
        #expect(!feed.failed)
        #expect(service.asked == ["channel n", "public"])
    }
}

/// One player goes on with what another one showed, as the window changes its layout.
@MainActor @Suite struct ShortsStageTests {
    private let catalog = FixtureCatalogService()

    private func playing(_ stage: ShortsStage, in player: UUID) throws -> WatchViewModel {
        stage.appear(player)
        let model = try #require(stage.start("s1", catalog: catalog))
        model.player.load(PlaybackItem(url: URL(string: "https://fixtures.invalid/a.m3u8")!, title: "S"), autoplay: false)
        return model
    }

    @Test func aMovedShortGoesOnInTheNextPlayer() throws {
        for nextIsFirst in [true, false] {
            let stage = ShortsStage(service: catalog, queue: ShortsQueue(id: "s1"))
            let (old, new) = (UUID(), UUID())
            let model = try playing(stage, in: old)
            stage.move()
            if nextIsFirst { stage.appear(new) }
            #expect(!stage.disappear(old))
            if !nextIsFirst { stage.appear(new) }
            #expect(stage.playing === model)
            #expect(model.player.item != nil)
            #expect(stage.start("s1", catalog: catalog) == nil, "it is not read again")
            #expect(stage.disappear(new))
            #expect(model.player.item == nil)
        }
    }

    @Test func aClosedPlayerStopsAndOpensAgainFromTheStart() throws {
        let stage = ShortsStage(service: catalog, queue: ShortsQueue(id: "s1"))
        let player = UUID()
        let model = try playing(stage, in: player)
        #expect(stage.disappear(player))
        #expect(model.player.item == nil)
        // Unblocked from another page: nothing starts behind it.
        #expect(stage.playing === model)
        #expect(stage.again == nil)
        // Nothing was on screen: this move hands nothing over.
        stage.move()
        stage.appear(player)
        #expect(stage.again === model)
        #expect(try #require(stage.start("s1", catalog: catalog)) !== model)
    }
}

@Suite struct ShortColumnTests {
    private let column: [CGFloat] = [68, 68, 48, 48]

    @Test func theButtonsStandInAsFewLinesAsFit() {
        #expect(ShortColumn.rows(column, spacing: 12, room: 600) == 4)
        #expect(ShortColumn.rows(column, spacing: 12, room: 268) == 4)
        #expect(ShortColumn.rows(column, spacing: 12, room: 267) == 2)
        #expect(ShortColumn.rows(column, spacing: 12, room: 100) == 1)
        #expect(ShortColumn.rows(column, spacing: 12, room: 0) == 1)
        #expect(ShortColumn.rows(column + [40], spacing: 12, room: 208) == 3)
        #expect(ShortColumn.rows(column + [40], spacing: 12, room: 207) == 2)
        #expect(ShortColumn.rows([], spacing: 12, room: 200) == 1)
    }
}

@Suite struct ShortStateTests {
    @Test func onlyAShortOnItsWayIsBeingProcessed() {
        func state(_ status: String?) -> Bool { Video(id: "s", title: "S", uploadStatus: status).isBeingProcessed }
        #expect(state("processing"))
        #expect(state("uploading"))
        #expect(!state("ready"))
        #expect(!state("failed"))
        #expect(!state(nil))
    }
}
