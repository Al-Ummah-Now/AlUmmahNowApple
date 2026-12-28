import AUNCoreBridge
import Foundation
import Observation

/// The videos of the Subscriptions page, read on their own: the channels above never hold them up.
@MainActor @Observable
final class SubscriptionFeedModel {
    private(set) var isLoading = true
    private(set) var failed = false
    private(set) var hasMore = false

    private var entries: [ViewerExplorePage.Entry] = []

    @ObservationIgnored private var cursor: String?
    @ObservationIgnored private var hasRead = false
    @ObservationIgnored private var request = 0
    private let service: any SubscriptionFeedServing
    private let blocks: ViewerBlockStore

    init(service: any SubscriptionFeedServing, blocks: ViewerBlockStore = .shared) {
        self.service = service
        self.blocks = blocks
    }

    /// Without the channels blocked on this device.
    var videos: [Video] { blocks.filterVideos(entries.map(\.card)) }

    /// Read to the end, and there is nothing to watch.
    var isEmpty: Bool { !isLoading && !failed && !hasMore && videos.isEmpty }

    /// The page opened: read it the first time, and leave it as it is on the way back from a video.
    func open() async {
        if !hasRead { await load() }
    }

    /// Reads from the start. What is shown stays until the answer.
    func load() async { await read(from: nil) }

    func loadMore() async {
        guard hasMore, !isLoading else { return }
        await read(from: cursor)
    }

    private func read(from start: String?) async {
        request += 1
        let mine = request
        isLoading = true
        failed = false
        do {
            let page = try await service.feed(cursor: start)
            guard mine == request else { return }
            var ids = Set(start == nil ? [] : entries.map(\.id))
            entries = (start == nil ? [] : entries) + page.data.filter { ids.insert($0.id).inserted }
            hasMore = page.cursor?.isEmpty == false && page.cursor != start
            cursor = page.cursor
            hasRead = true
        } catch {
            guard mine == request else { return }
            failed = !Task.isCancelled
        }
        isLoading = false
    }
}

/// What the Subscriptions page says under its row when there are no videos.
enum SubscriptionFeedEmpty: String {
    case notSubscribed, noVideosYet, noVideos

    /// "You are not subscribed" only when that is known. Nil while the channels are still being read.
    @MainActor
    static func of(_ row: SubscribedChannelsRowModel) -> SubscriptionFeedEmpty? {
        switch row.phase {
        case .loading: nil
        case .failed: .noVideos
        case .loaded: row.hasNone ? .notSubscribed : .noVideosYet
        }
    }

    var key: String { "viewer.subscriptions.empty.\(rawValue)" }
}
