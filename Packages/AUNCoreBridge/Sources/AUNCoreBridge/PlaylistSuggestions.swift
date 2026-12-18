import Foundation

/// Suggested playlists and suggested videos in Studio (wiki AUN-PLAYLIST-SUGGEST).

public enum PlaylistSuggestionKind: String, Sendable {
    case series, topic
}

public enum PlaylistSuggestionStatus: String, Sendable {
    case open, dismissed
}

/// Who may see a playlist; Studio and the viewer's own playlists use the same three.
public enum PlaylistVisibility: String, CaseIterable, Codable, Hashable, Sendable {
    case `public`, unlisted, `private`
}

public struct SuggestionVideoPreview: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: LocalizedText
    public let thumbnailURL: URL?
    public let durationSeconds: Double?

    public init(id: String, title: LocalizedText, thumbnailURL: URL?, durationSeconds: Double?) {
        self.id = id
        self.title = title
        self.thumbnailURL = thumbnailURL
        self.durationSeconds = durationSeconds
    }
}

public struct SuggestionMemberPlaylist: Hashable, Sendable {
    public let id: String
    public let title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

public struct SuggestionMember: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: LocalizedText
    public let thumbnailURL: URL?
    public let durationSeconds: Double?
    public let number: Int?
    public let isShort: Bool
    public let visibility: PlaylistVisibility
    public let isDraft: Bool
    public let scheduledPublishAt: Date?
    public let playlists: [SuggestionMemberPlaylist]

    public init(
        id: String, title: LocalizedText, thumbnailURL: URL?, durationSeconds: Double?, number: Int?,
        isShort: Bool = false, visibility: PlaylistVisibility = .public, isDraft: Bool = false,
        scheduledPublishAt: Date? = nil, playlists: [SuggestionMemberPlaylist] = []
    ) {
        self.id = id
        self.title = title
        self.thumbnailURL = thumbnailURL
        self.durationSeconds = durationSeconds
        self.number = number
        self.isShort = isShort
        self.visibility = visibility
        self.isDraft = isDraft
        self.scheduledPublishAt = scheduledPublishAt
        self.playlists = playlists
    }
}

public struct PlaylistSuggestionSummary: Identifiable, Hashable, Sendable {
    public let id: String
    public let revision: String
    public let kind: PlaylistSuggestionKind
    /// The server's draft title: `title` is the default, `en`/`ar` the language drafts (D12).
    public let title: LocalizedText
    public let fallbackTitle: String
    public let memberCount: Int
    public let numbers: ClosedRange<Int>?
    public let previews: [SuggestionVideoPreview]
    public let dismissed: Bool

    public init(
        id: String, revision: String, kind: PlaylistSuggestionKind, title: LocalizedText, fallbackTitle: String,
        memberCount: Int, numbers: ClosedRange<Int>?, previews: [SuggestionVideoPreview], dismissed: Bool
    ) {
        self.id = id
        self.revision = revision
        self.kind = kind
        self.title = title
        self.fallbackTitle = fallbackTitle
        self.memberCount = memberCount
        self.numbers = numbers
        self.previews = previews
        self.dismissed = dismissed
    }
}

public struct PlaylistSuggestion: Identifiable, Hashable, Sendable {
    public let summary: PlaylistSuggestionSummary
    public let members: [SuggestionMember]
    public let moreCount: Int
    public var id: String { summary.id }

    public init(summary: PlaylistSuggestionSummary, members: [SuggestionMember], moreCount: Int) {
        self.summary = summary
        self.members = members
        self.moreCount = moreCount
    }
}

public struct PlaylistSuggestJob: Identifiable, Hashable, Sendable {
    public enum Status: String, Sendable {
        case queued, running, retrying, succeeded, failed, cancelled

        public var isActive: Bool { self == .queued || self == .running || self == .retrying }
    }

    public let id: String
    public let status: Status
    public let processed: Int
    public let errorCode: String?

    public init(id: String, status: Status, processed: Int, errorCode: String?) {
        self.id = id
        self.status = status
        self.processed = processed
        self.errorCode = errorCode
    }
}

public struct PlaylistSuggestionsPage: Sendable {
    public let items: [PlaylistSuggestionSummary]
    public let nextCursor: String?
    public let lastScannedAt: Date?
    public let activeJob: PlaylistSuggestJob?

    public init(
        items: [PlaylistSuggestionSummary], nextCursor: String?, lastScannedAt: Date?, activeJob: PlaylistSuggestJob?
    ) {
        self.items = items
        self.nextCursor = nextCursor
        self.lastScannedAt = lastScannedAt
        self.activeJob = activeJob
    }
}

public enum SuggestedVideoReason: String, Sendable {
    case nextInSeries, missingInSeries, related
}

public struct SuggestedVideo: Identifiable, Hashable, Sendable {
    public let video: SuggestionMember
    public let reason: SuggestedVideoReason
    public let number: Int?
    public var id: String { video.id }

    public init(video: SuggestionMember, reason: SuggestedVideoReason, number: Int?) {
        self.video = video
        self.reason = reason
        self.number = number
    }
}

/// A playlist made from a suggestion.
public struct CreatedPlaylist: Hashable, Sendable {
    public let id: String
    public let title: LocalizedText

    public init(id: String, title: LocalizedText) {
        self.id = id
        self.title = title
    }
}

/// A failed suggestion call, by the API's error code (`stale_revision`, `feature_off`, `not_found`, …).
public struct PlaylistSuggestError: Error, Sendable, Equatable {
    public let code: String

    public init(_ code: String) { self.code = code }
}

/// Scoped to the signed-in account by the bridge factory. Every call names the channel (D15).
public protocol PlaylistSuggestServicing: Sendable {
    /// The `playlistSuggestions` switch for this channel; nil when the service cannot tell (fixtures).
    func enabled(channelID: String?) async throws -> Bool?
    func suggestions(channelID: String, status: PlaylistSuggestionStatus, cursor: String?) async throws
        -> PlaylistSuggestionsPage
    func suggestion(id: String, channelID: String) async throws -> PlaylistSuggestion
    func dismiss(id: String, channelID: String, revision: String, key: UUID) async throws
    func restore(id: String, channelID: String, key: UUID) async throws
    /// Creates the playlist with the videos in this order (`POST /api/playlists`, D11).
    func createPlaylist(
        channelID: String, title: LocalizedText, visibility: PlaylistVisibility, videoIDs: [String]
    ) async throws -> CreatedPlaylist
    func accept(id: String, channelID: String, playlistID: String, key: UUID) async throws
    func scan(channelID: String, key: UUID) async throws -> PlaylistSuggestJob
    func updates(for job: PlaylistSuggestJob, channelID: String) -> AsyncThrowingStream<PlaylistSuggestJob, Error>
    /// The picker's Suggested row (D14): for a playlist, or for picked videos as the seed.
    func suggestedVideos(channelID: String, playlistID: String?, seed: [String], limit: Int) async throws
        -> [SuggestedVideo]
}

extension PlaylistSuggestServicing {
    public func enabled(channelID: String?) async throws -> Bool? { nil }
}
