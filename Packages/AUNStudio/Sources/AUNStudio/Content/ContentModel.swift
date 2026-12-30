import AUNCoreBridge
import Foundation
import Observation

/// The Content screen: one list of a channel's videos (a status, Needs attention or Trash), the web Studio's filters,
/// search with live suggestions, selection and actions.
@MainActor @Observable
final class ContentModel {
    enum LoadState: Equatable { case idle, loading, loaded, failed }

    /// Starts at All; the first load falls back to Published when the server predates it (``defaultList``).
    var list: ContentList = .all {
        didSet {
            guard list != oldValue else { return }
            selection = []
            if list != .trash { reload() }
        }
    }
    var filters = VideoFilters() {
        didSet { if filters != oldValue { selection = []; if list != .trash { reload() } } }
    }
    var sort: ContentSort = .newest { didSet { if sort != oldValue && list != .trash { reload() } } }
    var searchText = "" { didSet { if searchText != oldValue { textChanged() } } }
    private(set) var items: [StudioVideo] = []
    private(set) var summary = ContentSummary()
    var counts: ContentCounts { summary.counts }
    private(set) var state: LoadState = .idle
    private(set) var cursor: String?
    private(set) var suggestions: [StudioSuggestion] = []
    var selection: Set<String> = []
    /// The outcome of the last action, as an L10n key and its arguments.
    var message: (key: String, values: [String])?

    let channelID: String
    let accountID: String?
    let services: StudioServices
    var tagSource: TagSource { TagSource(channelID: channelID, accountID: accountID, services: services) }
    private var loadTask: Task<Void, Never>?
    private var loadMoreTask: Task<Void, Never>?
    private(set) var loadGeneration = 0
    /// Failed videos the server lists elsewhere for now, which the Failed list keeps (`reload(retainingFailedIDs:)`).
    private var retainedFailedIDs: Set<String> = []
    private var suggestTask: Task<Void, Never>?
    /// The web Studio waits 300 ms after typing; suggestions start at 2 characters, as everywhere else.
    static let debounce = Duration.milliseconds(300)

    init(channelID: String, services: StudioServices, accountID: String? = nil) {
        self.channelID = channelID
        self.accountID = accountID
        self.services = services
    }

    /// The status shown, or nil for Needs attention and Trash.
    var status: StudioStatus? { if case .status(let status) = list { status } else { nil } }

    /// Review statuses (`in_review`, `not_approved`) show only when non-zero or currently selected so empty channels stay uncluttered.
    var visibleStatuses: [StudioStatus] {
        StudioStatus.allCases.filter { candidate in
            !candidate.isReviewStatus || (counts[candidate] ?? 0) > 0 || status == candidate
        }
    }

    /// Each view is offered once the server counts it; an older server refuses those `status` values.
    var offersNeedsAttention: Bool { summary.needsAttention != nil }
    var offersAll: Bool { summary.all != nil }

    /// Whether the summary has been read once: until then the server's age is unknown.
    private(set) var knowsServer = false

    /// The list a fresh screen, Clear all and a deselected status go back to: All, or Published on an older server.
    var defaultList: ContentList { !knowsServer || offersAll ? .all : .status(.published) }

    /// The lists of the Status filter, in the web's order: All, each status (review ones only when non-zero or chosen),
    /// Needs attention, then Recently deleted for roles that can delete.
    var lists: [ContentList] {
        (offersAll ? [ContentList.all] : []) + visibleStatuses.map(ContentList.status)
            + (offersNeedsAttention ? [.needsAttention] : []) + (canDelete() ? [.trash] : [])
    }

    /// A tap on a status: shows it, or, when it is already shown, goes back to the default (owner 2026-12-15).
    func choose(_ next: ContentList) {
        list = list == next ? defaultList : next
    }

    /// A tap on a filter's choice: picks it, or puts the filter back to All when it was the choice.
    func choose(_ key: VideoFilters.Key, _ value: String) {
        filters.toggle(key, value)
    }

    /// Whether the status is off its default: then it is a chip ("Status: Drafts ×") and counts as set.
    var statusIsSet: Bool { list != defaultList }

    /// How many chips are set (the phone's "Filters (n)"): the status when off its default, and each filter.
    var setCount: Int { (statusIsSet ? 1 : 0) + activeFilters.count }

    /// The filters this server and role can take, in menu order. "Uploaded" came with Needs attention and "Has
    /// duplicates" with its count, so an older server never gets a parameter it would silently ignore. The title
    /// suggestion filter is for roles that can edit, as on the web.
    var offeredFilters: [VideoFilters.Key] {
        VideoFilters.Key.allCases.filter { key in
            switch key {
            case .uploaded: summary.needsAttention != nil
            case .duplicates: summary.duplicates != nil
            case .hasTitleSuggestion: canEdit()
            default: true
            }
        }
    }

