import AUNCoreBridge
import Foundation
import Observation

/// Where a list of the library is: loading, failed with nothing to show, or loaded.
public enum LibraryPhase: Equatable, Sendable { case loading, loaded, failed, hidden }

/// One list of the library (history, Watch later, playlists, liked videos, subscriptions), page by page.
@MainActor @Observable
public final class LibraryList<Item: Identifiable & Sendable> {
    public private(set) var items: [Item] = []
    private var loadPhase = LibraryPhase.loading
    public var phase: LibraryPhase {
        if let actions, let control, actions.isHidden(control) { return .hidden }
        return loadPhase
    }
    public private(set) var next: String?
    private var isLoadingMore = false
    @ObservationIgnored private let page: (String?) async throws -> ViewerPage<Item>

    @ObservationIgnored private let actions: ViewerActions?
    private let control: ViewerControl?

    public init(
        actions: ViewerActions? = nil, control: ViewerControl? = nil,
        page: @escaping (String?) async throws -> ViewerPage<Item>
    ) {
        self.actions = actions
        self.control = control
        self.page = page
    }

    private func failed(_ error: any Error, firstPage: Bool) async {
        let core = error as? CoreError
        guard core != .cancelled else { return }
        if let actions, let control, core?.hidesEntryPoint == true || core == .signInRequired {
            await actions.failed(error, control)
        } else if firstPage, items.isEmpty {
            loadPhase = .failed
        }
    }

    public func load() async {
        guard phase != .hidden else { return }
        do {
            let first = try await page(nil)
            (items, next, loadPhase) = (first.items, first.next, .loaded)
        } catch {
            await failed(error, firstPage: true)
        }
    }

    public func loadMore() async {
        guard let next, phase != .hidden, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let more = try await page(next)
            let known = Set(items.map(\.id))
            items += more.items.filter { !known.contains($0.id) }
            self.next = more.next
        } catch {
            await failed(error, firstPage: false)
        }
    }

    /// Takes items out at once; `restore` puts them back where they were if the server refused.
    @discardableResult public func remove(where shouldRemove: (Item) -> Bool) -> [(Int, Item)] {
        let removed = items.enumerated().filter { shouldRemove($0.element) }.map { ($0.offset, $0.element) }
        items.removeAll(where: shouldRemove)
        return removed
    }

    public func restore(_ removed: [(Int, Item)]) {
        for (index, item) in removed.sorted(by: { $0.0 < $1.0 }) { items.insert(item, at: min(index, items.count)) }
    }

    public func replace(_ items: [Item]) { self.items = items }

    public func insert(_ item: Item, at index: Int = 0) { items.insert(item, at: min(index, items.count)) }
}

/// The library's own state beside its lists: whether history is paused.
@MainActor @Observable
public final class HistoryModel {
    public let list: LibraryList<HistoryEntry>
    public private(set) var isPaused = false
    public private(set) var isUpdatingPause = false
    @ObservationIgnored private var pauseWrites = 0
    @ObservationIgnored let actions: ViewerActions

    public init(actions: ViewerActions) {
        self.actions = actions
        list = LibraryList(actions: actions, control: .history) { try await actions.library.history(cursor: $0) }
    }

    public func load() async {
        async let entries: Void = list.load()
        await loadPause()
        await entries
    }

    private func loadPause() async {
        guard !isUpdatingPause, !actions.isHidden(.history) else { return }
        let started = pauseWrites
        do {
            let paused = try await actions.library.isHistoryPaused()
            if pauseWrites == started { isPaused = paused }
        } catch {
            await actions.failedRead(error, .history)
        }
    }

    public func remove(_ entry: HistoryEntry) async {
        let removed = list.remove { $0.videoID == entry.videoID }
        do {
            try await actions.library.removeFromHistory(videoID: entry.videoID)
        } catch {
            list.restore(removed)
            await actions.failed(error, .history)
        }
    }

    public func clear() async {
        let removed = list.remove { _ in true }
        do {
            try await actions.library.clearHistory()
        } catch {
            list.restore(removed)
            await actions.failed(error, .history)
        }
    }

    public func setPaused(_ paused: Bool) async {
        guard !isUpdatingPause else { return }
        isUpdatingPause = true
        pauseWrites += 1
        defer { isUpdatingPause = false }
        let before = isPaused
        isPaused = paused
        do {
            try await actions.library.setHistoryPaused(paused)
        } catch {
            isPaused = before
            await actions.failed(error, .history)
        }
    }
}

/// One playlist's videos: remove, reorder, rename, privacy and delete.
@MainActor @Observable
public final class PlaylistModel {
    public private(set) var playlist: ViewerPlaylist
    public private(set) var videos: [Video] = []
    private var loadPhase = LibraryPhase.loading
    public var phase: LibraryPhase {
        actions.isHidden(.save) ? .hidden : loadPhase
    }
    public private(set) var isDeleted = false
    private var removing: Set<String> = []
    private var removalOrder: [String] = []
    private var isReordering = false
    @ObservationIgnored let actions: ViewerActions

    public init(playlist: ViewerPlaylist, actions: ViewerActions) {
        self.playlist = playlist
        self.actions = actions
    }

    public func load() async {
        do {
            videos = try await actions.library.playlistVideos(id: playlist.id)
            loadPhase = .loaded
        } catch {
            let core = error as? CoreError
            if core?.hidesEntryPoint == true || core == .signInRequired {
                await actions.failed(error, .save)
            } else if core != .cancelled, videos.isEmpty {
                loadPhase = .failed
            }
        }
    }

    public func remove(_ video: Video) async {
        guard !isReordering, let index = videos.firstIndex(where: { $0.id == video.id }),
            removing.insert(video.id).inserted
        else { return }
        if removing.count == 1 { removalOrder = videos.map(\.id) }
        defer {
            removing.remove(video.id)
            if removing.isEmpty { removalOrder = [] }
        }
        let removed = videos.remove(at: index)
        do {
            try await actions.library.remove(videoID: video.id, fromPlaylist: playlist.id)
            playlist.videoIDs.removeAll { $0 == video.id }
        } catch {
            let successors = removalOrder.drop { $0 != video.id }.dropFirst()
            let position = videos.firstIndex { successors.contains($0.id) }
            videos.insert(removed, at: position ?? videos.endIndex)
            await actions.failed(error, .save)
        }
    }

    public func move(from source: IndexSet, to destination: Int) async {
        guard !isReordering, removing.isEmpty else { return }
        isReordering = true
        defer { isReordering = false }
        let positions = Dictionary(
            videos.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        videos.move(fromOffsets: source, toOffset: destination)
        do {
            try await actions.library.reorder(playlist: playlist.id, videoIDs: videos.map(\.id))
            playlist.videoIDs = videos.map(\.id)
        } catch {
            videos.sort { positions[$0.id, default: .max] < positions[$1.id, default: .max] }
            await actions.failed(error, .save)
        }
    }

    /// False when the title is empty or the server refused.
    public func update(title: String, visibility: PlaylistVisibility) async -> Bool {
        let text = String(ViewerText.trimmed(title).unicodeScalars.prefix(ViewerText.playlistTitleLimit))
        guard !text.isEmpty else { return false }
        do {
            try await actions.library.updatePlaylist(id: playlist.id, title: text, visibility: visibility)
            playlist.title = text
            playlist.titleLocalized = nil
            playlist.visibility = visibility
            return true
        } catch {
            await actions.failed(error, .save)
            return false
        }
    }

    public func delete() async {
        do {
            try await actions.library.deletePlaylist(id: playlist.id)
            isDeleted = true
        } catch {
            await actions.failed(error, .save)
        }
    }
}
