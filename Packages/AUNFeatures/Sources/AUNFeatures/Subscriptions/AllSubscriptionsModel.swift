import AUNCoreBridge
import Foundation
import Observation

/// All subscriptions: every channel, searched, filtered and ordered by the server.
@MainActor @Observable
final class AllSubscriptionsModel {
    enum Phase: Equatable { case loading, failed, loaded }

    private(set) var phase = Phase.loading
    /// Another question is being asked while the last answer is still shown.
    private(set) var isLoading = false
    private(set) var hasMore = false
    private(set) var isLoadingMore = false
    private(set) var moreFailed = false
    /// An unsubscribe, its Undo or "mark all as seen" that did not go through.
    private(set) var failure: String?
    /// The last channel unsubscribed from here, until it is put back or the offer is closed.
    private(set) var undoable: Undoable?

    /// A channel that left the list, with its place in it.
    struct Undoable: Identifiable, Equatable {
        let channel: SubscribedChannel
        let index: Int
        let ended: EndedSubscription
        var id: String { channel.id }
    }

    var query = SubscribedChannelsQuery()

    private var known: [SubscribedChannel] = []
    private var total = 0
    private var serverCounts: SubscribedChannelsPage.Counts?
    private var reader: SubscriptionChangeReader

    /// The question the list on screen answers.
    @ObservationIgnored private var answered: SubscribedChannelsQuery?
    @ObservationIgnored private var page = 0
    @ObservationIgnored private var request = 0
    private let service: any SubscriptionFeedServing
    private let changes: SubscriptionChanges
    private let blocks: ViewerBlockStore

    init(
        service: any SubscriptionFeedServing, changes: SubscriptionChanges = .shared, blocks: ViewerBlockStore = .shared
    ) {
        self.service = service
        self.changes = changes
        self.blocks = blocks
        reader = SubscriptionChangeReader(changes)
    }

    var channels: [SubscribedChannel] {
        known.filter { channel in
            !reader.leaving.contains(channel.id)
                && !blocks.isChannelBlocked(id: channel.id, name: channel.name.isEmpty ? nil : channel.name)
        }
    }

    /// How many each filter has. Nil when the server only has the plain list: then nothing can be searched or ordered.
    var counts: SubscribedChannelsPage.Counts? {
        guard var counts = serverCounts else { return nil }
        for channel in known where reader.leaving.contains(channel.id) {
            counts.all -= 1
            if channel.hasNew { counts.new -= 1 }
            if channel.isLive { counts.live -= 1 }
        }
        return .init(all: max(0, counts.all), new: max(0, counts.new), live: max(0, counts.live))
    }

    /// Every subscription, whatever is searched for. Nil until it is known.
    var count: Int? {
        if let counts { return counts.all }
        return phase == .loaded && serverCounts == nil ? max(0, total - reader.leaving.count) : nil
    }

    var isEmpty: Bool { phase == .loaded && !isLoading && !hasMore && channels.isEmpty }
    /// Nothing at all, not only nothing that matches.
    var hasNone: Bool { isEmpty && (count ?? 0) < 1 }

    /// The page opened, or something else is asked for. On the way back from a channel the list stays where it was.
    func ask(after delay: Duration = .milliseconds(300)) async {
        guard answered != query || phase != .loaded else { return }
        if let answered, answered.text != query.text {
            // One question for a word, not one for each letter.
            do { try await Task.sleep(for: delay) } catch { return }
        }
        await load()
    }

    /// Reads from the start.
    func load() async {
        request += 1
        let mine = request
        let asked = query
        isLoading = true
        isLoadingMore = false
        if phase == .failed { phase = .loading }
        do {
            let answer = try await service.channels(asked, page: 1)
            guard mine == request else { return }
            known = []
            take(answer, page: 1)
            answered = asked
            phase = .loaded
        } catch {
            guard mine == request else { return }
            // The list for the same question stays; one for another would be wrong.
            if !Task.isCancelled, answered != asked { phase = .failed }
        }
        isLoading = false
        // Every channel of the first page is one that cannot be shown.
        if !moreFailed, channels.isEmpty { await loadMore() }
    }