    /// The filters set and offered: one chip each, and the count on the phone's Filters button.
    var activeFilters: [VideoFilters.Key] { filters.active.filter(offeredFilters.contains) }

    /// Takes the web's URL state (VIDEO-FILTERS.md §3: `status=drafts&visibility=public&duplicates=true&sort=views`),
    /// so a web link opens the same list. Unknown keys and values fall back to their defaults.
    func apply(webQuery: String) {
        let pairs = (URLComponents(string: "?" + webQuery)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }
        var next = VideoFilters()
        for (name, value) in pairs {
            if let key = VideoFilters.Key(rawValue: name) { next.set(key, value) }
            if name == "sort", let sort = ContentSort(rawValue: value) { self.sort = sort }
            if name == "q" { searchText = value }
            if name == "status" {
                switch value {
                case ContentQuery.allStatus: list = .all
                case ContentQuery.needsAttentionStatus: list = .needsAttention
                case "deleted": list = .trash
                default: if let status = StudioStatus(rawValue: value) { list = .status(status) }
                }
            }
        }
        filters = next
    }

    /// Clear all: every filter, the status and the search; never the sort (VIDEO-FILTERS §1).
    func clearAll() {
        filters = VideoFilters()
        searchText = ""
        list = defaultList
    }

    /// Shows one whole list, as the Dashboard counted it: whatever was filtered or searched for is cleared.
    func show(_ next: ContentList) {
        filters = VideoFilters()
        searchText = ""
        list = next == .all ? defaultList : next
        reload()
    }

    /// Something for Clear all to clear.
    var hasAnythingToClear: Bool { setCount > 0 || !searchText.isEmpty }

    /// The count a list shows beside its name, once the summary has loaded; Trash has none.
    func count(of list: ContentList) -> Int? {
        guard !summary.counts.isEmpty else { return nil }
        switch list {
        case .all: return summary.all ?? summary.counts.values.reduce(0, +)
        case .status(let status): return summary.counts[status] ?? 0
        case .needsAttention: return summary.needsAttention
        case .trash: return nil
        }
    }

    var query: ContentQuery {
        filters.query(list: list, text: searchText, sort: sort, offered: Set(offeredFilters))
    }

    var selected: [StudioVideo] { items.filter { selection.contains($0.id) } }

    func reload(retainingFailedIDs: Set<String>) {
        guard list != .trash else { return }
        loadTask?.cancel()
        loadMoreTask?.cancel()
        loadMoreTask = nil
        loadGeneration += 1
        let generation = loadGeneration
        retainedFailedIDs = retainingFailedIDs
        let retained = retainedItems
        loadTask = Task { await load(reset: true, generation: generation, retained: retained) }
    }

    func reload() { reload(retainingFailedIDs: []) }

    private var retainedItems: [StudioVideo] {
        list == .status(.failed) ? items.filter { retainedFailedIDs.contains($0.id) } : []
    }

    /// A refresh that ended: draws only what changed.
    func show(_ fresh: [StudioVideo], cursor: String?, summary: ContentSummary?) {
        let returned = Set(fresh.map(\.id))
        let next = fresh + retainedItems.filter { !returned.contains($0.id) }
        if items != next { items = next }
        self.cursor = cursor
        if let summary, summary != self.summary { self.summary = summary }
        let kept = selection.intersection(items.map(\.id))
        if kept != selection { selection = kept }
        if state != .loaded { state = .loaded }
        if searchText.trimmingCharacters(in: .whitespaces).isEmpty { suggestions = initialSuggestions }
    }

