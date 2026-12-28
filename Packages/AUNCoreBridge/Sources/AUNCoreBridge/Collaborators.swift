import Foundation

/// A channel credited on another channel's video or recording, in the order that channel chose (shared-types
/// `VideoCollaborator`). The counts and the viewer's own subscription come with the item's own page only.
public struct VideoCollaborator: Identifiable, Hashable, Sendable, Decodable {
    public var id: String
    public var name: String
    public var nameLocalized: LocalizedText?
    public var handle: String?
    public var avatarURL: URL?
    public var isVerified: Bool
    public var subscriberCount: Int?
    /// Nil for a guest, in a list, or when the server could not read it.
    public var isSubscribed: Bool?

    enum CodingKeys: String, CodingKey {
        case id, name, nameLocalized, handle, isVerified, subscriberCount, isSubscribed
        case avatarURL = "avatarUrl"
    }

    public init(
        id: String, name: String, nameLocalized: LocalizedText? = nil, handle: String? = nil, avatarURL: URL? = nil,
        isVerified: Bool = false, subscriberCount: Int? = nil, isSubscribed: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.nameLocalized = nameLocalized
        self.handle = handle
        self.avatarURL = avatarURL
        self.isVerified = isVerified
        self.subscriberCount = subscriberCount
        self.isSubscribed = isSubscribed
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        nameLocalized = try? c.decodeIfPresent(LocalizedText.self, forKey: .nameLocalized)
        handle = try? c.decodeIfPresent(String.self, forKey: .handle)
        avatarURL = try? c.decodeIfPresent(URL.self, forKey: .avatarURL)
        isVerified = (try? c.decodeIfPresent(Bool.self, forKey: .isVerified)) ?? false
        subscriberCount = try? c.decodeIfPresent(Int.self, forKey: .subscriberCount)
        isSubscribed = try? c.decodeIfPresent(Bool.self, forKey: .isSubscribed)
    }

    public func displayName(_ language: AppLanguage) -> String { nameLocalized?.value(for: language, fallback: name) ?? name }
}

/// The `collaborators` of an answer. The server leaves the field out when nobody is credited, when the feature is off and
/// when it can't read them; anything else that isn't a list reads the same way, and never fails the video it came with.
public struct VideoCredits: Hashable, Sendable, Decodable {
    public var channels: [VideoCollaborator]

    public init(_ channels: [VideoCollaborator]) { self.channels = channels }

    public init(from decoder: any Decoder) {
        let rows: [Lenient<VideoCollaborator>]
        do {
            rows = try decoder.singleValueContainer().decode([Lenient<VideoCollaborator>].self)
        } catch {
            UnreadableAnswers.note(Self.self, error)
            rows = []
        }
        var seen = Set<String>()
        channels = rows.compactMap(\.value).filter { seen.insert($0.id).inserted }
    }
}

/// What carries a credit: a video (Shorts and premieres too) or a live stream's recording.
public enum CreditedItem: Hashable, Sendable {
    case video(String)
    case stream(String)
}

/// What a comment's author is to the video it is under: its own channel, or one credited on it. A role this version does
/// not know shows no badge.
public enum CommentAuthorRole: String, Hashable, Sendable {
    case creator, collaborator
}

/// A service that knows no such setting.
extension NotificationsServicing {
    public func collaborationNotices() async throws -> Bool? { nil }
    public func setCollaborationNotices(_ on: Bool) async throws -> Bool? { nil }
}