    func loadMore() async {
        guard phase == .loaded, hasMore, !isLoading, !isLoadingMore else { return }
        isLoadingMore = true
        moreFailed = false
        let mine = request
        let before = channels.count
        repeat {
            do {
                let next = page + 1
                let answer = try await service.channels(query, page: next)
                guard mine == request else { return }
                take(answer, page: next)
            } catch {
                guard mine == request else { return }
                moreFailed = !Task.isCancelled
                break
            }
        } while hasMore && channels.count == before
        isLoadingMore = false
    }

    private func take(_ answer: SubscribedChannelsPage, page asked: Int) {
        var ids = Set(known.map(\.id))
        known += answer.data.filter { ids.insert($0.id).inserted }
        total = answer.total
        serverCounts = answer.counts
        page = asked
        // A page can be empty, as its channels cannot be shown; a server that stays on one page has no more.
        hasMore = answer.nextPage.map { $0 > asked } ?? false
        moreFailed = false
    }

    func followChanges() async {
        var joined = false
        for change in reader.read() {
            switch change {
            case .left(let id): remove(id)
            // Put back here by Undo, it is in its place already.
            case .joined(let id): joined = joined || !known.contains { $0.id == id }
            case .visited(let id): clearNew { $0 == id }
            case .visitedAll: clearNew { _ in true }
            case .leaving, .stayed: break
            }
        }
        if joined || (phase == .loaded && channels.isEmpty && hasMore) { await load() }
    }

    /// The server's later pages move up by one, so the last page read is read again before the next.
    private func remove(_ id: String) {
        total = max(0, total - 1)
        serverCounts?.all -= 1
        page = max(0, page - 1)
        guard let index = known.firstIndex(where: { $0.id == id }) else { return }
        if known[index].hasNew { serverCounts?.new -= 1 }
        if known[index].isLive { serverCounts?.live -= 1 }
        known.remove(at: index)
    }

    private func clearNew(_ matches: (String) -> Bool) {
        for index in known.indices where known[index].hasNew && matches(known[index].id) {
            known[index].hasNew = false
            serverCounts?.new -= 1
        }
    }

    func unsubscribe(_ channel: SubscribedChannel) async {
        failure = nil
        undoable = nil
        let index = known.firstIndex { $0.id == channel.id } ?? known.count
        do {
            let ended = try await changes.changing(channel.id, to: false) {
                try await service.unsubscribe(channelID: channel.id)
            }
            undoable = Undoable(channel: channel, index: index, ended: ended)
        } catch {
            failure = "viewer.subscriptions.unsubscribeFailed"
        }
    }

    /// Subscribes again, and puts the channel back where it was.
    func undo() async {
        guard let undone = undoable else { return }
        undoable = nil
        await followChanges()
        put(undone.channel, at: undone.index)
        do {
            try await service.resubscribe(undone.ended)
            changes.tell(.joined(undone.id))
        } catch {
            remove(undone.id)
            failure = "viewer.subscriptions.undoFailed"
        }
    }

    func closeUndo() { undoable = nil }
    func closeFailure() { failure = nil }

    private func put(_ channel: SubscribedChannel, at index: Int) {
        guard !known.contains(where: { $0.id == channel.id }) else { return }
        known.insert(channel, at: min(index, known.count))
        total += 1
        serverCounts?.all += 1
        if channel.hasNew { serverCounts?.new += 1 }
        if channel.isLive { serverCounts?.live += 1 }
    }

    func markAllSeen() async {
        failure = nil
        do {
            try await service.markAllVisited()
            changes.tell(.visitedAll)
            await load()
        } catch {
            failure = "viewer.subscriptions.markSeenFailed"
        }
    }

    /// Ends the search and the filter, for a list that has nothing for them.
    func showAll() {
        query.text = ""
        query.filter = .all
    }

    /// The end of the list came into view.
    func reachedEnd(_ channel: SubscribedChannel) async {
        if channel.id == channels.last?.id, !moreFailed { await loadMore() }
    }
}
