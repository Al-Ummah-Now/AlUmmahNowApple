import Foundation

public struct SubscriptionFeedPage: Decodable, Sendable {
    public let data: [ViewerExplorePage.Entry]
    public let cursor: String?
}

public struct SubscribedChannelsPage: Decodable, Sendable {
    public let data: [ViewerCollectionEntry]
    public let total: Int
    public let page: Int
    public let pageSize: Int

    public var nextPage: Int? { total > 0 && pageSize > 0 && page <= (total - 1) / pageSize ? page + 1 : nil }
}

public protocol SubscriptionFeedServing: Sendable {
    func feed(cursor: String?) async throws -> SubscriptionFeedPage
    func channels(page: Int) async throws -> SubscribedChannelsPage
}

struct NativeSubscriptionFeed: SubscriptionFeedServing {
    let baseURL: URL
    let auth: any AuthSessionProviding
    let session: URLSession

    func feed(cursor: String?) async throws -> SubscriptionFeedPage {
        guard let token = try await auth.accessToken(), !token.isEmpty else { throw CoreError.signInRequired }
        var query = [URLQueryItem(name: "limit", value: "24")]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await APITransport(baseURL: baseURL, session: session).get(
            "api/profile/subscriptions/feed", query: query, bearerToken: token)
    }

    func channels(page: Int) async throws -> SubscribedChannelsPage {
        guard let token = try await auth.accessToken(), !token.isEmpty else { throw CoreError.signInRequired }
        return try await APITransport(baseURL: baseURL, session: session).get(
            "api/profile/subscriptions", query: [.init(name: "page", value: String(page))], bearerToken: token)
    }
}

struct FixtureSubscriptionFeed: SubscriptionFeedServing {
    func feed(cursor: String?) async throws -> SubscriptionFeedPage {
        .init(
            data: FixtureCatalogService.videos.map {
                .init(
                    id: $0.id, title: $0.title, titleLocalized: $0.titleLocalized, thumbnailUrl: $0.thumbnailURL,
                    channelName: $0.channelName, channelNameLocalized: $0.channelNameLocalized, duration: $0.durationSeconds,
                    views: $0.views, dateCreated: ServerDate($0.dateCreated))
            },
            cursor: nil)
    }

    func channels(page: Int) async throws -> SubscribedChannelsPage {
        guard page == 1 else { return .init(data: [], total: 1, page: page, pageSize: 24) }
        let profile = try await FixtureCatalogService().channelProfile(id: "fixture-channel")
        let channel = ViewerCollectionEntry(
            id: "fixture-channel", title: nil, titleLocalized: nil, name: profile.name, nameLocalized: profile.nameLocalized,
            content: nil, avatarUrl: profile.avatarUrl)
        return .init(data: [channel], total: 1, page: page, pageSize: 24)
    }
}

public protocol ViewerAccountMenuServing: Sendable {
    func hasChannels() async throws -> Bool
    func invitations() async throws -> Int
    /// The channels the account owns or helps run: what they wrote is its own (`ViewerOwnership`).
    func channelIDs() async throws -> Set<String>
}

extension NativeSubscriptionFeed: ViewerAccountMenuServing {
    private struct Envelope<T: Decodable>: Decodable { let data: T }
    private struct Row: Decodable {}
    private struct Channel: Decodable { let id: String }
    private struct Invites: Decodable { let invites: [Row] }

    public func hasChannels() async throws -> Bool {
        guard let token = try await auth.accessToken() else { return false }
        let response: Envelope<[Row]> = try await APITransport(baseURL: baseURL, session: session)
            .get("api/channels/access", bearerToken: token)
        return !response.data.isEmpty
    }

    public func channelIDs() async throws -> Set<String> {
        guard let token = try await auth.accessToken() else { return [] }
        let response: Envelope<[Channel]> = try await APITransport(baseURL: baseURL, session: session)
            .get("api/channels/access", bearerToken: token)
        return Set(response.data.map(\.id))
    }

    public func invitations() async throws -> Int {
        guard let token = try await auth.accessToken() else { return 0 }
        let response: Envelope<Invites> = try await APITransport(baseURL: baseURL, session: session)
            .get("api/channel-invites", bearerToken: token)
        return response.data.invites.count
    }
}

extension FixtureSubscriptionFeed: ViewerAccountMenuServing {
    public func hasChannels() async throws -> Bool { true }
    public func invitations() async throws -> Int { 1 }
    /// The fixture channel's own videos keep their Report and Block for the existing screens and tests.
    public func channelIDs() async throws -> Set<String> { [] }
}
