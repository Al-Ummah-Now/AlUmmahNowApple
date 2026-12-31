import Foundation

public struct ViewerSearchQuery: Sendable, Hashable {
    public var text: String
    public var type: String?
    public var format: String?
    public var duration: String?
    public var date: String?
    public var language: String?
    public var category: String?
    public var channelID: String?
    public var verified = false
    public var sort: String?
    public var cursor: String?

    public init(text: String) { self.text = text }

    var parameters: [URLQueryItem] {
        let filters = [
            ("q", Optional(text.trimmingCharacters(in: .whitespacesAndNewlines))), ("type", type), ("format", format),
            ("duration", duration), ("date", date), ("language", language), ("category", category),
            ("channelId", channelID), ("verified", verified ? "true" : nil), ("sort", sort), ("cursor", cursor),
        ]
        return filters.compactMap { name, value in
            guard let value, !value.isEmpty else { return nil }
            return URLQueryItem(name: name, value: value)
        }
    }
}

public struct ViewerSearchItem: Decodable, Sendable {
    public let type: String
    public let id: String
    public let video: Content?
    public let channel: Content?
    public let playlist: Content?
    public let post: Content?

    public struct Content: Decodable, Sendable {
        public let title: String?
        public let titleLocalized: LocalizedText?
        public let name: String?
        public let nameLocalized: LocalizedText?
        public let isShort: Bool?
        public let handle: String?
        public let content: String?
        public var thumbnailUrl: URL?
        public var avatarUrl: URL?
        public var cover: ViewerArtwork?
        public var collectionArtwork: URL? { thumbnailUrl ?? cover?.thumbnailUrl ?? avatarUrl }
        public var channelName: String?
        public var channelNameLocalized: LocalizedText?
        public var duration: Double?
        public var views: Int?
        public var publishedAt: ServerDate?
        public var dateCreated: ServerDate?
        /// Credited channels; see `Video.collaborators`.
        public var collaborators: VideoCredits?
        public var madeForKids: Bool?
        public var channelId: String?
        public var channelAvatarUrl: URL?

        public func card(id: String) -> Video {
            var video = Video(
                id: id, title: title ?? "", titleLocalized: titleLocalized,
                thumbnailURL: thumbnailUrl, channelName: channelName, channelNameLocalized: channelNameLocalized,
                views: views ?? 0, durationSeconds: duration,
                dateCreated: ServerDate.published(publishedAt, dateCreated)
            )
            .crediting(collaborators, madeForKids: madeForKids, channelID: channelId, avatar: channelAvatarUrl)
            video.isShort = isShort ?? false
            return video
        }
    }
}

public struct ViewerSearchPage: Decodable, Sendable {
    public let results: [ViewerSearchItem]
    public let nextCursor: String?
}

public struct ViewerSuggestion: Decodable, Sendable {
    public let text: String
    public let titleLocalized: LocalizedText?
    public let type: String
    public let id: String?
}

public protocol ViewerSearching: Sendable {
    func search(_ query: ViewerSearchQuery) async throws -> ViewerSearchPage
    func suggestions(for text: String) async throws -> [ViewerSuggestion]
}
