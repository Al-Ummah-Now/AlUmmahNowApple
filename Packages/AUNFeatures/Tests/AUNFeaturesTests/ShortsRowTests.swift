import AUNCoreBridge
import Foundation
import Testing

@testable import AUNFeatures

private func short(_ number: Int, channel: String = "c") -> Video {
    Video(id: "s\(number)", title: "Short \(number)", channelID: channel, channelName: channel)
}

/// A catalog whose Shorts are `answers`, one after the other; the last one repeats.
private final class ShortsCatalog: CatalogServicing, ShortsServing, @unchecked Sendable {
    struct Call: Equatable {
        let after: String?
        let limit: Int
    }
    private let lock = NSLock()
    private var answers: [Result<ShortsPage, CoreError>]
    private var made: [Call] = []
    var calls: [Call] { lock.withLock { made } }

    init(_ answers: Result<ShortsPage, CoreError>...) { self.answers = answers }

    func shorts(after: String?, limit: Int) async throws -> ShortsPage {
        try lock.withLock {
            made.append(Call(after: after, limit: limit))
            return answers.count > 1 ? answers.removeFirst() : answers[0]
        }.get()
    }

    func homeRails(limit: Int) async throws -> [HomeRail] { [] }
    func video(id: String) async throws -> Video { throw CoreError.notFound }
    func subtitles(videoID: String) async throws -> [SubtitleTrack] { [] }
    func chapters(videoID: String) async throws -> [Chapter] { [] }
    func subtitleText(url: URL) async throws -> String { "" }
}

private func page(_ range: ClosedRange<Int>, next: String? = nil, expiresAt: Date? = nil) -> Result<ShortsPage, CoreError> {
    .success(ShortsPage(items: range.map { short($0) }, next: next, expiresAt: expiresAt))
}

@MainActor private func noBlocks() -> ViewerBlockStore {
    ViewerBlockStore(defaults: UserDefaults(suiteName: "AUNShortsTests.\(UUID().uuidString)")!)
}

@MainActor @Suite struct ShortsRowTests {
    @Test func theRowAsksOnceForTwelve() async {
        let catalog = ShortsCatalog(page(1...12, next: "s12"))
        let model = ShortsRowModel(catalog: catalog)
        #expect(model.state == .loading)
        await model.load()
        #expect(model.state == .loaded((1...12).map { short($0) }))
        #expect(catalog.calls == [.init(after: nil, limit: 12)])
    }

    @Test func fewerThanFourShowNoRow() async {
        let three = ShortsRowModel(catalog: ShortsCatalog(page(1...3)))
        await three.load()
        #expect(three.state == .hidden)
        let four = ShortsRowModel(catalog: ShortsCatalog(page(1...4)))
        await four.load()
        #expect(four.state != .hidden)
    }

    @Test func aChannelBlockedWhileHomeIsOpenLeavesAtOnce() async {
        let items = [short(1), short(2), short(3), short(4), short(5, channel: "other")]
        let model = ShortsRowModel(catalog: ShortsCatalog(.success(ShortsPage(items: items, next: nil))))
        let blocks = noBlocks()
        await model.load()
        #expect(model.shown(blocks) == .loaded(items))
        blocks.blockChannel(id: "other", name: "other")
        #expect(model.shown(blocks) == .loaded(Array(items.prefix(4))))
        // Too few left: the space closes.
        blocks.blockChannel(id: "c", name: "c")
        #expect(model.shown(blocks) == .hidden)
    }

    @Test func anErrorShowsNoRowAndPullToRefreshTriesAgain() async {
        let model = ShortsRowModel(catalog: ShortsCatalog(.failure(.http(status: 503)), page(1...4)))
        await model.load()
        #expect(model.state == .hidden)
        await model.load()
        #expect(model.state != .hidden)
    }

    @Test func aFailedRefreshKeepsTheRowUntilItsPicturesExpire() async {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var clock = start
        let model = ShortsRowModel(
            catalog: ShortsCatalog(page(1...5, expiresAt: start + 3600), .failure(.http(status: 500))),
            now: { clock })
        await model.load()
        #expect(model.nextRead() == 3600)
        await model.load()
        #expect(model.state != .hidden)
        clock = start + 3601
        await model.load()
        #expect(model.state == .hidden)
        #expect(model.nextRead() == nil)
    }

    @Test func comingBackToHomeKeepsTheRowAndAnotherAccountReadsItAnew() async throws {
        let catalog = ShortsCatalog(page(1...5, expiresAt: Date() + 3600))
        let model = ShortsRowModel(catalog: catalog)
        for (account, reads) in [(0, 1), (0, 1), (1, 2)] {
            let visit = Task { await model.keepFresh(account: account) }
            for _ in 0..<200 where catalog.calls.count < reads { try await Task.sleep(for: .milliseconds(10)) }
            try await Task.sleep(for: .milliseconds(50))
            visit.cancel()
            await visit.value
            #expect(catalog.calls.count == reads)
        }
    }

