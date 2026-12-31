import AUNCoreBridge
import Observation

/// All Shorts, page by page: the page behind "See all", and the player's list with the place in it.
@MainActor @Observable
final class ShortsFeedModel {
    static let pageSize = 20
    /// The next page is read once this many Shorts or fewer are left after the current one.
    static let fetchAhead = 2

    private(set) var videos: [Video]
    private(set) var index: Int
    private(set) var isLoading = false
    private(set) var failed = false
    private(set) var hasMore = true
    @ObservationIgnored private var cursor: String?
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
        cursor = queue?.entries.last?.id
    }

    /// Without the channels the viewer blocked.
    var visible: [Video] { videos.filter(isShown) }

    var current: Video? { videos.indices.contains(index) ? videos[index] : nil }
    private var following: Int? { videos.indices.first { $0 > index && isShown(videos[$0]) } }
    private var preceding: Int? { videos.indices.last { $0 < index && isShown(videos[$0]) } }
    var hasPrevious: Bool { preceding != nil }
    var hasNext: Bool { following != nil }

    /// Fewer Shorts are left than the player keeps ready.
    var needsMore: Bool {
        hasMore && videos.indices.filter { $0 > index && isShown(videos[$0]) }.count <= Self.fetchAhead
    }

    func next() {
        if let following { index = following }
    }

    func previous() {
        if let preceding { index = preceding }
    }

    /// Reads on until the player has enough ready; one failed read stops it until the next move or Retry.
    func fill() async {
        while needsMore, !isLoading {
            await loadMore()
            if failed || Task.isCancelled { return }
        }
    }

    func loadMore() async {
        guard hasMore, !isLoading else { return }
        isLoading = true
        failed = false
        defer { isLoading = false }
        do {
            let page = try await service.shorts(after: cursor, limit: Self.pageSize)
            var known = Set(videos.map(\.id))
            let fresh = page.items.filter { known.insert($0.id).inserted }
            videos += fresh
            cursor = page.next
            // A page of known Shorts only would come again and again.
            hasMore = page.next != nil && !fresh.isEmpty
        } catch {
            // The viewer left the page, or scrolled past the end again: not a failure.
            if Task.isCancelled { return }
            AUNLog.network.error("Shorts failed: \(error)")
            failed = true
        }
    }

    /// From the newest again, for pull to refresh; what is shown stays until the answer is there.
    func reload() async {
        guard !isLoading else { return }
        isLoading = true
        failed = false
        defer { isLoading = false }
        do {
            let page = try await service.shorts(after: nil, limit: Self.pageSize)
            videos = page.items
            index = 0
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
