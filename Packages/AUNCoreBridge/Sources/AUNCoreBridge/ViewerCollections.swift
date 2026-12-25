import Foundation

public struct ViewerArtwork: Decodable, Sendable {
    public let thumbnailUrl: URL?
}

public struct ViewerCollectionEntry: Identifiable, Decodable, Sendable {
    public let id: String
    public let title: String?
    public let titleLocalized: LocalizedText?
    public let name: String?
    public let nameLocalized: LocalizedText?
    public let content: String?

    public var thumbnailUrl: URL?
    public var avatarUrl: URL?
    public var cover: ViewerArtwork?
    public var collectionArtwork: URL? { thumbnailUrl ?? cover?.thumbnailUrl ?? avatarUrl }
    public var channelName: String?
    public var channelNameLocalized: LocalizedText?
    public var views: Int?
    public var duration: Double?
    public var publishedAt: ServerDate?
    public var dateCreated: ServerDate?

    public var video: Video {
        Video(
            id: id, title: title ?? name ?? "", titleLocalized: titleLocalized ?? nameLocalized,
            thumbnailURL: thumbnailUrl, channelName: channelName, channelNameLocalized: channelNameLocalized,
            views: views ?? 0, durationSeconds: duration,
            dateCreated: ServerDate.published(publishedAt, dateCreated))
    }

    public func label(_ language: AppLanguage) -> String {
        let fallback = title ?? name ?? content ?? id
        return (titleLocalized ?? nameLocalized)?.value(for: language, fallback: fallback) ?? fallback
    }
}

public struct ViewerChannelSection: Identifiable, Decodable, Sendable {
    public let id: String
    public let title: String?
    public let type: String
    public let populatedContent: Content?
    public let isEmpty: Bool?

    public struct Content: Decodable, Sendable {
        public let videos: [ViewerCollectionEntry]?
        public let playlists: [ViewerCollectionEntry]?
        public let playlist: ViewerCollectionEntry?
        public let channels: [ViewerCollectionEntry]?
        public let posts: [ViewerCollectionEntry]?
        public let streams: [ViewerCollectionEntry]?
        public let spotlight: Spotlight?
        public struct Spotlight: Decodable, Sendable {
            public let trailer: ViewerCollectionEntry?
            public let returning: ViewerCollectionEntry?
        }
    }
}

public struct ViewerChannelProfile: Decodable, Sendable {
    public let userId: String?
    public let handle: String?
    public let name: String?
    public let nameLocalized: LocalizedText?
    public let description: String?
    public let descriptionLocalized: LocalizedText?
    public let coverUrl: URL?
    public let avatarUrl: URL?
    public let subscribersCount: Int?
}

public enum ViewerChannelShelf: String, CaseIterable, Sendable {
    case videos, shorts, playlists
}

public struct ViewerChannelPage: Decodable, Sendable {
    public let data: [ViewerCollectionEntry]
    public let cursor: String?
}

public struct ViewerChannelSubscription: Decodable, Sendable {
    public let isSubscribed: Bool
    public let subscriberCount: Int
}

public struct ViewerPlaylistDetails: Decodable, Sendable {
    public let title: String?
    public let titleLocalized: LocalizedText?
    public let channelName: String?
    public let channelNameLocalized: LocalizedText?
    public let videosCount: Int?
    public let videos: [String]?
    public let videoItems: [ViewerCollectionEntry]

    public var count: Int { videosCount ?? videos?.count ?? videoItems.count }
    public var queue: [String] { videos ?? videoItems.map(\.id) }
}

public protocol ViewerCollectionsServing: ViewerSearching, CatalogServicing {
    func channelPage(id: String, shelf: ViewerChannelShelf, cursor: String?) async throws -> ViewerChannelPage
    func channelSubscription(id: String) async throws -> ViewerChannelSubscription
    func setChannelSubscription(id: String, subscribed: Bool) async throws -> ViewerChannelSubscription
    func ownsChannel(profile: ViewerChannelProfile) async throws -> Bool
    func channelProfile(id: String) async throws -> ViewerChannelProfile
    func viewerPlaylist(id: String) async throws -> ViewerPlaylistDetails
    func channelSections(id: String) async throws -> [ViewerChannelSection]
}

extension FixtureCatalogService: ViewerCollectionsServing {
    static func channelArtwork(_ name: String) -> URL? {
        Bundle.module.url(forResource: name, withExtension: "jpg", subdirectory: "channels")
    }