    @Test func theRowFollowsTheFirstLineOfTheFirstRowOfVideos() {
        let trending = HomeRail(kind: .trending, videos: (1...8).map { short($0) })
        let recent = HomeRail(kind: .recent, videos: (1...8).map { short($0) })
        // Stacked, as on iPhone: after the second card.
        #expect(ShortsPlacement(rails: [trending, recent], columns: 1)?.cards == 2)
        #expect(ShortsPlacement(rails: [trending, recent], columns: 4)?.cards == 4)
        #expect(ShortsPlacement(rails: [trending, recent], columns: 4)?.railID == trending.id)
        // The first row holds the featured video alone: the next is the first row of videos.
        let alone = HomeRail(kind: .trending, videos: [short(1)])
        #expect(ShortsPlacement(rails: [alone, recent], columns: 3)?.railID == recent.id)
        #expect(ShortsPlacement(rails: [alone], columns: 3) == nil)
    }

    @Test func columnsAreThoseOfTheGrid() {
        #expect(ShortsPlacement.columns(width: 0, card: 260, spacing: 16) == 1)
        #expect(ShortsPlacement.columns(width: 361, card: 260, spacing: 16) == 1)
        #expect(ShortsPlacement.columns(width: 536, card: 260, spacing: 16) == 2)
        #expect(ShortsPlacement.columns(width: 1088, card: 260, spacing: 16) == 4)
    }

    /// The end of the row always cuts a card, so it is seen to go on.
    @Test(arguments: [ShortCardSize.phone, .pad, .mac]) func aCardAlwaysPeeksIn(_ size: ShortCardSize) {
        for width in stride(from: CGFloat(359), to: 1800, by: 1) {
            let gap = size.gap(across: width)
            let whole = ((width + gap) / (size.width + gap)).rounded(.down)
            let peek = width - whole * (size.width + gap)
            #expect(gap >= 2 && gap <= size.gap)
            #expect(peek >= 15, "\(width) points: \(whole) whole cards and \(peek)")
        }
    }

    @Test func aCardIsNineBySixteen() {
        #expect(ShortCardSize.phone.width == 151)
        #expect(ShortCardSize.pad.width == 163)
        #expect(ShortCardSize.mac.width == 147)
        #expect(ShortCardSize.tv.width == 331)
    }
}

@MainActor @Suite struct ShortsFeedTests {
    @Test func theOpenedCardIsFirstAndTheListGoesOnFromIt() async throws {
        let row = (1...12).map { short($0) }
        let queue = try #require(ShortsQueue(row, openedID: "s3"))
        let catalog = ShortsCatalog(page(13...20))
        let feed = ShortsFeedModel(service: catalog, queue: queue, isShown: { _ in true })
        #expect(feed.current?.id == "s3")
        await feed.fill()
        #expect(catalog.calls.isEmpty, "nine are still ready")
        feed.previous()
        #expect(feed.current?.id == "s2")
        for _ in 0..<8 { feed.next() }
        #expect(feed.current?.id == "s10")
        await feed.fill()
        #expect(catalog.calls == [.init(after: "s12", limit: 20)])
        feed.next()
        feed.next()
        feed.next()
        #expect(feed.current?.id == "s13")
    }

    @Test func fromTheMenuItStartsAtTheNewest() async {
        let catalog = ShortsCatalog(page(1...20, next: "s20"))
        let feed = ShortsFeedModel(service: catalog, isShown: { _ in true })
        await feed.fill()
        #expect(feed.current?.id == "s1")
        #expect(!feed.hasPrevious)
        #expect(catalog.calls == [.init(after: nil, limit: 20)])
    }

    @Test func theEndStaysOnTheLastShort() async throws {
        let queue = try #require(ShortsQueue([short(1), short(2)], openedID: "s2"))
        let feed = ShortsFeedModel(service: ShortsCatalog(page(1...2, next: "s2")), queue: queue, isShown: { _ in true })
        await feed.fill()
        // The answer had nothing new: reading on would never end.
        #expect(!feed.hasMore)
        feed.next()
        #expect(feed.current?.id == "s2")
        #expect(feed.videos.count == 2)
    }

    @Test func aFailureIsTriedAgainAndLosesNothing() async {
        let catalog = ShortsCatalog(page(1...3, next: "s3"), .failure(.http(status: 500)), page(4...5))
        let feed = ShortsFeedModel(service: catalog, isShown: { _ in true })
        await feed.loadMore()
        await feed.loadMore()
        #expect(feed.failed)
        #expect(feed.videos.count == 3)
        await feed.loadMore()
        #expect(!feed.failed)
        #expect(feed.videos.map(\.id) == ["s1", "s2", "s3", "s4", "s5"])
        #expect(catalog.calls.map(\.after) == [nil, "s3", "s3"])
    }

    @Test func blockedChannelsAreSkipped() async throws {
        let list = [short(1), short(2, channel: "blocked"), short(3)]
        let blocks = noBlocks()
        blocks.blockChannel(id: "blocked", name: "blocked")
        let queue = try #require(ShortsQueue(list, openedID: "s1"))
        let feed = ShortsFeedModel(
            service: ShortsCatalog(page(4...4)), queue: queue, isShown: { !blocks.filterVideos([$0]).isEmpty })
        #expect(feed.visible.map(\.id) == ["s1", "s3"])
        feed.next()
        #expect(feed.current?.id == "s3")
        feed.previous()
        #expect(feed.current?.id == "s1")
    }

    @Test func aDestinationSurvivesBeingSaved() throws {
        let queue = try #require(ShortsQueue([short(1), short(2)], openedID: "s2"))
        let saved = try JSONEncoder().encode(ViewerDestination.short(queue))
        #expect(try JSONDecoder().decode(ViewerDestination.self, from: saved) == .short(queue))
        #expect(ShortsQueue([short(1)], openedID: "gone") == nil)
    }
}
