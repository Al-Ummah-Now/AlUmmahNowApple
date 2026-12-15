import AUNCoreBridge
import Foundation
import Observation

/// Studio › Playlists › Suggested (wiki AUN-PLAYLIST-SUGGEST): the list, the in-place review and create, Not now and
/// Show again, and Find suggestions with its job.
@MainActor @Observable
public final class PlaylistSuggestionsModel {
    /// The review of one suggestion: its members, which are ticked, the names and the visibility.
    struct Draft {
        let suggestion: PlaylistSuggestion
        var ticked: Set<String>
        var titleEN: String
        var titleAR: String
        var visibility: PlaylistVisibility = .public
        var problem: String?

        var orderedTicked: [String] { suggestion.members.map(\.id).filter(ticked.contains) }
        var allTicked: Bool { ticked.count == suggestion.members.count }
    }

    let service: any PlaylistSuggestServicing
    let channelID: String
    private(set) var status: PlaylistSuggestionStatus = .open
    private(set) var items: [PlaylistSuggestionSummary] = []
    private(set) var nextCursor: String?
    private(set) var lastScannedAt: Date?
    private(set) var job: PlaylistSuggestJob?
    private(set) var isLoading = true
    private(set) var isWorking = false
    private(set) var errorCode: String?
    /// The suggestion being reviewed, or loading for review.
    private(set) var reviewingID: String?
    var draft: Draft?
    private(set) var created: CreatedPlaylist?
    private(set) var createFailed = false
    private var generation = 0
    private let onFeatureOff: () async -> Void

    public init(
        service: any PlaylistSuggestServicing, channelID: String, onFeatureOff: @escaping () async -> Void = {}
    ) {
        self.service = service
        self.channelID = channelID
        self.onFeatureOff = onFeatureOff
    }

    var scanFailed: Bool { job?.status == .failed || job?.status == .cancelled }
    var isScanning: Bool { job?.status.isActive == true }

    func load(status: PlaylistSuggestionStatus? = nil) async {
        if let status, status != self.status {
            self.status = status
            closeReview()
        }
        generation += 1
        let current = generation
        isLoading = true
        errorCode = nil
        defer { if generation == current { isLoading = false } }
        do {
            let page = try await service.suggestions(channelID: channelID, status: self.status, cursor: nil)
            guard generation == current else { return }
            items = page.items
            nextCursor = page.nextCursor
            lastScannedAt = page.lastScannedAt
            if let active = page.activeJob, job?.status.isActive != true { job = active }
        } catch {
            if generation == current { await handle(error) }
        }
    }

    func loadMore() async {
        guard let cursor = nextCursor, !isWorking else { return }
        let current = generation
        isWorking = true
        defer { isWorking = false }
        do {
            let page = try await service.suggestions(channelID: channelID, status: status, cursor: cursor)
            guard generation == current else { return }
            let known = Set(items.map(\.id))
            items += page.items.filter { !known.contains($0.id) }
            nextCursor = page.nextCursor
        } catch {
            await handle(error)
        }
    }

    /// Review opens the draft in place; a second press (Hide) closes it.
    func review(_ summary: PlaylistSuggestionSummary) async {
        if reviewingID == summary.id {
            closeReview()
            return
        }
        created = nil
        createFailed = false
        reviewingID = summary.id
        draft = nil
        do {
            let suggestion = try await service.suggestion(id: summary.id, channelID: channelID)
            guard reviewingID == summary.id else { return }
            draft = Self.draft(for: suggestion)
        } catch {
            if reviewingID == summary.id { reviewingID = nil }
            await handle(error)
        }
    }

    func closeReview() {
        reviewingID = nil
        draft = nil
        createFailed = false
    }

    func toggle(_ member: SuggestionMember) {
        guard var draft else { return }
        if draft.ticked.remove(member.id) == nil { draft.ticked.insert(member.id) }
        draft.problem = nil
        self.draft = draft
    }

    func toggleAll() {
        guard var draft else { return }
        draft.ticked = draft.allTicked ? [] : Set(draft.suggestion.members.map(\.id))
        draft.problem = nil
        self.draft = draft
    }