    public func channelProfile(id: String) async throws -> ViewerChannelProfile {
        guard id == "fixture-channel" else { throw CoreError.notFound }
        return .init(
            userId: nil, handle: AppBrand.current.token, name: FixtureLibrary.channelName.en,
            nameLocalized: FixtureLibrary.channelName,
            description: nil,
            descriptionLocalized: .init(
                en: "Reflections on the Quran and community life.", ar: "تأملات في القرآن وحياة المجتمع."),
            coverUrl: Self.channelArtwork("fixture-banner"), avatarUrl: Self.channelArtwork("fixture-avatar"),
            subscribersCount: FixtureLibrary.subscribers)
    }

    public func ownsChannel(profile: ViewerChannelProfile) async throws -> Bool { false }

    public func channelSubscription(id: String) async throws -> ViewerChannelSubscription {
        .init(isSubscribed: false, subscriberCount: FixtureLibrary.subscribers)
    }

    public func setChannelSubscription(id: String, subscribed: Bool) async throws -> ViewerChannelSubscription {
        .init(isSubscribed: subscribed, subscriberCount: FixtureLibrary.subscribers + (subscribed ? 1 : 0))
    }

    public func channelPage(id: String, shelf: ViewerChannelShelf, cursor: String?) async throws -> ViewerChannelPage {
        guard id == "fixture-channel" else { throw CoreError.notFound }
        guard cursor == nil else { return .init(data: [], cursor: nil) }
        let entries = fixtureEntries
        let data: [ViewerCollectionEntry]
        switch shelf {
        case .videos:
            data = entries.filter { Self.shortNames[$0.id] == nil }
        case .shorts:
            data = entries.filter { Self.shortNames[$0.id] != nil }
        case .playlists:
            data = [fixturePlaylistCard]
        }
        return .init(data: data, cursor: nil)
    }

    public func viewerPlaylist(id: String) async throws -> ViewerPlaylistDetails {
        guard id == "fixture-playlist" else { throw CoreError.notFound }
        // `-AUNFixturePlaylistShort YES` starts it with a Short, for the player's tall shape.
        let shortFirst = UserDefaults.standard.bool(forKey: "AUNFixturePlaylistShort")
        let short = fixtureEntries.filter { shortFirst && $0.id == "fixture-5" }
        return .init(
            title: fixturePlaylistCard.title, titleLocalized: fixturePlaylistCard.titleLocalized,
            channelName: FixtureLibrary.channelName.en, channelNameLocalized: FixtureLibrary.channelName,
            videosCount: nil, videos: nil, videoItems: Array((short + fixtureEntries).prefix(5)))
    }

    private var fixturePlaylistCard: ViewerCollectionEntry {
        .init(
            id: "fixture-playlist", title: "Selected videos",
            titleLocalized: .init(en: "Selected videos", ar: "مرئيات مختارة"),
            name: nil, nameLocalized: nil, content: nil, thumbnailUrl: fixtureEntries.first?.thumbnailUrl)
    }

    private var fixtureEntries: [ViewerCollectionEntry] {
        Self.videos.map {
            .init(
                id: $0.id, title: $0.title, titleLocalized: $0.titleLocalized, name: nil, nameLocalized: nil, content: nil,
                thumbnailUrl: Self.shortNames[$0.id].flatMap(Self.channelArtwork) ?? $0.thumbnailURL,
                channelName: $0.channelName, channelNameLocalized: $0.channelNameLocalized,
                views: $0.views, duration: $0.durationSeconds, dateCreated: ServerDate($0.dateCreated))
        }
    }

    public func channelSections(id: String) async throws -> [ViewerChannelSection] {
        guard id == "fixture-channel" else { throw CoreError.notFound }
        return [
            .init(
                id: "uploads", title: nil, type: "recent_uploads",
                populatedContent:
                    .init(
                        videos: Array(fixtureEntries.filter { Self.shortNames[$0.id] == nil }.prefix(4)),
                        playlists: nil, playlist: nil, channels: nil, posts: nil, streams: nil, spotlight: nil),
                isEmpty: false),
            .init(
                id: "shorts", title: nil, type: "shorts",
                populatedContent: .init(
                    videos: fixtureEntries.filter { Self.shortNames[$0.id] != nil },
                    playlists: nil, playlist: nil, channels: nil, posts: nil, streams: nil, spotlight: nil), isEmpty: false),
            .init(
                id: "playlists", title: nil, type: "created_playlists",
                populatedContent: .init(
                    videos: nil, playlists: [fixturePlaylistCard], playlist: nil, channels: nil,
                    posts: nil, streams: nil, spotlight: nil), isEmpty: false),

        ]
    }
}