    func loadMore() async {
        guard cursor != nil, state != .loading else { return }
        loadMoreTask?.cancel()
        loadGeneration += 1
        let generation = loadGeneration
        let task = Task { await load(reset: false, generation: generation) }
        loadMoreTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func load(reset: Bool, generation: Int, retained: [StudioVideo] = []) async {
        state = .loading
        let currentCursor = reset ? nil : cursor
        do {
            // The first load reads the summary before the page: All and Needs attention need a server that knows them.
            if !knowsServer, try await !learnServer(generation: generation) { return }
            let query = self.query
            async let page = services.studio.content(
                channelID: channelID, query: query, cursor: currentCursor, accountID: accountID)
            async let counts = services.studio.contentSummary(channelID: channelID, accountID: accountID)
            let result = try await page
            try Task.checkCancellation()
            guard generation == loadGeneration else { return }
            let nextCounts = try? await counts
            guard !Task.isCancelled, generation == loadGeneration else { return }
            let returned = Set(result.items.map(\.id))
            items = reset ? result.items + retained.filter { !returned.contains($0.id) } : items + result.items
            cursor = result.cursor
            if let nextCounts { summary = nextCounts }
            selection = selection.intersection(items.map(\.id))
            state = .loaded
            if searchText.trimmingCharacters(in: .whitespaces).isEmpty { suggestions = initialSuggestions }
        } catch is CancellationError {
        } catch let error as CoreError where error == .cancelled {
        } catch {
            // Replaced by a newer load, which owns the state: a cancelled request must not flip it to failed.
            guard !Task.isCancelled, generation == loadGeneration else { return }
            AUNLog.studio.error("Loading content failed: \(error)")
            state = .failed
        }
    }

    /// Reads the summary once, and moves off a view this server does not have. False when this load has been
    /// replaced (by the fallback's own load, or a newer one).
    private func learnServer(generation: Int) async throws -> Bool {
        let first = try await services.studio.contentSummary(channelID: channelID, accountID: accountID)
        try Task.checkCancellation()
        guard generation == loadGeneration else { return false }
        summary = first
        knowsServer = true
        if (!offersAll && list == .all) || (!offersNeedsAttention && list == .needsAttention) {
            // Its didSet starts the load of Published, which replaces this one.
            list = .status(.published)
            return false
        }
        return true
    }

    private func textChanged() {
        suggestTask?.cancel()
        let text = searchText
        suggestTask = Task {
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled else { return }
            reload()
            await suggest(text)
        }
    }

    /// What the search field offers before anything is typed: the first videos of this tab, in the list's order
    /// (newest first by default), including drafts and private videos.
    var initialSuggestions: [StudioSuggestion] {
        items.prefix(8).map { StudioSuggestion(text: $0.title, kind: .video, itemID: $0.id) }
    }

    /// Server suggestions (public videos and completions in this channel) after the channel's own matches, which
    /// include drafts and private videos the server never suggests.
    func suggest(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else {
            // Empty: the field opens with the channel's videos. One letter clears them, so a stale row is never tapped.
            suggestions = trimmed.isEmpty ? initialSuggestions : []
            return
        }
        let search = services.search
        let local = items.filter {
            search.matches($0.title, query: trimmed) || search.matches($0.titleLocalized?.ar ?? "", query: trimmed)
        }
        .prefix(5).map { StudioSuggestion(text: $0.title, kind: .video, itemID: $0.id) }
        let remote = (try? await search.suggestions(trimmed, channelID: channelID)) ?? []
        guard !Task.isCancelled, trimmed == searchText.trimmingCharacters(in: .whitespaces) else { return }
        var seen = Set<String>()
        suggestions = (local + remote).filter { seen.insert($0.text.lowercased()).inserted }.prefix(8).map { $0 }
    }

    // MARK: Actions

    private func finish(_ result: BulkResult, done key: String) {
        message =
            result.failed.isEmpty
            ? (key, [String(result.succeeded)])
            : ("studio.content.partial", [String(result.succeeded), String(result.failed.count)])
        selection = []
        reload()
    }

    /// Tells the session about account-wide refusals, which its banner shows once.
    @ObservationIgnored var onError: ((any Error) -> Void)?
    /// Whether a video's stats show in its edit sheet (Analytics not switched off), and what to do when the stats API
    /// says it is off.
    @ObservationIgnored var showsStats: () -> Bool = { true }
    @ObservationIgnored var onStatsOff: () -> Void = {}
    /// Whether Bulk schedule is offered (the `bulkSchedule` feature and `video.schedule` capability).
    @ObservationIgnored var showsBulkSchedule: () -> Bool = { true }
    /// Channel role capabilities for row/bulk actions; default to true so unit tests without a session stay concise.
    @ObservationIgnored var canEdit: () -> Bool = { true }
    @ObservationIgnored var canDelete: () -> Bool = { true }
    /// Channels can be named on a video.
    @ObservationIgnored var showsCollaborations: () -> Bool = { false }
    @ObservationIgnored var canManagePlaylists: () -> Bool = { true }
    @ObservationIgnored var canUpload: () -> Bool = { true }
    @ObservationIgnored var canPublish: () -> Bool = { true }

    /// An action failed: say why, unless the account banner already does.
    private func fail(_ error: any Error) {
        onError?(error)
        message = StudioFailure.accountState(error) == nil ? StudioFailure.message(error) : nil
    }

    private func perform(_ key: String, _ action: () async throws -> BulkResult) async {
        do {
            finish(try await action(), done: key)
        } catch {
            fail(error)
        }
    }

    func delete(_ ids: [String]) async {
        await perform("studio.content.deleted") {
            try await services.studio.deleteVideos(ids, channelID: channelID, accountID: accountID)
        }
    }

    func bulkUpdate(_ changes: BulkChanges) async {
        guard !changes.isEmpty else { return }
        let ids = Array(selection)
        await perform("studio.content.updated") {
            try await services.studio.bulkUpdate(ids, changes, channelID: channelID, accountID: accountID)
        }
    }

    func bulkSchedule(startAt: Date, intervalMinutes: Int) async {
        let ids = selected.map(\.id)
        await perform("studio.content.scheduled") {
            try await services.studio.bulkSchedule(
                ids, startAt: startAt, intervalMinutes: intervalMinutes, timeZone: .current, accountID: accountID)
        }
    }

    func addSelection(toPlaylist playlistID: String) async {
        let ids = selected.map(\.id)
        do {
            try await services.studio.addToPlaylist(playlistID, videoIDs: ids, channelID: channelID, accountID: accountID)
            message = ("studio.content.addedToPlaylist", [String(ids.count)])
            selection = []
        } catch {
            fail(error)
        }
    }

    /// The failed videos being sent to processing or published again.
    private(set) var retrying: Set<String> = []

    /// Process again or Try publishing again, where this role may, as on the web.
    func retryOffered(_ video: StudioVideo) -> StudioVideo.FailureRetry? {
        switch video.failureRetry {
        case .processAgain where canUpload(): .processAgain
        case .publishAgain where canPublish(): .publishAgain
        default: nil
        }
    }

    func retry(_ video: StudioVideo) async {
        guard let retry = retryOffered(video), retrying.insert(video.id).inserted else { return }
        defer { retrying.remove(video.id) }
        do {
            switch retry {
            case .processAgain:
                let outcome = try await services.studio.reprocessVideo(video.id, channelID: channelID, accountID: accountID)
                message = (FailureText.outcomeKey(outcome), [])
            case .publishAgain:
                try await services.studio.publishNow(video.id, channelID: channelID, accountID: accountID)
                message = ("studio.failure.published", [])
            }
            reload()
        } catch {
            fail(error)
        }
    }

    /// The Collaborators field of one video; nil while the feature is off or for a role that can't edit.
    func collaborators(of video: StudioVideo) -> CollaboratorsModel? {
        guard canEdit(), showsCollaborations() else { return nil }
        return CollaboratorsModel(
            item: .video(video.id), channelID: channelID, accountID: accountID, service: services.collaborations)
    }

    func save(_ id: String, _ edit: VideoEdit) async -> Bool {
        do {
            try await services.studio.updateVideo(id, edit, channelID: channelID, accountID: accountID)
            message = ("studio.content.saved", [])
            reload()
            return true
        } catch {
            fail(error)
            return false
        }
    }
}

/// Recently deleted: restore, or delete permanently (queued for the hourly cleanup).
@MainActor @Observable
final class DeletedModel {
    private(set) var items: [DeletedVideo] = []
    private(set) var failed = false
    private(set) var loaded = false
    var selection: Set<String> = []
    var message: (key: String, values: [String])?

