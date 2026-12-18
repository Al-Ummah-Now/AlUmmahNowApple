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

        public var card: Video {
            Video(
                id: id, title: title, titleLocalized: titleLocalized, thumbnailURL: thumbnailUrl,
                channelName: channelName, channelNameLocalized: channelNameLocalized,
                views: views ?? 0, durationSeconds: duration)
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
                .init(id: $0.id, title: $0.title, titleLocalized: $0.titleLocalized, thumbnailUrl: $0.thumbnailURL)
            })
    }

    public func explore(language: String?) async throws -> ViewerExplorePage {
        let videos = Self.videos
        return ViewerExplorePage(
            categories: [
                .init(value: "quran_tafsir", label: .init(en: "Quran and Tafsir", ar: "القرآن والتفسير"), count: videos.count)
            ],
            newChannels: [
                .init(id: "fixture-channel", name: FixtureLibrary.channelName.en ?? "", nameLocalized: FixtureLibrary.channelName)
            ], seasonal: [])
    }
}
