import Foundation

public struct ViewerExplorePage: Decodable, Sendable {
    public let categories: [Category]
    public let newChannels: [Channel]
    public let seasonal: [Rail]

    public struct Category: Decodable, Sendable {
        public let value: String
        public let label: LocalizedText
        public let count: Int
    }
    public struct Channel: Decodable, Identifiable, Sendable {
        public let id: String
        public let name: String
        public let nameLocalized: LocalizedText?
    }
    public struct Rail: Decodable, Identifiable, Sendable {
        public let id: String
        public let title: LocalizedText
        public let videos: [Entry]
    }
    public struct Entry: Decodable, Identifiable, Sendable {
        public let id: String
        public let title: String
        public let titleLocalized: LocalizedText?
        public var thumbnailUrl: URL?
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
        public var isShort: Bool?

        public var card: Video {
            var video = Video(
                id: id, title: title, titleLocalized: titleLocalized, thumbnailURL: thumbnailUrl,
                channelName: channelName, channelNameLocalized: channelNameLocalized,
                views: views ?? 0, durationSeconds: duration,
                dateCreated: ServerDate.published(publishedAt, dateCreated)
            )
            .crediting(collaborators, madeForKids: madeForKids, channelID: channelId, avatar: channelAvatarUrl)
            video.isShort = isShort ?? false
            return video
        }
    }
}

public protocol ViewerExploring: ViewerSearching {
    func trending(language: String?) async throws -> ViewerExplorePage.Rail
    func explore(language: String?) async throws -> ViewerExplorePage
}

extension FixtureCatalogService: ViewerExploring {
    public func trending(language: String?) async throws -> ViewerExplorePage.Rail {
        .init(
            id: "week", title: .init(en: "Trending this week", ar: "رائج هذا الأسبوع"),
            videos: Self.videos.prefix(12).map {
                .init(
                    id: $0.id, title: $0.title, titleLocalized: $0.titleLocalized, thumbnailUrl: $0.thumbnailURL,
                    channelName: $0.channelName, channelNameLocalized: $0.channelNameLocalized, duration: $0.durationSeconds,
                    views: $0.views, dateCreated: ServerDate($0.dateCreated),
                    collaborators: VideoCredits($0.collaborators), madeForKids: $0.madeForKids, channelId: $0.channelID,
                    channelAvatarUrl: $0.channelAvatarURL, isShort: Self.shortNames[$0.id] != nil)
            })
    }

    public func explore(language: String?) async throws -> ViewerExplorePage {
        let videos = Self.videos
        let categoriesOff = UserDefaults.standard.bool(forKey: "AUNFixtureCategoriesOff")
        return ViewerExplorePage(
            categories: categoriesOff
                ? []
                : [
                    .init(
                        value: "quran_tafsir", label: .init(en: "Quran and Tafsir", ar: "القرآن والتفسير"), count: videos.count),
                    .init(value: "hadith_studies", label: .init(en: "Hadith", ar: "الحديث"), count: 3),
                    .init(value: "fiqh", label: .init(en: "Fiqh", ar: "الفقه"), count: 2),
                ],
            newChannels: [
                .init(id: "fixture-channel", name: FixtureLibrary.channelName.en ?? "", nameLocalized: FixtureLibrary.channelName)
            ], seasonal: [])
    }
}
