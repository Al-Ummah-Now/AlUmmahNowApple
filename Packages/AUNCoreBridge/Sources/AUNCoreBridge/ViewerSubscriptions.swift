import Foundation

public struct SubscriptionFeedPage: Decodable, Sendable {
    public let data: [ViewerExplorePage.Entry]
    public let cursor: String?

    public init(data: [ViewerExplorePage.Entry], cursor: String?) {
        self.data = data
        self.cursor = cursor
    }
}

/// A channel the viewer is subscribed to, in the Subscriptions page's row and in All subscriptions.
public struct SubscribedChannel: Identifiable, Hashable, ServerRow, Sendable {
    public let id: String
    public var name: String
    public var nameLocalized: LocalizedText?
    public var avatarURL: URL?
    public var handle: String?
    public var isLive: Bool
    /// It has videos newer than the viewer's last visit to its page.
    public var hasNew: Bool
    /// Only in All subscriptions, as is the number of subscribers.
    public var latestVideoAt: ServerDate?
    public var subscribersCount: Int?

    public init(
        id: String, name: String, nameLocalized: LocalizedText? = nil, avatarURL: URL? = nil, handle: String? = nil,
        isLive: Bool = false, hasNew: Bool = false, latestVideoAt: ServerDate? = nil, subscribersCount: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.nameLocalized = nameLocalized
        self.avatarURL = avatarURL
        self.handle = handle
        self.isLive = isLive
        self.hasNew = hasNew
        self.latestVideoAt = latestVideoAt
        self.subscribersCount = subscribersCount
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, nameLocalized, handle, isLive, hasNew, latestVideoAt, subscribersCount
        case avatarURL = "avatarUrl"
    }

    /// Only the id is needed: a channel with an odd picture or date is still the viewer's subscription.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            name: (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "",
            nameLocalized: try? c.decodeIfPresent(LocalizedText.self, forKey: .nameLocalized),
            avatarURL: (try? c.decodeIfPresent(String.self, forKey: .avatarURL)).flatMap { $0.isEmpty ? nil : URL(string: $0) },
            handle: try? c.decodeIfPresent(String.self, forKey: .handle),
            isLive: (try? c.decodeIfPresent(Bool.self, forKey: .isLive)) ?? false,
            hasNew: (try? c.decodeIfPresent(Bool.self, forKey: .hasNew)) ?? false,
            latestVideoAt: try? c.decodeIfPresent(ServerDate.self, forKey: .latestVideoAt),
            subscribersCount: try? c.decodeIfPresent(Int.self, forKey: .subscribersCount))
    }

    /// The name in the reader's language, else the channel's own name, else its handle.
    public func displayName(_ language: AppLanguage) -> String {
        let own = nameLocalized?.value(for: language, fallback: name) ?? name
        let shown = own.trimmingCharacters(in: .whitespacesAndNewlines)
        guard shown.isEmpty, let handle, !handle.isEmpty else { return shown }
        return handle.hasPrefix("@") ? handle : "@" + handle
    }
}

/// A page of the Subscriptions page's row, in the server's order: live, then with new videos, then by newest video.
public struct SubscribedChannelsRowPage: Decodable, Sendable {
    public let data: [SubscribedChannel]
    /// Every subscription, with those that cannot be shown: never a measure of how many `data` still brings.
    public let total: Int
    /// Another page follows. A server without pages answers once, with the first channels.
    public let hasMore: Bool

    public init(data: [SubscribedChannel], total: Int, hasMore: Bool) {
        self.data = data
        self.total = total
        self.hasMore = hasMore
    }

    private enum CodingKeys: String, CodingKey { case data, total, hasMore }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        data = try c.decode([SubscribedChannel].self, forKey: .data)
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? data.count
        hasMore = try c.decodeIfPresent(Bool.self, forKey: .hasMore) ?? false
    }
}

public struct SubscribedChannelsQuery: Hashable, Sendable {
    public enum Sort: String, CaseIterable, Sendable { case activity, name, recent, oldest }
    public enum Filter: String, CaseIterable, Sendable { case all, new, live }

    public var text = ""
    public var filter = Filter.all
    public var sort = Sort.activity
    /// The language names are ordered in.
    public var language = AppLanguage.en

    public init() {}

    /// Some of the subscriptions, not all.
    public var isNarrowed: Bool { filter != .all || !text.isEmpty }
}

/// A page of All subscriptions.
public struct SubscribedChannelsPage: Decodable, Sendable {
    public struct Counts: Decodable, Hashable, Sendable {
        public var all: Int
        public var new: Int
        public var live: Int

        public init(all: Int, new: Int, live: Int) {
            self.all = all
            self.new = new
            self.live = live
        }
    }

    public let data: [SubscribedChannel]
    public let total: Int
    public let page: Int
    public let pageSize: Int
    /// Missing from a server that only has the plain list: it cannot search, filter or order.
    public var counts: Counts?

    public init(data: [SubscribedChannel], total: Int, page: Int, pageSize: Int, counts: Counts? = nil) {
        self.data = data
        self.total = total
        self.page = page
        self.pageSize = pageSize
        self.counts = counts
    }

    public var nextPage: Int? { total > 0 && pageSize > 0 && page <= (total - 1) / pageSize ? page + 1 : nil }
}

/// What an unsubscribe ended, so that it can be undone.
public struct EndedSubscription: Hashable, Sendable {
    public let channelID: String
    /// The viewer's own channels that were subscribed.
    public var channels: [String]
    /// The viewer was subscribed as themselves.
    public var asViewer: Bool
    public var bell: BellLevel

