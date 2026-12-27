import Foundation

/// One of the viewer's playlists (`GET /api/playlists?mine=true`).
public struct ViewerPlaylist: Identifiable, Hashable, Sendable, Decodable {
    public var id: String
    public var title: String
    public var titleLocalized: LocalizedText?
    public var videoIDs: [String]
    public var thumbnailURL: URL?
    public var visibility: PlaylistVisibility
    public var dateModified: Date?

    enum CodingKeys: String, CodingKey {
        case id, title, titleLocalized, isPublic, isUnlisted, visibility, dateModified
        case videoIDs = "videos"
        case thumbnailURL = "thumbnailUrl"
    }

    public init(
        id: String, title: String, titleLocalized: LocalizedText? = nil, videoIDs: [String] = [], thumbnailURL: URL? = nil,
        visibility: PlaylistVisibility = .private, dateModified: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.titleLocalized = titleLocalized
        self.videoIDs = videoIDs
        self.thumbnailURL = thumbnailURL
        self.visibility = visibility
        self.dateModified = dateModified
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        titleLocalized = try? c.decodeIfPresent(LocalizedText.self, forKey: .titleLocalized)
        // `videos` holds ids; some answers hold objects with an `id`.
        if let ids = try? c.decodeIfPresent([String].self, forKey: .videoIDs) {
            videoIDs = ids
        } else if let objects = try? c.decodeIfPresent([IDOnly].self, forKey: .videoIDs) {
            videoIDs = objects.map(\.id)
        } else {
            videoIDs = []
        }
        thumbnailURL = try? c.decodeIfPresent(URL.self, forKey: .thumbnailURL)
        if let visibility = try? c.decodeIfPresent(PlaylistVisibility.self, forKey: .visibility) {
            self.visibility = visibility
        } else {
            let isPublic = (try? c.decodeIfPresent(Bool.self, forKey: .isPublic)) ?? false
            let isUnlisted = (try? c.decodeIfPresent(Bool.self, forKey: .isUnlisted)) ?? false
            visibility = isUnlisted ? .unlisted : isPublic ? .public : .private
        }
        dateModified = try? c.decodeIfPresent(Date.self, forKey: .dateModified)
    }

    public func displayTitle(_ language: AppLanguage) -> String { titleLocalized?.value(for: language, fallback: title) ?? title }

    private struct IDOnly: Decodable { var id: String }
}

/// A page of a list and where the next one starts (nil at the end).
public struct ViewerPage<Item: Sendable>: Sendable {
    public var items: [Item]
    public var next: String?

    public init(items: [Item], next: String? = nil) {
        self.items = items
        self.next = next
    }
}

/// One watched video (`GET /api/watch-history`).
public struct HistoryEntry: Identifiable, Hashable, Sendable, Decodable {
    public var videoID: String
    public var title: String
    public var titleLocalized: LocalizedText?
    public var thumbnailURL: URL?
    public var durationSeconds: Double?
    public var channelName: String?
    public var lastWatchedAt: Date?
    public var percentageWatched: Double?
    public var id: String { videoID }

    enum CodingKeys: String, CodingKey {
        case videoID = "videoId"
        case title = "videoTitle"
        case titleLocalized = "videoTitleLocalized"
        case thumbnailURL = "videoThumbnail"
        case durationSeconds = "videoDuration"
        case channelName, lastWatchedAt, percentageWatched
    }

