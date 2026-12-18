import Foundation

/// The signed-in viewer's like of a video. Dislikes were removed from the product (2026-11-11).
public struct VideoEngagement: Hashable, Sendable {
    public var isLiked: Bool
    public var likesCount: Int

    public init(isLiked: Bool = false, likesCount: Int = 0) {
        self.isLiked = isLiked
        self.likesCount = likesCount
    }
}

/// A channel's subscription for the signed-in viewer (`GET /api/channels/:id/subscriptions/status`).
public struct SubscriptionState: Hashable, Sendable, Decodable {
    public var channelID: String
    public var isSubscribed: Bool
    public var subscriberCount: Int

    enum CodingKeys: String, CodingKey {
        case channelID = "channelId"
        case isSubscribed, subscriberCount
    }

    public init(channelID: String, isSubscribed: Bool, subscriberCount: Int) {
        self.channelID = channelID
        self.isSubscribed = isSubscribed
        self.subscriberCount = subscriberCount
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        channelID = try c.decodeIfPresent(String.self, forKey: .channelID) ?? ""
        isSubscribed = try c.decodeIfPresent(Bool.self, forKey: .isSubscribed) ?? false
        subscriberCount = try c.decodeIfPresent(Int.self, forKey: .subscriberCount) ?? 0
    }
}

/// Which uploads of a subscribed channel notify (the web's bell menu). `highlights` is the default.
public enum BellLevel: String, CaseIterable, Codable, Hashable, Sendable { case all, highlights, none }

/// What can be reported (`POST /api/moderation/reports`).
public enum ReportTarget: String, Codable, Hashable, Sendable {
    case video, comment, channel, livestream, post
    case liveChat = "live_chat"
}

/// Why, in the web's list and order.
public enum ReportReason: String, CaseIterable, Codable, Hashable, Sendable {
    case childSafety = "child_safety"
    case inappropriate, spam, harassment, copyright, misinformation, other
}

/// Likes, subscriptions, notification bells and reports. Every write needs a signed-in viewer.
public protocol EngagementServicing: Sendable {
    /// The channel's public card: name, avatar and subscriber count. Guests may read it.
    func channel(id: String) async throws -> ChannelSummary
    /// The like count, and whether the viewer likes it (false for a guest).
    func engagement(videoID: String) async throws -> VideoEngagement
    func setLiked(_ liked: Bool, videoID: String) async throws
    func subscription(channelID: String) async throws -> SubscriptionState
    func setSubscribed(_ subscribed: Bool, channelID: String) async throws -> SubscriptionState
    /// nil while not subscribed.
    func bell(channelID: String) async throws -> BellLevel?
    func setBell(_ level: BellLevel, channelID: String) async throws
    func report(_ target: ReportTarget, id: String, reason: ReportReason, details: String?) async throws
}

public struct NativeEngagementService: EngagementServicing {
    private let http: ViewerHTTP

    public init(baseURL: URL, auth: any AuthSessionProviding, session: URLSession = .shared) {
        http = ViewerHTTP(baseURL: baseURL, auth: auth, session: session)
    }

    private struct VideoLikes: Decodable {
        struct Like: Decodable {
            var userId: String?
            var channelId: String?
        }
        var likes: [Like]?
        var likesCount: Int?
    }

    private static func segment(_ id: String) throws -> String {
        guard SafeInput.isSafePathSegment(id) else { throw CoreError.notFound }
        return id
    }

    public func channel(id: String) async throws -> ChannelSummary {
        let body: Wrapped<ChannelSummary> = try await http.get("/api/channels/\(try Self.segment(id))")
        return body.value
    }

    /// Liked when one of the video's likes is the viewer's own.
    public func engagement(videoID: String) async throws -> VideoEngagement {
        let id = try Self.segment(videoID)
        let body: Wrapped<VideoLikes> = try await http.get("/api/videos/\(id)")
        let credentials = try await http.credentials()
        let me: String?
        if credentials.token == nil {
            me = nil
        } else if let channel = credentials.channelID {
            me = channel
        } else {
            me = try? await http.auth.currentUserID()
        }
        let likes = body.value.likes ?? []
        let liked = me.map { user in likes.contains { ($0.channelId?.isEmpty == false ? $0.channelId : $0.userId) == user } }
        return VideoEngagement(isLiked: liked ?? false, likesCount: body.value.likesCount ?? likes.count)
    }

    public func setLiked(_ liked: Bool, videoID: String) async throws {
        try await http.perform(liked ? "POST" : "DELETE", "/api/videos/\(try Self.segment(videoID))/likes")
    }

    public func subscription(channelID: String) async throws -> SubscriptionState {
        let body: Wrapped<SubscriptionState> = try await http.get(
            "/api/channels/\(try Self.segment(channelID))/subscriptions/status", signedIn: true)
        return body.value
    }

    public func setSubscribed(_ subscribed: Bool, channelID: String) async throws -> SubscriptionState {
        let body: Wrapped<SubscriptionState> = try await http.send(
            subscribed ? "POST" : "DELETE", "/api/channels/\(try Self.segment(channelID))/subscriptions")
        return body.value
    }

    private struct Bell: Decodable {
        var bell: BellLevel?
        var subscribed: Bool?
    }

    public func bell(channelID: String) async throws -> BellLevel? {
        let body: Wrapped<Bell> = try await http.get(
            "/api/notifications/channels/\(try Self.segment(channelID))/bell", signedIn: true)
        guard body.value.subscribed != false else { return nil }
        return body.value.bell ?? .highlights
    }

    private struct BellBody: Encodable { var bell: BellLevel }

    public func setBell(_ level: BellLevel, channelID: String) async throws {
        try await http.perform(
            "PUT", "/api/notifications/channels/\(try Self.segment(channelID))/bell", body: BellBody(bell: level))
    }

    private struct ReportBody: Encodable {
        var entityType: ReportTarget
        var entityId: String
        var reason: ReportReason
        var description: String?
    }

    /// A second report of the same thing (409) is `already_reported`, whatever the server's own words for it.
    public func report(_ target: ReportTarget, id: String, reason: ReportReason, details: String?) async throws {
        let text = details.map(ViewerText.trimmed).flatMap {
            $0.isEmpty ? nil : String($0.unicodeScalars.prefix(ViewerText.reportLimit))
        }
        do {
            try await http.perform(
                "POST", "/api/moderation/reports",
                body: ReportBody(entityType: target, entityId: id, reason: reason, description: text))
        } catch CoreError.conflict {
            throw CoreError.refused(Refusal(code: Refusal.alreadyReported))
        }
    }
}