    let channelID: String
    let accountID: String?
    let services: StudioServices

    init(channelID: String, services: StudioServices, accountID: String? = nil) {
        self.channelID = channelID
        self.accountID = accountID
        self.services = services
    }

    func load() async {
        do {
            var all: [DeletedVideo] = []
            var cursor: String?
            repeat {
                let page = try await services.studio.deletedVideos(channelID: channelID, cursor: cursor, accountID: accountID)
                all += page.items
                cursor = page.cursor
            } while cursor != nil && all.count < 500
            items = all.filter { $0.status != .purged }
            failed = false
        } catch {
            failed = true
        }
        loaded = true
        selection = selection.intersection(items.map(\.id))
    }

    func restore(_ ids: [String], onSuccess: () -> Void = {}) async {
        await run("studio.deleted.restored", onSuccess: onSuccess) {
            try await services.studio.restoreVideos(ids, accountID: accountID)
        }
    }

    func purge(_ ids: [String]) async {
        await run("studio.deleted.purged") { try await services.studio.purgeVideos(ids, accountID: accountID) }
    }

    private func run(_ key: String, onSuccess: () -> Void = {}, _ action: () async throws -> BulkResult) async {
        do {
            let result = try await action()
            if result.succeeded > 0 { onSuccess() }
            message =
                result.failed.isEmpty
                ? (key, [String(result.succeeded)])
                : ("studio.content.partial", [String(result.succeeded), String(result.failed.count)])
        } catch {
            message = StudioFailure.message(error)
        }
        selection = []
        await load()
    }
}
