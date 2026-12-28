import AUNCoreBridge
import Foundation
import Observation

/// The channels at the top of the Subscriptions page, in the server's order and read page by page.
@MainActor @Observable
final class SubscribedChannelsRowModel {
    enum Phase: Equatable { case loading, failed, loaded }

    private(set) var phase = Phase.loading
    private(set) var hasMore = false
    private(set) var isLoadingMore = false
    /// A later page could not be read; what is there stays.
    private(set) var moreFailed = false

    private var known: [SubscribedChannel] = []
    private var total = 0
    private var reader: SubscriptionChangeReader

    @ObservationIgnored private var page = 0
    /// The latest read: an answer to an older one is dropped.
    @ObservationIgnored private var request = 0
    @ObservationIgnored private var lastRead: Date?
    private let service: any SubscriptionFeedServing
    private let blocks: ViewerBlockStore

    /// Pages without one channel to show that are read past in one go; only a server at fault has more.
    private static let emptyPages = 20
    private static let staleAfter: TimeInterval = 60

    init(
        service: any SubscriptionFeedServing, changes: SubscriptionChanges = .shared, blocks: ViewerBlockStore = .shared
    ) {
        self.service = service
        self.blocks = blocks
        reader = SubscriptionChangeReader(changes)
    }

    /// Without the channels blocked on this device and those the viewer is unsubscribing from.
    var channels: [SubscribedChannel] { shown(known) }

    private func shown(_ channels: [SubscribedChannel]) -> [SubscribedChannel] {
        channels.filter { channel in
            !reader.leaving.contains(channel.id)
                && !blocks.isChannelBlocked(id: channel.id, name: channel.name.isEmpty ? nil : channel.name)
        }
    }

    /// Every subscription, also those that cannot be shown.
    var count: Int { max(0, total - reader.leaving.count) }

    /// Read, and there is not one subscription.
    var hasNone: Bool { phase == .loaded && count < 1 }

    /// Reads from the start, as many pages as are shown. What is shown stays until the answer, and when there is none.
    func load(now: Date = .now) async {
        request += 1
        let mine = request
        if phase == .failed { phase = .loading }
        isLoadingMore = false
        let shownPages = max(1, page)
        var read: [SubscribedChannel] = []
        var number = 0
        var failedLater = false
        var answer: SubscribedChannelsRowPage?
        repeat {
            do {
                let next = try await service.row(page: number + 1)
                guard mine == request else { return }
                answer = next
                number += 1
                read = Self.adding(next.data, to: read)
            } catch {
                guard mine == request else { return }
                guard number > 0 else {
                    // Left before the answer: read again when the page is back.
                    if !Task.isCancelled, phase != .loaded { phase = .failed }
                    return
                }
                failedLater = true
            }
        } while !failedLater && answer?.hasMore == true
            && (number < shownPages || (shown(read).isEmpty && number < Self.emptyPages))
        guard let answer else { return }
        known = read
        total = answer.total
        page = number
        hasMore = answer.hasMore
        moreFailed = failedLater
        lastRead = now
        phase = .loaded
    }

    /// Reads on until there is another channel to show.
    func loadMore() async {
        guard phase == .loaded, hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        moreFailed = false
        let mine = request
        let before = channels.count
        var pages = 0
        repeat {
            do {
                let next = try await service.row(page: page + 1)
                guard mine == request else { return }
                known = Self.adding(next.data, to: known)
                total = next.total
                hasMore = next.hasMore
                page += 1
                pages += 1
            } catch {
                guard mine == request else { return }
                moreFailed = !Task.isCancelled
                break
            }
        } while hasMore && channels.count == before && pages < Self.emptyPages
        isLoadingMore = false
    }

    /// Back in the app after more than a minute: who is live has likely changed.
    func refreshIfStale(now: Date = .now) async {
        guard let lastRead, now.timeIntervalSince(lastRead) > Self.staleAfter else { return }
        await load(now: now)
    }

    /// Follows what the viewer did elsewhere. Returns whether the subscriptions themselves changed.
    @discardableResult
    func followChanges() async -> Bool {
        var changed = false
        for change in reader.read() {
            switch change {
            case .left(let id):
                changed = true
                known.removeAll { $0.id == id }
                total = max(0, total - 1)
            case .joined: changed = true
            case .visited(let id): clearNew { $0 == id }
            case .visitedAll: clearNew { _ in true }
            case .leaving, .stayed: break
            }
        }
        if changed { await load() }
        return changed
    }

    private func clearNew(_ matches: (String) -> Bool) {
        for index in known.indices where known[index].hasNew && matches(known[index].id) { known[index].hasNew = false }
    }

    /// The order can move between two pages, so a channel can come twice.
    private static func adding(_ more: [SubscribedChannel], to channels: [SubscribedChannel]) -> [SubscribedChannel] {
        var ids = Set(channels.map(\.id))
        return channels + more.filter { ids.insert($0.id).inserted }
    }
}