    public init(
        videoID: String, title: String, titleLocalized: LocalizedText? = nil, thumbnailURL: URL? = nil,
        durationSeconds: Double? = nil, channelName: String? = nil, lastWatchedAt: Date? = nil,
        percentageWatched: Double? = nil
    ) {
        self.videoID = videoID
        self.title = title
        self.titleLocalized = titleLocalized
        self.thumbnailURL = thumbnailURL
        self.durationSeconds = durationSeconds
        self.channelName = channelName
        self.lastWatchedAt = lastWatchedAt
        self.percentageWatched = percentageWatched
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoID = try c.decode(String.self, forKey: .videoID)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        titleLocalized = try? c.decodeIfPresent(LocalizedText.self, forKey: .titleLocalized)
        thumbnailURL = try? c.decodeIfPresent(URL.self, forKey: .thumbnailURL)
        durationSeconds = try? c.decodeIfPresent(Double.self, forKey: .durationSeconds)
        channelName = try? c.decodeIfPresent(String.self, forKey: .channelName)
        lastWatchedAt = try? c.decodeIfPresent(Date.self, forKey: .lastWatchedAt)
        percentageWatched = try? c.decodeIfPresent(Double.self, forKey: .percentageWatched)
    }

    public func displayTitle(_ language: AppLanguage) -> String { titleLocalized?.value(for: language, fallback: title) ?? title }
}

/// A channel the viewer subscribes to.
public struct ChannelSummary: Identifiable, Hashable, Sendable, Decodable {
    public var id: String
    public var name: String
    public var nameLocalized: LocalizedText?
    public var avatarURL: URL?
    public var handle: String?
    public var subscribersCount: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, nameLocalized, handle, subscribersCount
        case avatarURL = "avatarUrl"
    }

    public init(
        id: String, name: String, nameLocalized: LocalizedText? = nil, avatarURL: URL? = nil, handle: String? = nil,
        subscribersCount: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.nameLocalized = nameLocalized
        self.avatarURL = avatarURL
        self.handle = handle
        self.subscribersCount = subscribersCount
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        nameLocalized = try? c.decodeIfPresent(LocalizedText.self, forKey: .nameLocalized)
        avatarURL = try? c.decodeIfPresent(URL.self, forKey: .avatarURL)
        handle = try? c.decodeIfPresent(String.self, forKey: .handle)
        subscribersCount = try? c.decodeIfPresent(Int.self, forKey: .subscribersCount)
    }

    public func displayName(_ language: AppLanguage) -> String { nameLocalized?.value(for: language, fallback: name) ?? name }
}

/// The viewer's library: playlists, Watch later, watch history, liked videos and subscriptions. Every call needs a
/// signed-in viewer.
public protocol LibraryServicing: Sendable {
    func playlists(cursor: String?) async throws -> ViewerPage<ViewerPlaylist>
    func playlist(id: String) async throws -> ViewerPlaylist
    /// The playlist's videos the viewer can watch, in its order.
    func playlistVideos(id: String) async throws -> [Video]
    func createPlaylist(title: String, visibility: PlaylistVisibility) async throws -> ViewerPlaylist
    func updatePlaylist(id: String, title: String, visibility: PlaylistVisibility) async throws
    func deletePlaylist(id: String) async throws
    func add(videoID: String, toPlaylist id: String) async throws
    func remove(videoID: String, fromPlaylist id: String) async throws
    func reorder(playlist id: String, videoIDs: [String]) async throws

    func watchLater(cursor: String?) async throws -> ViewerPage<Video>
    func isInWatchLater(videoID: String) async throws -> Bool
    func setWatchLater(_ saved: Bool, videoID: String) async throws

    func history(cursor: String?) async throws -> ViewerPage<HistoryEntry>
    func removeFromHistory(videoID: String) async throws
    func clearHistory() async throws
    func isHistoryPaused() async throws -> Bool
    func setHistoryPaused(_ paused: Bool) async throws
    /// Records a watch, as the web does on play (nothing is stored while history is paused).
    func recordWatch(videoID: String, durationSeconds: Double, progressSeconds: Double) async throws

    func liked(cursor: String?) async throws -> ViewerPage<Video>
    func subscriptions(page: Int) async throws -> ViewerPage<ChannelSummary>
}

public struct NativeLibraryService: LibraryServicing {
    private let http: ViewerHTTP

