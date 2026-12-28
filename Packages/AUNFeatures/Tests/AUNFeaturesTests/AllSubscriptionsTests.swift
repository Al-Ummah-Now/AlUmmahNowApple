import AUNCoreBridge
import Foundation
import Testing

@testable import AUNFeatures

/// All subscriptions: what the page shows for each answer, and an unsubscribe with its Undo.
@MainActor
struct AllSubscriptionsTests {
    private let changes = SubscriptionChanges()
    private let blocks: ViewerBlockStore

    init() throws {
        blocks = ViewerBlockStore(defaults: try #require(UserDefaults(suiteName: "subscriptions-\(UUID().uuidString)")))
    }

    private func row(_ script: SubscriptionScript) -> SubscribedChannelsRowModel {
        SubscribedChannelsRowModel(service: script, changes: changes, blocks: blocks)
    }
    private func list(_ script: SubscriptionScript) -> AllSubscriptionsModel {
        AllSubscriptionsModel(service: script, changes: changes, blocks: blocks)
    }

    @Test func allSubscriptionsAreReadToTheEndAndNotAgainOnTheWayBack() async {
        let script = SubscriptionScript([["a", "b", "c", "d", "e"].map { SubscriptionScript.channel($0) }])
        let model = list(script)
        await model.ask()
        await model.ask()
        #expect(model.channels.map(\.id) == ["a", "b"])
        #expect(await script.listAsked.count == 1)
        await model.reachedEnd(SubscriptionScript.channel("a"))
        #expect(await script.listAsked.count == 1)
        await model.reachedEnd(SubscriptionScript.channel("b"))
        await model.loadMore()
        #expect(model.channels.map(\.id) == ["a", "b", "c", "d", "e"])
        #expect(!model.hasMore)
        #expect(model.count == 5)
    }

    @Test func pagesOfBlockedChannelsAreReadPast() async {
        let script = SubscriptionScript([["a", "b", "c", "d", "e"].map { SubscriptionScript.channel($0) }])
        await script.set(unshown: ["a", "b", "c", "d"])
        let model = list(script)
        await model.ask()
        #expect(model.channels.map(\.id) == ["e"])
        #expect(!model.hasMore)
    }

    @Test func aSearchWithoutAnAnswerIsNotNoSubscriptions() async {
        let script = SubscriptionScript([[SubscriptionScript.channel("a")]])
        await script.set(counts: .init(all: 1, new: 0, live: 0))
        let model = list(script)
        await model.ask()
        model.query.text = "zzz"
        await model.ask(after: .zero)
        #expect(model.isEmpty)
        #expect(!model.hasNone)
        #expect(model.count == 1)
        model.showAll()
        await model.ask(after: .zero)
        #expect(model.channels.map(\.id) == ["a"])
    }

    @Test func aFailedListTriesAgainAndAFailedRefreshKeepsIt() async {
        let script = SubscriptionScript([[SubscriptionScript.channel("a")]])
        await script.fail(list: true)
        let model = list(script)
        await model.ask()
        #expect(model.phase == .failed)
        await script.fail()
        await model.load()
        #expect(model.phase == .loaded)
        await script.fail(list: true)
        await model.load()
        #expect(model.phase == .loaded)
        // Another question has no answer to keep
        model.query.filter = .live
        await model.ask(after: .zero)
        #expect(model.phase == .failed)
    }

    @Test func aFailedLaterPageKeepsTheList() async {
        let script = SubscriptionScript([["a", "b", "c"].map { SubscriptionScript.channel($0) }])
        let model = list(script)
        await model.ask()
        await script.fail(list: true)
        await model.loadMore()
        #expect(model.moreFailed)
        #expect(model.channels.map(\.id) == ["a", "b"])
        await script.fail()
        await model.loadMore()
        #expect(model.channels.map(\.id) == ["a", "b", "c"])
    }

    @Test func unsubscribingLowersTheCountsAndLeavesNoGap() async {
        let script = SubscriptionScript([
            [SubscriptionScript.channel("a", live: true), SubscriptionScript.channel("b", new: true)]
                + ["c", "d", "e"].map { SubscriptionScript.channel($0) }
        ])
        await script.set(counts: .init(all: 5, new: 1, live: 1))
        let model = list(script)
        let rowModel = row(script)
        await rowModel.load()
        await model.ask()
        await model.unsubscribe(SubscriptionScript.channel("b", new: true))
        await model.followChanges()
        #expect(model.channels.map(\.id) == ["a"])
        #expect(model.counts == .init(all: 4, new: 0, live: 1))
        #expect(model.undoable?.channel.id == "b")
        await rowModel.followChanges()
        #expect(rowModel.channels.map(\.id) == ["a", "c", "d", "e"])
        await model.loadMore()
        await model.loadMore()
        #expect(model.channels.map(\.id) == ["a", "c", "d", "e"])
    }

    @Test func undoPutsTheChannelBackInItsPlace() async {
        let script = SubscriptionScript([["a", "b"].map { SubscriptionScript.channel($0) }])
        await script.set(counts: .init(all: 2, new: 0, live: 0))
        let model = list(script)
        await model.ask()
        await model.unsubscribe(SubscriptionScript.channel("a"))
        await model.followChanges()
        #expect(model.channels.map(\.id) == ["b"])
        await model.undo()
        await model.followChanges()
        #expect(model.channels.map(\.id) == ["a", "b"])
        #expect(model.counts?.all == 2)
        #expect(model.undoable == nil)
        #expect(await script.ended == [EndedSubscription(channelID: "a", channels: ["mine"], asViewer: false, bell: .all)])
        // The place on the page is kept: nothing was read again
        #expect(await script.listAsked.count == 1)
    }

    @Test func aFailedUndoLeavesTheChannelOutAndSaysSo() async {
        let script = SubscriptionScript([["a", "b"].map { SubscriptionScript.channel($0) }])
        let model = list(script)
        await model.ask()
        await model.unsubscribe(SubscriptionScript.channel("a"))
        await script.fail(changes: true)
        await model.undo()
        #expect(model.channels.map(\.id) == ["b"])
        #expect(model.failure == "viewer.subscriptions.undoFailed")
    }

    @Test func aRefusedUnsubscribeStaysInTheListAndSaysSo() async {
        let script = SubscriptionScript([["a", "b"].map { SubscriptionScript.channel($0) }])
        let model = list(script)
        await model.ask()
        await script.fail(changes: true)
        await model.unsubscribe(SubscriptionScript.channel("a"))
        await model.followChanges()
        #expect(model.channels.map(\.id) == ["a", "b"])
        #expect(model.failure == "viewer.subscriptions.unsubscribeFailed")
        #expect(model.undoable == nil)
    }
}
