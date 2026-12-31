import AUNCoreBridge
import Foundation
import Observation

enum ShortsRowState: Equatable {
    /// Tall placeholders of the final size.
    case loading
    case loaded([Video])
    /// Too few, an error, or a server without Shorts: Home shows its videos and no message.
    case hidden
}

/// The row of tall Shorts on Home: the newest 12, and no row with fewer than 4.
@MainActor @Observable
final class ShortsRowModel {
    static let limit = 12
    static let minimum = 4
    /// An answer whose pictures already expired is not read again at once.
    private static let shortestWait: TimeInterval = 300

    private(set) var state: ShortsRowState
    @ObservationIgnored private var expiresAt: Date?
    /// The sign-in the row was read for.
    @ObservationIgnored private var account: Int?
    private let service: (any ShortsServing)?
    private let now: () -> Date

    init(catalog: any CatalogServicing, now: @escaping () -> Date = Date.init) {
        service = catalog as? any ShortsServing
        self.now = now
        state = service == nil ? .hidden : .loading
    }

    /// The row without the channels blocked since it was read; the space closes when too few are left.
    func shown(_ blocks: ViewerBlockStore) -> ShortsRowState {
        guard case .loaded(let videos) = state else { return state }
        return Self.row(blocks.filterVideos(videos))
    }

    private static func row(_ videos: [Video]) -> ShortsRowState { videos.count < minimum ? .hidden : .loaded(videos) }

    func load() async {
        guard let service else { return }
        do {
            let page = try await service.shorts(after: nil, limit: Self.limit)
            try Task.checkCancellation()
            expiresAt = page.expiresAt
            state = Self.row(page.items)
        } catch {
            if Task.isCancelled { return }
            AUNLog.network.error("The Shorts on Home failed: \(error)")
            // The row already there stays while its pictures still open.
            if case .loaded = state, let expiresAt, expiresAt > now() { return }
            state = .hidden
        }
    }

    /// Reads the row, then again each time its picture addresses end, until the view's task is cancelled. Coming back to
    /// Home keeps the row as it was left while it is good; another `account` reads it anew.
    func keepFresh(account: Int = 0) async {
        let isGood = account == self.account && nextRead() != nil && expiresAt.map { $0 > now() } ?? false
        self.account = account
        if !isGood { await load() }
        while !Task.isCancelled, let wait = nextRead() {
            try? await Task.sleep(for: .seconds(wait))
            // A pull to refresh may have brought newer addresses meanwhile.
            if !Task.isCancelled, expiresAt.map({ $0 <= now() }) ?? false { await load() }
        }
    }

    /// Seconds until the pictures' addresses end; nil when there is no row to keep.
    func nextRead() -> TimeInterval? {
        guard case .loaded = state, let expiresAt else { return nil }
        return max(Self.shortestWait, expiresAt.timeIntervalSince(now()))
    }
}

/// Where the row goes among Home's rows of videos.
struct ShortsPlacement: Equatable {
    /// The row of videos it follows, and how many of that row's cards stand before it.
    let railID: String
    let cards: Int

    /// After the first line of the first row that has cards under the featured video: its second card where cards are
    /// stacked one to a line. Nil when no row has cards: right after the featured video.
    init?(rails: [HomeRail], columns: Int) {
        guard let rail = rails.first(where: { !rails.cards(of: $0).isEmpty }) else { return nil }
        railID = rail.id
        cards = columns <= 1 ? 2 : columns
    }

    /// How many cards of at least `card` points fit side by side in `width`, as an adaptive grid lays them out.
    static func columns(width: CGFloat, card: CGFloat, spacing: CGFloat) -> Int {
        max(1, Int((width + spacing) / (card + spacing)))
    }
}