    public init(baseURL: URL, auth: any AuthSessionProviding, session: URLSession = .shared) {
        http = ViewerHTTP(baseURL: baseURL, auth: auth, session: session)
    }

    private static func segment(_ id: String) throws -> String {
        guard SafeInput.isSafePathSegment(id) else { throw CoreError.notFound }
        return id
    }

    private struct PlaylistPage: Decodable {
        var data: [ViewerPlaylist]
        var cursor: String?
    }

    public func playlists(cursor: String?) async throws -> ViewerPage<ViewerPlaylist> {
        var query = [URLQueryItem(name: "mine", value: "true"), URLQueryItem(name: "limit", value: "50")]
        if let cursor, !cursor.isEmpty { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        let page: PlaylistPage = try await http.get("/api/playlists", query: query, signedIn: true)
        return ViewerPage(items: page.data, next: page.cursor.flatMap { $0.isEmpty ? nil : $0 })
    }

    public func playlist(id: String) async throws -> ViewerPlaylist {
        let body: Wrapped<ViewerPlaylist> = try await http.get("/api/playlists/\(try Self.segment(id))", signedIn: true)
        return body.value
    }

    private struct Expanded: Decodable { var videoItems: [Lenient<Video>]? }

    public func playlistVideos(id: String) async throws -> [Video] {
        let body: Wrapped<Expanded> = try await http.get(
            "/api/playlists/\(try Self.segment(id))", query: [URLQueryItem(name: "includeVideos", value: "true")],
            signedIn: true)
        return (body.value.videoItems ?? []).compactMap(\.value)
    }

    private struct PlaylistBody: Encodable {
        var title: String
        var visibility: PlaylistVisibility
        var isPublic: Bool
    }

    public func createPlaylist(title: String, visibility: PlaylistVisibility) async throws -> ViewerPlaylist {
        let text = String(ViewerText.trimmed(title).unicodeScalars.prefix(ViewerText.playlistTitleLimit))
        guard !text.isEmpty else { throw CoreError.invalid("title") }
        let body: Wrapped<ViewerPlaylist> = try await http.send(
            "POST", "/api/playlists", body: PlaylistBody(title: text, visibility: visibility, isPublic: visibility == .public))
        return body.value
    }

    public func updatePlaylist(id: String, title: String, visibility: PlaylistVisibility) async throws {
        let text = String(ViewerText.trimmed(title).unicodeScalars.prefix(ViewerText.playlistTitleLimit))
        guard !text.isEmpty else { throw CoreError.invalid("title") }
        try await http.perform(
            "PATCH", "/api/playlists/\(try Self.segment(id))",
            body: PlaylistBody(title: text, visibility: visibility, isPublic: visibility == .public))
    }

    public func deletePlaylist(id: String) async throws {
        try await http.perform("DELETE", "/api/playlists/\(try Self.segment(id))")
    }

    private struct VideoBody: Encodable { var videoId: String }
    private struct VideosBody: Encodable { var videoIds: [String] }

    public func add(videoID: String, toPlaylist id: String) async throws {
        try await http.perform("POST", "/api/playlists/\(try Self.segment(id))/videos", body: VideoBody(videoId: videoID))
    }

    public func remove(videoID: String, fromPlaylist id: String) async throws {
        try await http.perform(
            "DELETE", "/api/playlists/\(try Self.segment(id))/videos/\(try Self.segment(videoID))")
    }

    public func reorder(playlist id: String, videoIDs: [String]) async throws {
        try await http.perform(
            "PUT", "/api/playlists/\(try Self.segment(id))/videos/order", body: VideosBody(videoIds: videoIDs))
    }

    /// `items` of the library lists: video views; one that no longer decodes is left out.
    private struct VideoPage: Decodable {
        var items: [Lenient<Video>]?
        var nextCursor: String?
    }

    private func videoPage(_ path: String, cursor: String?) async throws -> ViewerPage<Video> {
        var query = [URLQueryItem(name: "limit", value: "50")]
        if let cursor, !cursor.isEmpty { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        let body: Wrapped<VideoPage> = try await http.get(path, query: query, signedIn: true)
        let next = body.value.nextCursor.flatMap { $0.isEmpty ? nil : $0 }
        return ViewerPage(items: (body.value.items ?? []).compactMap(\.value), next: next)
    }

    public func watchLater(cursor: String?) async throws -> ViewerPage<Video> {
        try await videoPage("/api/library/watch-later", cursor: cursor)
    }

    private struct Saved: Decodable { var saved: Bool }

    public func isInWatchLater(videoID: String) async throws -> Bool {
        let body: Wrapped<Saved> = try await http.get(
            "/api/library/watch-later/\(try Self.segment(videoID))", signedIn: true)
        return body.value.saved
    }

    public func setWatchLater(_ saved: Bool, videoID: String) async throws {
        if saved {
            try await http.perform("POST", "/api/library/watch-later", body: VideoBody(videoId: videoID))
        } else {
            try await http.perform("DELETE", "/api/library/watch-later/\(try Self.segment(videoID))")
        }
    }

    private struct HistoryPage: Decodable {
        var entries: [HistoryEntry]
        var hasMore: Bool?
        var cursor: String?
    }

    public func history(cursor: String?) async throws -> ViewerPage<HistoryEntry> {
        var query = [URLQueryItem(name: "limit", value: "50"), URLQueryItem(name: "sort", value: "newest")]
        if let cursor, !cursor.isEmpty { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        let page: HistoryPage = try await http.get("/api/watch-history", query: query, signedIn: true)
        return ViewerPage(items: page.entries, next: page.hasMore == true ? page.cursor.flatMap { $0.isEmpty ? nil : $0 } : nil)
    }

    public func removeFromHistory(videoID: String) async throws {
        try await http.perform("DELETE", "/api/watch-history/\(try Self.segment(videoID))")
    }

    public func clearHistory() async throws { try await http.perform("DELETE", "/api/watch-history") }

    private struct Paused: Codable { var paused: Bool }

    public func isHistoryPaused() async throws -> Bool {
        let body: Paused = try await http.get("/api/watch-history/settings", signedIn: true)
        return body.paused
    }

    public func setHistoryPaused(_ paused: Bool) async throws {
        try await http.perform("PUT", "/api/watch-history/settings", body: Paused(paused: paused))
    }

    private struct Watch: Encodable {
        var videoId: String
        var duration: Double
        var progress: Double
    }

    public func recordWatch(videoID: String, durationSeconds: Double, progressSeconds: Double) async throws {
        guard durationSeconds > 0 else { return }
        try await http.perform(
            "POST", "/api/watch-history",
            body: Watch(videoId: videoID, duration: durationSeconds, progress: max(0, progressSeconds)))
    }

    public func liked(cursor: String?) async throws -> ViewerPage<Video> {
        try await videoPage("/api/library/liked", cursor: cursor)
    }

    private struct SubscriptionsPage: Decodable {
        var data: [ChannelSummary]
        var total: Int?
        var page: Int?
        var pageSize: Int?
    }

    public func subscriptions(page: Int) async throws -> ViewerPage<ChannelSummary> {
        let body: SubscriptionsPage = try await http.get(
            "/api/profile/subscriptions",
            query: [URLQueryItem(name: "page", value: String(page)), URLQueryItem(name: "pageSize", value: "50")],
            signedIn: true)
        let size = body.pageSize ?? 50
        let more = (body.total ?? 0) > page * size
        return ViewerPage(items: body.data, next: more ? String(page + 1) : nil)
    }
}

/// One item of a list that is left out when it does not decode, instead of failing the list.
struct Lenient<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: any Decoder) throws {
        do {
            value = try T(from: decoder)
        } catch {
            UnreadableAnswers.note(T.self, error)
            value = nil
        }
    }
}
