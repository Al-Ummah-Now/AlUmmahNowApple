import AUNCoreBridge
import Observation

/// All Shorts, page by page: the page behind "See all", and the player's list with the place in it.
@MainActor @Observable
final class ShortsFeedModel {
    static let pageSize = 20
    /// The next page is read once this many Shorts or fewer are left after the current one.
    static let fetchAhead = 2
    /// After this many pages in a row with nothing to show, reading waits for the viewer's next move.
    static let quietPages = 5

    private(set) var videos: [Video]
    private(set) var index: Int
    private(set) var isLoading = false
    private(set) var failed = false
    /// Only the server ends the list, with a page that names no next one.
    private(set) var hasMore = true
    /// Pages read so far.
    private(set) var pages = 0
    /// The last pages held nothing to show (blocked channels alone): the next move reads on.
    private(set) var isPaused = false
    /// Next was pressed where no Short was ready: the first one that comes is opened.
    private(set) var awaitsNext = false
    /// Whether the place in the list is a Short's: the one opened, or the first that may be shown.
    private var isPlaced: Bool
    @ObservationIgnored private var quiet = 0
    /// Another one after the player closed: what was asked for before does nothing.
    @ObservationIgnored private var visit = 0
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var cursor: String?
    /// The channel whose Shorts are not all read yet, and where they go on.
    @ObservationIgnored private var channel: (id: String, next: String?)?
    private let service: any ShortsServing
    private let isShown: (Video) -> Bool

    init(
        service: any ShortsServing, queue: ShortsQueue? = nil,
        isShown: @escaping (Video) -> Bool = { !ViewerBlockStore.shared.filterVideos([$0]).isEmpty }
    ) {
        self.service = service
        self.isShown = isShown
        videos = queue?.videos ?? []
        index = queue?.index ?? 0
        isPlaced = queue != nil
        switch queue?.source {
        case .newest?, nil: cursor = queue?.entries.last?.id
        case .list?: cursor = queue.map { $0.entries[$0.index].id }
        // After the channel's last one the public list starts at the newest: the cursor stays empty.
        case .channel(let id, let rest)?:
            channel =
                switch rest {
                case .unread: (id, nil)
                case .from(let next): (id, next)
                case .none: nil
                }
        }
    }

    /// Without the channels the viewer blocked.
    var visible: [Video] { videos.filter(isShown) }

    var current: Video? { isPlaced && videos.indices.contains(index) ? videos[index] : nil }
    private var following: Int? { videos.indices.first { $0 > index && isShown(videos[$0]) } }
    private var preceding: Int? { videos.indices.last { $0 < index && isShown(videos[$0]) } }
    var hasPrevious: Bool { preceding != nil }
    /// Also where the next one is still to be read.
    var hasNext: Bool { following != nil || hasMore }
    /// Said once the viewer looks for more, or has nothing on screen.
    var saysNothingNew: Bool { isPaused && following == nil && (current == nil || awaitsNext) }

    /// Fewer Shorts are left than the player keeps ready.
    var needsMore: Bool {
        hasMore && videos.indices.filter { $0 > index && isShown(videos[$0]) }.count <= Self.fetchAhead
    }

    func next() {
        if isPlaced, let following {
            index = following
            awaitsNext = false
        } else if hasMore {
            awaitsNext = true
        }
        resume()
    }

    func previous() {
        awaitsNext = false
        if let preceding { index = preceding }
    }

    /// The viewer turned to something else: the next Short does not open by itself any more.
    func stay() { awaitsNext = false }

    private func resume() {
        wake()
        read()
    }

    private func wake() {
        isPaused = false
        quiet = 0
    }

    /// The next page although the last ones held nothing to show.
    func loadOn() async {
        wake()
        await loadMore()
    }

    /// What the player read of the current Short: a link brings no more than its id.
    func learn(_ video: Video) {
        if let place = videos.firstIndex(where: { $0.id == video.id }) { videos[place] = video }
    }

