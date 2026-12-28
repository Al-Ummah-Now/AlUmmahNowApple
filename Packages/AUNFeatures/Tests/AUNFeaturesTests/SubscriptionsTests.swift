import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNFeatures

/// The channels above the subscription feed, and the feed: what they show for each answer, and how they
/// follow what the viewer does elsewhere.
@MainActor
struct SubscriptionsTests {
    private static func video(_ id: String, channel: String = "Someone") throws -> ViewerExplorePage.Entry {
        try JSONDecoder().decode(
            ViewerExplorePage.Entry.self,
            from: Data(#"{"id":"\#(id)","title":"\#(id)","channelName":"\#(channel)"}"#.utf8))
    }

    private let changes = SubscriptionChanges()
    private let blocks: ViewerBlockStore

    init() throws {
        blocks = ViewerBlockStore(defaults: try #require(UserDefaults(suiteName: "subscriptions-\(UUID().uuidString)")))
    }

    private func row(_ script: SubscriptionScript) -> SubscribedChannelsRowModel {
        SubscribedChannelsRowModel(service: script, changes: changes, blocks: blocks)
    }

    // MARK: The row

    @Test func theRowShowsTheServersOrderWithTheCountOfAll() async {
        let model = row(
            SubscriptionScript(
                [
                    [
                        SubscriptionScript.channel("zed", live: true), SubscriptionScript.channel("mid", new: true),
                        SubscriptionScript.channel("abc"),
                    ]
                ], total: 9))
        #expect(model.phase == .loading)
        await model.load()
        #expect(model.phase == .loaded)
        #expect(model.channels.map(\.id) == ["zed", "mid", "abc"])
        #expect(model.count == 9)
        #expect(!model.hasMore)
    }

    @Test func manyChannelsAreReadPageByPageAndEachIsShownOnce() async {
        let script = SubscriptionScript([
            [SubscriptionScript.channel("a"), SubscriptionScript.channel("b")],
            [SubscriptionScript.channel("b"), SubscriptionScript.channel("c")], [SubscriptionScript.channel("d")],
        ])
        let model = row(script)
        await model.load()
        #expect(model.channels.map(\.id) == ["a", "b"])
        await model.loadMore()
        await model.loadMore()
        await model.loadMore()
        #expect(model.channels.map(\.id) == ["a", "b", "c", "d"])
        #expect(await script.rowAsked == [1, 2, 3])
    }

    /// Channels that cannot be shown leave pages empty; the row goes on while the server says there is more.
    @Test func anEmptyPageIsReadPast() async {
        let model = row(
            SubscriptionScript([[], [], [SubscriptionScript.channel("a")], [], [SubscriptionScript.channel("b")]], total: 70))
        await model.load()
        #expect(model.channels.map(\.id) == ["a"])
        await model.loadMore()
        #expect(model.channels.map(\.id) == ["a", "b"])
        #expect(model.count == 70)
    }

    @Test func aFailedRowSaysSoAndTriesAgain() async {
        let script = SubscriptionScript([[SubscriptionScript.channel("a")]])
        await script.fail(rows: [1])
        let model = row(script)
        await model.load()
        #expect(model.phase == .failed)
        #expect(!model.hasNone)
        await script.fail(rows: [])
        await model.load()
        #expect(model.phase == .loaded)
        #expect(model.channels.map(\.id) == ["a"])
    }

    @Test func aFailedLaterPageKeepsTheRow() async {
        let script = SubscriptionScript([[SubscriptionScript.channel("a")], [SubscriptionScript.channel("b")]])
        await script.fail(rows: [2])
        let model = row(script)
        await model.load()
        await model.loadMore()
        #expect(model.moreFailed)
        #expect(model.phase == .loaded)
        #expect(model.channels.map(\.id) == ["a"])
        await script.fail(rows: [])
        await model.loadMore()
        #expect(!model.moreFailed)
        #expect(model.channels.map(\.id) == ["a", "b"])
    }

    @Test func aFailedRefreshKeepsTheRow() async {
        let script = SubscriptionScript([[SubscriptionScript.channel("a")]])
        let model = row(script)
        await model.load()
        await script.fail(rows: [1])
        await model.load()
        #expect(model.phase == .loaded)
        #expect(model.channels.map(\.id) == ["a"])
    }

    @Test func aRefreshReadsAsManyPagesAsAreShown() async {
        let script = SubscriptionScript([
            [SubscriptionScript.channel("a")], [SubscriptionScript.channel("b")], [SubscriptionScript.channel("c")],
        ])
        let model = row(script)
        await model.load()
        await model.loadMore()
        await model.load()
        #expect(model.channels.map(\.id) == ["a", "b"])
        #expect(model.hasMore)
    }

    @Test func theRowIsReadAgainInFrontAfterAMinute() async {
        let script = SubscriptionScript([[SubscriptionScript.channel("a")]])
        let model = row(script)
        let start = Date(timeIntervalSince1970: 1_000)
        await model.load(now: start)
        await model.refreshIfStale(now: start.addingTimeInterval(59))
        #expect(await script.rowAsked == [1])
        await model.refreshIfStale(now: start.addingTimeInterval(61))
        #expect(await script.rowAsked == [1, 1])
    }

    @Test func aChannelBlockedHereIsHiddenAtOnce() async {
        let model = row(
            SubscriptionScript([
                [SubscriptionScript.channel("a"), SubscriptionScript.channel("b")], [SubscriptionScript.channel("c")],
            ]))
        await model.load()
        blocks.blockChannel(id: "a", name: "A")
        #expect(model.channels.map(\.id) == ["b"])
        blocks.blockChannel(id: "b", name: "B")
        await model.loadMore()
        #expect(model.channels.map(\.id) == ["c"])
    }

    // MARK: What the viewer does elsewhere

    @Test func unsubscribingLeavesTheRowBeforeTheAnswer() async throws {
        let script = SubscriptionScript([[SubscriptionScript.channel("a"), SubscriptionScript.channel("b")]])
        let model = row(script)
        await model.load()
        await script.hold()
        let sending = Task { try await changes.changing("a", to: false) { try await script.unsubscribe(channelID: "a") } }
        while await !script.isHolding() { await Task.yield() }
        await model.followChanges()
        #expect(model.channels.map(\.id) == ["b"])
        #expect(model.count == 1)
        // An answer from before the unsubscribe does not bring it back
        await model.load()
        #expect(model.channels.map(\.id) == ["b"])
        await script.release()
        _ = try await sending.value
        #expect(await model.followChanges())
        #expect(model.channels.map(\.id) == ["b"])
        #expect(model.count == 1)
    }

    @Test func aRefusedUnsubscribePutsTheChannelBack() async {
        let script = SubscriptionScript([[SubscriptionScript.channel("a"), SubscriptionScript.channel("b")]])
        let model = row(script)
        await model.load()
        await script.fail(changes: true)
        _ = try? await changes.changing("a", to: false) { try await script.unsubscribe(channelID: "a") }
        #expect(await !model.followChanges())
        #expect(model.channels.map(\.id) == ["a", "b"])
        #expect(model.count == 2)
    }

    @Test func subscribingReadsTheRowAgain() async throws {
        let script = SubscriptionScript([[SubscriptionScript.channel("a")]])
        let model = row(script)
        await model.load()
        await script.set(pages: [[SubscriptionScript.channel("new"), SubscriptionScript.channel("a")]])
        try await changes.changing("new", to: true) {}
        #expect(await model.followChanges())
        #expect(model.channels.map(\.id) == ["new", "a"])
        #expect(model.count == 2)
    }

    @Test func theLastUnsubscribeEndsTheRow() async throws {
        let script = SubscriptionScript([[SubscriptionScript.channel("a")]])
        let model = row(script)
        await model.load()
        _ = try await changes.changing("a", to: false) { try await script.unsubscribe(channelID: "a") }
        await model.followChanges()
        #expect(model.hasNone)
        #expect(SubscriptionFeedEmpty.of(model) == .notSubscribed)
    }

    @Test func openingAChannelClearsItsNewDotOnly() async {
        let model = row(
            SubscriptionScript([[SubscriptionScript.channel("a", new: true), SubscriptionScript.channel("b", new: true)]]))
        await model.load()
        changes.tell(.visited("a"))
        await model.followChanges()
        #expect(model.channels.map(\.hasNew) == [false, true])
        changes.tell(.visitedAll)
        await model.followChanges()
        #expect(model.channels.map(\.hasNew) == [false, false])
    }

    // MARK: The videos

    @Test func anEmptyFeedSaysNotSubscribedOnlyWhenThatIsTrue() async {
        let none = row(SubscriptionScript([]))
        #expect(SubscriptionFeedEmpty.of(none) == nil)
        await none.load()
        #expect(SubscriptionFeedEmpty.of(none) == .notSubscribed)

        let some = row(SubscriptionScript([[SubscriptionScript.channel("a")]]))
        await some.load()
        #expect(SubscriptionFeedEmpty.of(some) == .noVideosYet)

        // Subscribed, but none of the channels can be shown
        let hidden = row(SubscriptionScript([[]], total: 3))
        await hidden.load()
        #expect(hidden.channels.isEmpty)
        #expect(!hidden.hasNone)
        #expect(SubscriptionFeedEmpty.of(hidden) == .noVideosYet)

        let script = SubscriptionScript([[SubscriptionScript.channel("a")]])
        await script.fail(rows: [1])
        let failed = row(script)
        await failed.load()
        #expect(SubscriptionFeedEmpty.of(failed) == .noVideos)
    }

    @Test func theVideosAreReadOnceAndNotAgainOnTheWayBack() async throws {
        let script = SubscriptionScript([])
        await script.set(feeds: [
            .init(data: [try Self.video("1")], cursor: "1"),
            .init(data: [try Self.video("1"), try Self.video("2")], cursor: nil),
        ])
        let model = SubscriptionFeedModel(service: script, blocks: blocks)
        await model.open()
        await model.open()
        #expect(model.videos.map(\.id) == ["1"])
        #expect(model.hasMore)
        await model.loadMore()
        #expect(model.videos.map(\.id) == ["1", "2"])
        #expect(!model.hasMore)
        #expect(await script.feedAsked == [nil, "1"])
        await script.fail(feed: true)
        await model.load()
        #expect(model.failed)
        #expect(model.videos.map(\.id) == ["1", "2"])
    }

    @Test func videosOfABlockedChannelAreHidden() async throws {
        let script = SubscriptionScript([])
        await script.set(feeds: [.init(data: [try Self.video("1", channel: "Loud"), try Self.video("2")], cursor: nil)])
        let model = SubscriptionFeedModel(service: script, blocks: blocks)
        await model.open()
        blocks.blockChannel(id: nil, name: "Loud")
        #expect(model.videos.map(\.id) == ["2"])
        #expect(!model.isEmpty)
    }

    // MARK: Words

    @Test func aChannelIsReadWithItsState() {
        let en = L10n(.en)
        let ar = L10n(.ar)
        #expect(SubscriptionScript.channel("a").spoken(en) == "A")
        #expect(SubscriptionScript.channel("a", live: true).spoken(en) == "A, live now")
        #expect(SubscriptionScript.channel("a", new: true).spoken(en) == "A, new videos")
        #expect(
            SubscriptionScript.channel("a", live: true, new: true).spoken(ar)
                == "\u{2068}A\u{2069}، مباشر الآن، مرئيات جديدة")
        #expect(DisplayFormat.counted(42, "count.channels", en) == "42 channels")
        #expect(DisplayFormat.counted(1, "count.channels", en) == "1 channel")
        #expect(
            [1, 2, 5, 42].map { DisplayFormat.counted($0, "count.channels", ar) } == [
                "قناة واحدة", "قناتان", "\u{2068}٥\u{2069} قنوات", "\u{2068}٤٢\u{2069} قناة",
            ])
    }
}
