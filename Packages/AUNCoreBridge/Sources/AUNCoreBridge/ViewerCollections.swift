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
    /// Credited channels; see `Video.collaborators`.
    public var collaborators: VideoCredits?
    public var madeForKids: Bool?
    public var channelId: String?
    public var channelAvatarUrl: URL?
    public var isShort: Bool?

    public var video: Video {
        var video = Video(
            id: id, title: title ?? name ?? "", titleLocalized: titleLocalized ?? nameLocalized,
            thumbnailURL: thumbnailUrl, channelName: channelName, channelNameLocalized: channelNameLocalized,
            views: views ?? 0, durationSeconds: duration,
            dateCreated: ServerDate.published(publishedAt, dateCreated)
        )
        .crediting(collaborators, madeForKids: madeForKids, channelID: channelId, avatar: channelAvatarUrl)
        video.isShort = isShort ?? false
        return video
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
    /// Shorts: `popular` or `latest`.
    public var sort: String?
    /// Live streams: `past`, or on air and coming.
    public var liveFilter: String?

    /// The key of its default title ("Popular Shorts" and "Past live streams" are sections of their own).
    public var titleKey: String {
        switch (type, sort, liveFilter) {
        case ("shorts", "popular", _): "shorts_popular"
        case ("live_streams", _, "past"): "live_streams_past"
        default: type
        }
    }

    public struct Content: Decodable, Sendable {
        public let videos: [ViewerCollectionEntry]?
        public let playlists: [ViewerCollectionEntry]?
        public let playlist: ViewerCollectionEntry?
        public let channels: [ViewerCollectionEntry]?
        public let posts: [ViewerSectionPost]?
        public let streams: [LiveStream]?
        public let spotlight: Spotlight?
        public struct Spotlight: Decodable, Sendable {
            public let trailer: ViewerCollectionEntry?
            public let returning: ViewerCollectionEntry?
        }
    }
}

extension ViewerChannelSection.Content {
    private enum CodingKeys: String, CodingKey { case videos, playlists, playlist, channels, posts, streams, spotlight }

    /// A post or stream that cannot be read is left out; the rest of the page still shows.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            videos: try c.decodeIfPresent([ViewerCollectionEntry].self, forKey: .videos),
            playlists: try c.decodeIfPresent([ViewerCollectionEntry].self, forKey: .playlists),
            playlist: try c.decodeIfPresent(ViewerCollectionEntry.self, forKey: .playlist),
            channels: try c.decodeIfPresent([ViewerCollectionEntry].self, forKey: .channels),
            posts: (try? c.decodeIfPresent([Lenient<ViewerSectionPost>].self, forKey: .posts))?.compactMap(\.value),
            streams: (try? c.decodeIfPresent([Lenient<LiveStream>].self, forKey: .streams))?.compactMap(\.value),
            spotlight: try c.decodeIfPresent(Spotlight.self, forKey: .spotlight))
    }
}

/// A community post as a channel's Home shows it: the start of its text, one image, and its counts.
public struct ViewerSectionPost: Identifiable, Hashable, Decodable, Sendable {
    public struct Image: Hashable, Decodable, Sendable { public let url: String? }
    public struct Poll: Hashable, Decodable, Sendable { public let question: String? }

    public let id: String
    public var channelId: String?
    public var type: String?
    public var content: String?
    public var image: Image?
    public var gifUrl: String?
    public var videoId: String?
    public var poll: Poll?
    public var likes: Int?
    public var comments: Int?
    public var pinned: Bool?
    public var createdAt: ServerDate?