    /// The channel on screen was blocked: on to the next Short of another one, or back to the last one, or none is left.
    func leaveBlocked() {
        guard let current, !isShown(current) else { return }
        index = following ?? preceding ?? videos.count
        isPlaced = videos.indices.contains(index)
        resume()
    }

    /// Reads on beside the player, until `close`.
    func read() {
        guard reading == nil, needsMore, !isPaused else { return }
        reading = Task {
            await fill()
            if !Task.isCancelled { reading = nil }
        }
    }

    /// The player is gone: an answer still on its way does nothing.
    func close() {
        reading?.cancel()
        reading = nil
        visit += 1
        isLoading = false
        awaitsNext = false
    }

    /// Reads on until the player has enough ready; one failed read stops it until the next move or Retry.
    func fill() async {
        while needsMore, !isLoading, !isPaused {
            let visit = visit
            await loadMore()
            if failed || Task.isCancelled || visit != self.visit { return }
        }
    }

    func loadMore() async {
        guard hasMore, !isLoading else { return }
        let visit = visit
        isLoading = true
        failed = false
        defer { if visit == self.visit { isLoading = false } }
        do {
            if let channel, let catalog = service as? any ViewerCollectionsServing {
                let page = await read(channel, from: catalog)
                guard visit == self.visit, !Task.isCancelled else { return }
                self.channel = page?.cursor.flatMap { $0.isEmpty || $0 == channel.next ? nil : (channel.id, $0) }
                if let page { return add(page.data.map(\.video)) }
            }
            let page = try await service.shorts(after: cursor, limit: Self.pageSize)
            guard visit == self.visit, !Task.isCancelled else { return }
            hasMore = page.next != nil
            cursor = page.next
            add(page.items)
        } catch {
            // The viewer left the page, or scrolled past the end again: not a failure.
            if Task.isCancelled || visit != self.visit { return }
            AUNLog.network.error("Shorts failed: \(error)")
            failed = true
        }
    }

    /// Nil where the channel's list cannot be read: the public one follows at once, as on the website.
    private func read(
        _ channel: (id: String, next: String?), from catalog: any ViewerCollectionsServing
    ) async -> ViewerChannelPage? {
        do {
            return try await catalog.channelPage(id: channel.id, shelf: .shorts, cursor: channel.next)
        } catch {
            if !Task.isCancelled { AUNLog.network.error("A channel's Shorts failed: \(error)") }
            return nil
        }
    }

    /// The new ones of a page; the place in the list goes to the first of them that was waited for.
    private func add(_ page: [Video]) {
        var known = Set(videos.map(\.id))
        let new = page.filter { known.insert($0.id).inserted }
        videos += new
        pages += 1
        quiet = new.contains(where: isShown) ? 0 : quiet + 1
        isPaused = hasMore && quiet >= Self.quietPages
        if !isPlaced, let first = videos.indices.first(where: { $0 >= index && isShown(videos[$0]) }) {
            index = first
            isPlaced = true
            awaitsNext = false
        } else if awaitsNext, let following {
            index = following
            awaitsNext = false
        }
        // Nothing follows any more: the player stays on the last Short.
        if !hasMore { awaitsNext = false }
    }

    /// From the newest again, for pull to refresh; what is shown stays until the answer is there.
    func reload() async {
        guard !isLoading else { return }
        isLoading = true
        failed = false
        defer { isLoading = false }
        do {
            let page = try await service.shorts(after: nil, limit: Self.pageSize)
            if Task.isCancelled { return }
            videos = page.items
            index = 0
            pages += 1
            wake()
            channel = nil
            cursor = page.next
            hasMore = page.next != nil
        } catch {
            // The viewer left the page, or scrolled past the end again: not a failure.
            if Task.isCancelled { return }
            AUNLog.network.error("Shorts failed: \(error)")
            failed = videos.isEmpty
        }
    }
}
