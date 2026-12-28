import AUNCoreBridge

/// Answers from a script, and keeps what was asked.
actor SubscriptionScript: SubscriptionFeedServing {
    var pages: [[SubscribedChannel]]
    var total: Int
    var feeds: [SubscriptionFeedPage] = [.init(data: [], cursor: nil)]
    var rowFailures: Set<Int> = []
    var feedFails = false
    var listFails = false
    var changeFails = false
    /// Counted by the server, without a row of their own.
    var unshown: Set<String> = []
    var counts: SubscribedChannelsPage.Counts?
    private(set) var rowAsked: [Int] = []
    private(set) var listAsked: [String] = []
    private(set) var feedAsked: [String?] = []
    private(set) var ended: [EndedSubscription] = []
    private var gate: CheckedContinuation<Void, Never>?
    private var holds = false

    init(_ pages: [[SubscribedChannel]], total: Int? = nil) {
        self.pages = pages
        self.total = total ?? pages.joined().count
    }

    func set(pages: [[SubscribedChannel]], total: Int? = nil) {
        self.pages = pages
        self.total = total ?? pages.joined().count
    }
    func set(feeds: [SubscriptionFeedPage]) { self.feeds = feeds }
    func fail(rows: Set<Int>) { rowFailures = rows }
    func fail(feed: Bool = false, list: Bool = false, changes: Bool = false) {
        (feedFails, listFails, changeFails) = (feed, list, changes)
    }
    func set(unshown: Set<String>) { self.unshown = unshown }
    func set(counts: SubscribedChannelsPage.Counts?) { self.counts = counts }

    /// The next change waits for `release`.
    func hold() { holds = true }
    func isHolding() -> Bool { gate != nil }
    func release() {
        holds = false
        gate?.resume()
        gate = nil
    }

    func feed(cursor: String?) throws -> SubscriptionFeedPage {
        feedAsked.append(cursor)
        if feedFails { throw CoreError.offline }
        return feeds[cursor.flatMap(Int.init) ?? 0]
    }

    func row(page: Int) throws -> SubscribedChannelsRowPage {
        rowAsked.append(page)
        if rowFailures.contains(page) { throw CoreError.http(status: 503) }
        guard page <= pages.count else { return .init(data: [], total: total, hasMore: false) }
        return .init(data: pages[page - 1], total: total, hasMore: page < pages.count)
    }

    func channels(_ query: SubscribedChannelsQuery, page: Int) throws -> SubscribedChannelsPage {
        listAsked.append("\(query.sort) \(query.filter) \(query.text) \(page)")
        if listFails { throw CoreError.http(status: 503) }
        let all = pages.flatMap(\.self).filter {
            (query.filter != .live || $0.isLive) && (query.text.isEmpty || $0.name.contains(query.text))
        }
        let start = min(all.count, (page - 1) * 2)
        let shown = all[start..<min(all.count, start + 2)].filter { !unshown.contains($0.id) }
        return .init(
            data: shown, total: all.count, page: page, pageSize: 2, counts: counts)
    }

    func markVisited(channelID: String) {}
    func markAllVisited() throws { if changeFails { throw CoreError.offline } }

    func unsubscribe(channelID: String) async throws -> EndedSubscription {
        if holds { await withCheckedContinuation { gate = $0 } }
        if changeFails { throw CoreError.offline }
        pages = pages.map { $0.filter { $0.id != channelID } }
        total -= 1
        return EndedSubscription(channelID: channelID, channels: ["mine"], asViewer: false, bell: .all)
    }

    func resubscribe(_ ended: EndedSubscription) throws {
        if changeFails { throw CoreError.offline }
        self.ended.append(ended)
    }

    static func channel(_ id: String, live: Bool = false, new: Bool = false) -> SubscribedChannel {
        .init(id: id, name: id.capitalized, isLive: live, hasNew: new)
    }
}