    public var picture: URL? {
        [image?.url, gifUrl].compactMap { $0 }.first { !$0.isEmpty }.flatMap { URL(string: $0) }
    }
    /// Its text, else what its poll asks.
    public var text: String {
        let words = (content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? poll?.question ?? "" : words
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
    /// The channels credited on an item as this viewer sees them now, with their subscriber counts and which of them the
    /// viewer subscribes to.
    func collaborators(of item: CreditedItem) async throws -> [VideoCollaborator]
}

extension ViewerCollectionsServing {
    public func collaborators(of item: CreditedItem) async throws -> [VideoCollaborator] { [] }
}

extension FixtureCatalogService: ViewerCollectionsServing {
    static func channelArtwork(_ name: String) -> URL? {
        Bundle.module.url(forResource: name, withExtension: "jpg", subdirectory: "channels")
    }

    public func channelProfile(id: String) async throws -> ViewerChannelProfile {
        if FixtureCollaborations.isOn, let channel = FixtureCollaborations.all.first(where: { $0.id == id }) {
            return .init(
                userId: nil, handle: channel.handle, name: channel.name, nameLocalized: channel.nameLocalized,
                description: nil, descriptionLocalized: nil, coverUrl: nil, avatarUrl: channel.avatarURL,
                subscribersCount: channel.subscriberCount)
        }
        if id != "fixture-channel", let channel = FixtureSubscriptions.all.first(where: { $0.id == id }) {
            return .init(
                userId: nil, handle: channel.handle, name: channel.name, nameLocalized: channel.nameLocalized, description: nil,
                descriptionLocalized: nil, coverUrl: nil, avatarUrl: channel.avatarURL,
                subscribersCount: Self.fixtureSubscribers(id))
        }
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
        if FixtureCollaborations.isOn { return FixtureCollaborations.subscription(id) }
        // Someone signed out has no subscriptions.
        let signedIn = UserDefaults.standard.bool(forKey: "AUNFixtureSignedIn")
        let subscribed = signedIn ? await FixtureSubscriptions.shared.contains(id) : false
        return .init(isSubscribed: subscribed, subscriberCount: Self.fixtureSubscribers(id))
    }

    private static func fixtureSubscribers(_ id: String) -> Int { isOtherSubscription(id) ? 1_240 : FixtureLibrary.subscribers }

    /// A subscribed fixture channel besides the brand's own: a page with a name and a picture, and no videos.
    private static func isOtherSubscription(_ id: String) -> Bool {
        id != "fixture-channel" && FixtureSubscriptions.all.contains { $0.id == id }
    }

    public func setChannelSubscription(id: String, subscribed: Bool) async throws -> ViewerChannelSubscription {
        if FixtureCollaborations.isOn {
            FixtureCollaborations.Subscriptions.shared.set(id, subscribed)
            return FixtureCollaborations.subscription(id)
        }
        if subscribed {
            await FixtureSubscriptions.shared.add(id)
        } else {
            await FixtureSubscriptions.shared.remove(id)
        }
        return .init(isSubscribed: subscribed, subscriberCount: Self.fixtureSubscribers(id) + (subscribed ? 1 : 0))
    }

    public func collaborators(of item: CreditedItem) async throws -> [VideoCollaborator] {
        guard case .video(let id) = item else { return [] }
        return FixtureCollaborations.channels(on: id).map {
            var channel = $0
            let now = FixtureCollaborations.subscription($0.id)
            (channel.subscriberCount, channel.isSubscribed) = (now.subscriberCount, now.isSubscribed)
            return channel
        }
    }

    public func channelPage(id: String, shelf: ViewerChannelShelf, cursor: String?) async throws -> ViewerChannelPage {
        if Self.isOtherSubscription(id) { return .init(data: [], cursor: nil) }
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
            videosCount: nil, videos: nil, videoItems: Array((short + fixtureEntries).prefix(FixtureLongPages.isOn ? 20 : 5)))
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
                views: $0.views, duration: $0.durationSeconds, dateCreated: ServerDate($0.dateCreated),
                collaborators: VideoCredits($0.collaborators), madeForKids: $0.madeForKids, channelId: $0.channelID,
                channelAvatarUrl: $0.channelAvatarURL, isShort: Self.shortNames[$0.id] != nil)
        }
    }

    public func channelSections(id: String) async throws -> [ViewerChannelSection] {
        if Self.isOtherSubscription(id) { return [] }
        guard id == "fixture-channel" else { throw CoreError.notFound }
        return fixtureLiveAndPostSections + fixtureCollaborationSection + [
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

    /// Another channel's videos and a recording, newest first across both, as `CollaborationShelf` on the web.
    private var fixtureCollaborationSection: [ViewerChannelSection] {
        guard FixtureCollaborations.isOn else { return [] }
        let circle = FixtureCollaborations.studyCircle
        let mine = VideoCollaborator(
            id: "fixture-channel", name: FixtureLibrary.channelName.en ?? "", nameLocalized: FixtureLibrary.channelName,
            avatarURL: Self.channelArtwork("fixture-avatar"))
        let videos = Self.videos.filter { ["fixture-7", "fixture-8"].contains($0.id) }.map {
            ViewerCollectionEntry(
                id: $0.id, title: $0.title, titleLocalized: $0.titleLocalized, name: nil, nameLocalized: nil, content: nil,
                thumbnailUrl: $0.thumbnailURL, channelName: circle.name, channelNameLocalized: circle.nameLocalized,
                views: $0.views, duration: $0.durationSeconds, dateCreated: ServerDate($0.dateCreated),
                collaborators: VideoCredits([mine]), channelId: circle.id, channelAvatarUrl: circle.avatarURL)
        }
        let language = AppLanguage.current(defaults: .standard)
        var recording = LiveStream(
            id: FixtureLiveService.recordingID,
            title: language == .ar ? "قراءة في سورة الكهف" : "A reading of Surah Al-Kahf", status: .ended,
            channelID: circle.id, channelName: circle.displayName(language),
            thumbnailURL: FixtureLibrary.thumbnail("kahf"), startedAt: Date().addingTimeInterval(-50 * 86_400),
            endedAt: Date().addingTimeInterval(-50 * 86_400 + 3600), hasRecording: true)
        recording.collaborators = [mine]
        recording.channelAvatarURL = circle.avatarURL
        return [
            .init(
                id: "collaborations", title: nil, type: "collaborations",
                populatedContent: .init(
                    videos: videos, playlists: nil, playlist: nil, channels: nil, posts: nil, streams: [recording],
                    spotlight: nil), isEmpty: false)
        ]
    }

    /// `-AUNFixtureHomeSections YES`: the creator's live and community sections first.
    private var fixtureLiveAndPostSections: [ViewerChannelSection] {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "AUNFixtureHomeSections") else { return [] }
        let language = AppLanguage.current(defaults: defaults)
        let live = FixtureLiveService(language: language)
        func section(
            _ id: String, _ type: String, streams: [LiveStream]? = nil, posts: [ViewerSectionPost]? = nil, filter: String? = nil
        ) -> ViewerChannelSection {
            .init(
                id: id, title: nil, type: type,
                populatedContent: .init(
                    videos: nil, playlists: nil, playlist: nil, channels: nil, posts: posts, streams: streams, spotlight: nil),
                isEmpty: false, liveFilter: filter)
        }
        let posts = FixtureCommunityService.samplePosts(channelID: "fixture-channel", language: language).map {
            ViewerSectionPost(
                id: $0.id, channelId: $0.channelID,
                content: FixtureLongPages.isOn ? Array(repeating: $0.content, count: 12).joined(separator: " ") : $0.content,
                image: FixtureLongPages.isOn ? .init(url: Self.videos.first?.thumbnailURL?.absoluteString) : nil,
                videoId: FixtureLongPages.isOn ? "fixture-1" : nil, likes: $0.likes, comments: $0.comments,
                pinned: $0.pinned, createdAt: ServerDate($0.createdAt))
        }
        return [
            section("live", "live_streams", streams: live.channelStreams(.live) + live.channelStreams(.scheduled)),
            section("past", "live_streams", streams: live.channelStreams(.ended), filter: "past"),
            section("posts", "community_posts", posts: posts),
        ]
    }
}

/// One item of a channel's `collaborations` section: another channel's video, or its recording.
public enum ViewerCollaboration: Identifiable, Sendable {
    case video(ViewerCollectionEntry)
    case stream(LiveStream)

    public var id: String {
        switch self {
        case .video(let entry): "video-\(entry.id)"
        case .stream(let stream): "stream-\(stream.id)"
        }
    }

    /// When it was published, or when the broadcast ended.
    var date: Date {
        switch self {
        case .video(let entry): entry.video.publishedDate ?? .distantPast
        case .stream(let stream): stream.endedAt ?? stream.startedAt ?? .distantPast
        }
    }
}

extension ViewerChannelSection {
    public var isCollaborations: Bool { type == "collaborations" }

    /// The section's videos and recordings as one list, the newest first.
    public var collaborations: [ViewerCollaboration] {
        let items = (populatedContent?.videos ?? []).map(ViewerCollaboration.video)
        return (items + (populatedContent?.streams ?? []).map(ViewerCollaboration.stream))
            .enumerated().sorted { ($1.element.date, $0.offset) < ($0.element.date, $1.offset) }.map(\.element)
    }
}