    /// Creates the playlist with the ticked videos in order, then records the suggestion as created (D11).
    func create() async {
        guard var draft, !isWorking else { return }
        let english = draft.titleEN.trimmingCharacters(in: .whitespacesAndNewlines)
        let arabic = draft.titleAR.trimmingCharacters(in: .whitespacesAndNewlines)
        if english.isEmpty && arabic.isEmpty {
            draft.problem = "nameRequired"
            self.draft = draft
            return
        }
        let ids = draft.orderedTicked
        if ids.isEmpty {
            draft.problem = "noneTicked"
            self.draft = draft
            return
        }
        isWorking = true
        createFailed = false
        defer { isWorking = false }
        let summary = draft.suggestion.summary
        do {
            let playlist = try await service.createPlaylist(
                channelID: channelID,
                title: LocalizedText(en: english.isEmpty ? nil : english, ar: arabic.isEmpty ? nil : arabic),
                visibility: draft.visibility, videoIDs: ids)
            do {
                try await service.accept(id: summary.id, channelID: channelID, playlistID: playlist.id, key: UUID())
            } catch {
                // D11: the playlist exists; once its videos are added the coverage rule (D8) hides the suggestion.
                AUNLog.studio.error("Recording the suggestion as created failed: \(error)")
            }
            closeReview()
            items.removeAll { $0.id == summary.id }
            created = playlist
        } catch {
            if (error as? PlaylistSuggestError)?.code == "feature_off" { await onFeatureOff() }
            createFailed = !(error is CancellationError)
        }
    }

    func dismissCreated() { created = nil }

    func dismiss(_ summary: PlaylistSuggestionSummary) async {
        await perform {
            try await service.dismiss(id: summary.id, channelID: channelID, revision: summary.revision, key: UUID())
            if reviewingID == summary.id { closeReview() }
            items.removeAll { $0.id == summary.id }
        }
    }

    func restore(_ summary: PlaylistSuggestionSummary) async {
        await perform {
            try await service.restore(id: summary.id, channelID: channelID, key: UUID())
            items.removeAll { $0.id == summary.id }
        }
    }

    func scan() async {
        guard !isScanning else { return }
        await perform { job = try await service.scan(channelID: channelID, key: UUID()) }
    }

    func observeJob() async {
        guard let job, job.status.isActive else { return }
        do {
            for try await update in service.updates(for: job, channelID: channelID) {
                guard self.job?.id == update.id else { return }
                self.job = update
                if !update.status.isActive {
                    if update.status == .succeeded {
                        self.job = nil
                        await load()
                    }
                    return
                }
            }
        } catch {
            await handle(error)
        }
    }

    private func perform(_ action: () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        errorCode = nil
        defer { isWorking = false }
        do {
            try await action()
        } catch {
            await handle(error)
        }
    }

    private func handle(_ error: Error) async {
        guard !(error is CancellationError) else { return }
        let code = (error as? PlaylistSuggestError)?.code ?? "service_unavailable"
        errorCode = code
        if code == "feature_off" { await onFeatureOff() }
        if code == "stale_revision" {
            closeReview()
            await load()
            errorCode = "stale_revision"
        }
    }

    /// Every member ticked and the names from the server's drafts (D12); a title in one script fills that language.
    static func draft(for suggestion: PlaylistSuggestion) -> Draft {
        let title = suggestion.summary.title
        var english = title.en ?? ""
        var arabic = title.ar ?? ""
        if english.isEmpty && arabic.isEmpty {
            let fallback = suggestion.summary.fallbackTitle
            if fallback.unicodeScalars.contains(where: { (0x0600...0x06FF).contains($0.value) }) {
                arabic = fallback
            } else {
                english = fallback
            }
        }
        return Draft(
            suggestion: suggestion, ticked: Set(suggestion.members.map(\.id)), titleEN: english, titleAR: arabic)
    }
}

/// The Suggested row of Choose videos (D14): up to 12 videos, hidden when empty or when loading fails. A ticked row
/// keeps its place until the playlist or seed changes.
@MainActor @Observable
public final class SuggestedVideosModel {
    public let service: any PlaylistSuggestServicing
    public let channelID: String
    public let playlistID: String?
    public private(set) var items: [SuggestedVideo] = []
    private var loadedSeed: [String]?

    public init(service: any PlaylistSuggestServicing, channelID: String, playlistID: String?) {
        self.service = service
        self.channelID = channelID
        self.playlistID = playlistID
    }

    public var isEmpty: Bool { items.isEmpty }

    public func load(seed: [String] = []) async {
        guard loadedSeed != seed else { return }
        loadedSeed = seed
        do {
            items = try await service.suggestedVideos(
                channelID: channelID, playlistID: playlistID, seed: Array(seed.suffix(50)), limit: 12)
        } catch {
            if !(error is CancellationError) { items = [] }
        }
    }
}