    public init(channelID: String, channels: [String] = [], asViewer: Bool = true, bell: BellLevel = .highlights) {
        self.channelID = channelID
        self.channels = channels
        self.asViewer = asViewer
        self.bell = bell
    }
}

public protocol SubscriptionFeedServing: Sendable {
    func feed(cursor: String?) async throws -> SubscriptionFeedPage
    /// The Subscriptions page's row.
    func row(page: Int) async throws -> SubscribedChannelsRowPage
    /// All subscriptions.
    func channels(_ query: SubscribedChannelsQuery, page: Int) async throws -> SubscribedChannelsPage
    /// The viewer opened the channel's page: its videos so far are no longer new.
    func markVisited(channelID: String) async throws
    func markAllVisited() async throws
    /// Ends every subscription the viewer has to the channel, as themselves and as any of their channels.
    func unsubscribe(channelID: String) async throws -> EndedSubscription
    /// Undoes it: the same subscriptions, with the notification choice they had.
    func resubscribe(_ ended: EndedSubscription) async throws
}

struct NativeSubscriptionFeed: SubscriptionFeedServing {
    let baseURL: URL
    let auth: any AuthSessionProviding
    let session: URLSession

    private static let rowPageSize = 30
    private static let listPageSize = 24

    private var transport: APITransport { APITransport(baseURL: baseURL, session: session) }

    private func token() async throws -> String {
        guard let token = try await auth.accessToken(), !token.isEmpty else { throw CoreError.signInRequired }
        return token
    }

    func feed(cursor: String?) async throws -> SubscriptionFeedPage {
        var query = [URLQueryItem(name: "limit", value: "24")]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await transport.get("api/profile/subscriptions/feed", query: query, bearerToken: token())
    }

    func row(page: Int) async throws -> SubscribedChannelsRowPage {
        try await transport.get(
            "api/profile/subscriptions/menu",
            query: [.init(name: "page", value: String(page)), .init(name: "pageSize", value: String(Self.rowPageSize))],
            bearerToken: token())
    }

    func channels(_ query: SubscribedChannelsQuery, page: Int) async throws -> SubscribedChannelsPage {
        let paging = [
            URLQueryItem(name: "page", value: String(page)), URLQueryItem(name: "pageSize", value: String(Self.listPageSize)),
        ]
        var items = [
            URLQueryItem(name: "sort", value: query.sort.rawValue),
            URLQueryItem(name: "lang", value: query.language.rawValue),
        ]
        if query.filter != .all { items.append(.init(name: "filter", value: query.filter.rawValue)) }
        if !query.text.isEmpty { items.append(.init(name: "q", value: query.text)) }
        return try await transport.get("api/profile/subscriptions", query: items + paging, bearerToken: token())
    }

    private struct Visit: Encodable {
        let target: String
        var channelId: String?
    }

    func markVisited(channelID: String) async throws {
        try await visit(.init(target: "channel", channelId: channelID))
    }

    func markAllVisited() async throws { try await visit(.init(target: "all")) }

    private func visit(_ visit: Visit) async throws {
        _ = try await transport.send(
            method: "POST", path: "api/profile/subscriptions/visits", body: JSONEncoder().encode(visit), bearerToken: token())
    }

    private struct Unsubscribed: Decodable {
        struct Result: Decodable {
            /// `me`, and the ids of the viewer's own channels.
            let unsubscribed: [String]?
            let bell: BellLevel?

            private enum CodingKeys: String, CodingKey { case unsubscribed, bell }

            /// It is done whatever else the answer says.
            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                unsubscribed = try? c.decodeIfPresent([String].self, forKey: .unsubscribed)
                bell = try? c.decodeIfPresent(BellLevel.self, forKey: .bell)
            }
        }
        let result: Result?
    }

    private static let viewer = "me"

    func unsubscribe(channelID: String) async throws -> EndedSubscription {
        guard SafeInput.isSafePathSegment(channelID) else { throw CoreError.notFound }
        let data = try await transport.send(
            method: "DELETE", path: "api/channels/\(channelID)/subscriptions", query: [.init(name: "scope", value: "all")],
            bearerToken: token())
        let answer = try? JSONDecoder().decode(Unsubscribed.self, from: data).result
        let subscribers = answer?.unsubscribed ?? []
        let channels = subscribers.filter { $0 != Self.viewer }
        return EndedSubscription(
            channelID: channelID, channels: channels, asViewer: channels.isEmpty || subscribers.contains(Self.viewer),
            bell: answer?.bell ?? .highlights)
    }

    private struct BellBody: Encodable { let bell: BellLevel }

    func resubscribe(_ ended: EndedSubscription) async throws {
        let id = ended.channelID
        guard SafeInput.isSafePathSegment(id) else { throw CoreError.notFound }
        let token = try await token()
        let subscribers: [String?] = (ended.asViewer ? [nil] : []) + ended.channels
        for channel in subscribers {
            _ = try await transport.send(
                method: "POST", path: "api/channels/\(id)/subscriptions", bearerToken: token, actingChannelID: channel)
        }
        guard ended.bell != .highlights else { return }
        // Subscribed again is what was asked for; without its bell the channel still notifies as a new subscription does.
        _ = try? await transport.send(
            method: "PUT", path: "api/notifications/channels/\(id)/bell", body: JSONEncoder().encode(BellBody(bell: ended.bell)),
            bearerToken: token)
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
