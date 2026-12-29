import Foundation

/// Channel collaborations on a video (api-videos `collaborations.ts`): a channel names others on its video or recording,
/// each one is invited and appears once it accepts. It gives nobody a role on the video.
public enum CollaborationState: String, Sendable, Decodable, CaseIterable {
    case waiting, accepted, declined, cancelled, expired, removed, withdrawn

    /// Takes a place on the video; every other state is final.
    public var isOpen: Bool { self == .waiting || self == .accepted }
}

/// A channel as the collaboration routes name it. The name is empty when the channel is gone or hidden.
public struct CollaborationChannel: Identifiable, Hashable, Sendable, Codable {
    public var id: String
    public var name: String
    public var nameLocalized: LocalizedText?
    public var handle: String?
    public var avatarURL: URL?

    enum CodingKeys: String, CodingKey {
        case id, name, nameLocalized, handle
        case avatarURL = "avatarUrl"
    }

    public init(id: String, name: String, nameLocalized: LocalizedText? = nil, handle: String? = nil, avatarURL: URL? = nil) {
        self.id = id
        self.name = name
        self.nameLocalized = nameLocalized
        self.handle = handle
        self.avatarURL = avatarURL
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        nameLocalized = try? c.decodeIfPresent(LocalizedText.self, forKey: .nameLocalized)
        handle = try? c.decodeIfPresent(String.self, forKey: .handle)
        avatarURL = try? c.decodeIfPresent(URL.self, forKey: .avatarURL)
    }

    public func displayName(_ language: AppLanguage) -> String { nameLocalized?.value(for: language, fallback: name) ?? name }
}

/// The channels named on one video, as its own channel edits them.
public struct CollaboratorList: Hashable, Sendable, Decodable {
    public struct Entry: Identifiable, Hashable, Sendable, Decodable {
        public var id: String
        public var channel: CollaborationChannel
        public var state: CollaborationState
        /// The channel's owner and admins may see this video's analytics.
        public var analytics: Bool
        public var expiresAt: Date?
        /// Waiting only: opens the invitation for the invited channel's team, and for nobody else.
        public var link: URL?

        public init(
            id: String, channel: CollaborationChannel, state: CollaborationState, analytics: Bool = false,
            expiresAt: Date? = nil, link: URL? = nil
        ) {
            self.id = id
            self.channel = channel
            self.state = state
            self.analytics = analytics
            self.expiresAt = expiresAt
            self.link = link
        }
    }
    public struct Refused: Hashable, Sendable, Decodable {
        public var channelId: String
        public init(channelId: String) { self.channelId = channelId }
    }

    /// Goes back with the next save, which is refused when somebody saved another list meanwhile.
    public var revision: String
    /// Open ones a video can have.
    public var limit: Int
    /// The open ones in the owner's order, then the last closed one of other channels.
    public var collaborators: [Entry]
    /// The channels a save could not invite; the rest was saved.
    public var refused: [Refused]?

    public init(revision: String, limit: Int = 10, collaborators: [Entry] = [], refused: [Refused]? = nil) {
        self.revision = revision
        self.limit = limit
        self.collaborators = collaborators
        self.refused = refused
    }
}

/// One channel of a save. `analytics` left out keeps what is saved (off for a new one).
public struct CollaboratorChange: Hashable, Sendable, Encodable {
    public var channelId: String
    public var analytics: Bool?

    public init(channelId: String, analytics: Bool? = nil) {
        self.channelId = channelId
        self.analytics = analytics
    }
}

/// A channel picked on the upload form, invited once the video exists.
public struct UploadCollaborator: Hashable, Sendable, Codable {
    public var channel: CollaborationChannel
    public var analytics: Bool

    public init(channel: CollaborationChannel, analytics: Bool = false) {
        self.channel = channel
        self.analytics = analytics
    }
}

/// An invitation or a joined video, as the invited channel's team sees it.
public struct Collaboration: Identifiable, Hashable, Sendable, Decodable {
    public struct Item: Hashable, Sendable, Decodable {
        public enum Kind: String, Sendable, Decodable { case video, stream }
        public var kind: Kind
        public var id: String
        public var title: String
        public var titleLocalized: LocalizedText?
        public var thumbnailUrl: URL?
        public var visibility: String?
        public var isShort: Bool?
        public var scheduledFor: Date?
        /// Seconds. A server that leaves it out says it with the preview.
        public var duration: Double?

        public init(
            kind: Kind = .video, id: String, title: String, titleLocalized: LocalizedText? = nil, thumbnailUrl: URL? = nil,
            visibility: String? = "public", isShort: Bool? = false, scheduledFor: Date? = nil, duration: Double? = nil
        ) {
            self.kind = kind
            self.id = id
            self.title = title
            self.titleLocalized = titleLocalized
            self.thumbnailUrl = thumbnailUrl
            self.visibility = visibility
            self.isShort = isShort
            self.scheduledFor = scheduledFor
            self.duration = duration
        }

        public func displayTitle(_ language: AppLanguage) -> String {
            titleLocalized?.value(for: language, fallback: title) ?? title
        }
    }

    public var id: String
    public var state: CollaborationState
    /// The invited channel.
    public var channel: CollaborationChannel
    public var ownerChannel: CollaborationChannel
    /// Missing when the video can't be shown to this channel: closed, gone, held by review, or the channel is hidden.
    public var item: Item?
    /// The video's channel shares its analytics.
    public var analytics: Bool
    /// The person's role on the invited channel may accept, decline and leave.
    public var canAnswer: Bool
    public var expiresAt: Date?

    public init(
        id: String, state: CollaborationState, channel: CollaborationChannel, ownerChannel: CollaborationChannel,
        item: Item?, analytics: Bool = false, canAnswer: Bool = true, expiresAt: Date? = nil
    ) {
        self.id = id
        self.state = state
        self.channel = channel
        self.ownerChannel = ownerChannel
        self.item = item
        self.analytics = analytics
        self.canAnswer = canAnswer
        self.expiresAt = expiresAt
    }

    /// This person may open the video's analytics now. A recording has none.
    public var opensAnalytics: Bool { state == .accepted && analytics && canAnswer && item?.kind == .video }
}

public enum CollaborationView: String, Sendable, CaseIterable { case invitations, joined }

public struct CollaborationPage: Sendable, Decodable {
    public var items: [Collaboration]
    public var cursor: String?
    /// Invitations waiting for an answer, for the badge.
    public var waiting: Int

    public init(items: [Collaboration], cursor: String? = nil, waiting: Int) {
        self.items = items
        self.cursor = cursor
        self.waiting = waiting
    }
}

/// What plays before an invitation is answered. No `playUrl`: the video isn't ready to watch yet.
public struct CollaborationPreview: Hashable, Sendable, Decodable {
    public struct Caption: Hashable, Sendable, Decodable {
        public var language: String
        public var label: String
        public var labelLocalized: LocalizedText?
        public var isDefault: Bool
        /// A path on the API, read with the person's own token.
        public var url: String

        public init(language: String, label: String, labelLocalized: LocalizedText? = nil, isDefault: Bool = false, url: String) {
            self.language = language
            self.label = label
            self.labelLocalized = labelLocalized
            self.isDefault = isDefault
            self.url = url
        }
    }
    public var id: String
    public var playUrl: URL?
    public var thumbnailUrl: URL?
    public var duration: Double?
    public var captions: [Caption]

    public init(id: String, playUrl: URL?, thumbnailUrl: URL? = nil, duration: Double? = nil, captions: [Caption] = []) {
        self.id = id
        self.playUrl = playUrl
        self.thumbnailUrl = thumbnailUrl
        self.duration = duration
        self.captions = captions
    }
}

public enum CollaborationAudience: String, Sendable, Codable, CaseIterable { case anyone, subscribed, nobody }

public struct CollaborationSettings: Hashable, Sendable, Decodable {
    public var showInTabs: Bool
    public var whoCanInvite: CollaborationAudience
    /// One page of the channels it takes no invitations from, the latest first.
    public var refusedChannels: [CollaborationChannel]
    public var refusedCursor: String?

    public init(
        showInTabs: Bool = true, whoCanInvite: CollaborationAudience = .anyone, refusedChannels: [CollaborationChannel] = [],
        refusedCursor: String? = nil
    ) {
        self.showInTabs = showInTabs
        self.whoCanInvite = whoCanInvite
        self.refusedChannels = refusedChannels
        self.refusedCursor = refusedCursor
    }
}

/// The parts of the settings that changed; what is nil stays as it is.
public struct CollaborationSettingsChange: Hashable, Sendable, Encodable {
    public var showInTabs: Bool?
    public var whoCanInvite: CollaborationAudience?
    public var allowChannels: [String]?

    public init(showInTabs: Bool? = nil, whoCanInvite: CollaborationAudience? = nil, allowChannels: [String]? = nil) {
        self.showInTabs = showInTabs
        self.whoCanInvite = whoCanInvite
        self.allowChannels = allowChannels
    }
}

public enum CollaborationAnswer: Hashable, Sendable {
    case accept
    /// `refuseChannel`: take no more invitations from the channel that sent it.
    case decline(refuseChannel: Bool)
    case withdraw
}

extension Refusal {
    public static let collaborationChangedElsewhere = "changed_elsewhere"
    public static let collaborationLimit = "collaborator_limit"
    public static let invitationClosed = "invitation_closed"
    /// The item can't be shown yet, so accepting has to wait; the invitation stays open.
    public static let collaborationNotReady: Set<String> = ["accept_after_live", "item_not_ready"]
    public static let collaborationCodes: Set<String> = collaborationNotReady.union([
        collaborationChangedElsewhere, collaborationLimit, invitationClosed, "own_channel", "duplicate_channel",
        "live_not_ended", "channel_moving", "rate_limited", "not_found", "forbidden", "service_unavailable",
    ])
}

/// Collaborations for Studio. The server checks every call again.
public protocol CollaborationsServicing: Sendable {
    func collaborators(of item: CreditedItem, accountID: String?) async throws -> CollaboratorList
    /// The whole list in order: new channels are invited, missing ones removed.
    func saveCollaborators(
        _ channels: [CollaboratorChange], revision: String, of item: CreditedItem, accountID: String?
    ) async throws -> CollaboratorList
    /// Public channels by name or handle.
    func channelsToInvite(matching query: String, accountID: String?) async throws -> [CollaborationChannel]

    func collaborations(
        _ view: CollaborationView, channelID: String, cursor: String?, accountID: String?
    ) async throws -> CollaborationPage
    func collaboration(id: String, accountID: String?) async throws -> Collaboration
    func answerCollaboration(_ id: String, _ answer: CollaborationAnswer, accountID: String?) async throws -> Collaboration
    func collaborationPreview(id: String, accountID: String?) async throws -> CollaborationPreview
    /// A joined video's numbers, while its channel shares them.
    func collaborationAnalytics(id: String, period: DateInterval, accountID: String?) async throws -> SharedVideoAnalytics
    /// WebVTT.
    func collaborationCaption(_ caption: CollaborationPreview.Caption, accountID: String?) async throws -> String

    func collaborationSettings(channelID: String, refusedCursor: String?, accountID: String?) async throws
        -> CollaborationSettings
    func saveCollaborationSettings(
        _ change: CollaborationSettingsChange, channelID: String, accountID: String?
    ) async throws -> CollaborationSettings
}

extension NativeStudioService: CollaborationsServicing {
    private struct SaveBody: Encodable {
        let revision: String
        let collaborators: [CollaboratorChange]
    }
    private struct DeclineBody: Encodable { let refuseChannel: Bool }
    private struct Found: Decodable {
        let id: String?
        let text: String?
        let titleLocalized: LocalizedText?
        let handle: String?
        let thumbnailUrl: String?
    }

    private func collaborate<T: Decodable>(
        _ method: StudioHTTPClient.Method, _ path: String, query: [URLQueryItem] = [], body: (any Encodable)? = nil,
        accountID: String?, as type: T.Type
    ) async throws -> T {
        try await client.send(
            method, path, query: query, body: body, accountID: accountID, refusals: Refusal.collaborationCodes,
            as: DataEnvelope<T>.self
        ).data
    }

    private func path(_ item: CreditedItem) throws -> String {
        switch item {
        case .video(let id): "/api/videos/\(try Self.checkedSegment(id))/collaborators"
        case .stream(let id): "/api/live-streams/\(try Self.checkedSegment(id))/collaborators"
        }
    }

    public func collaborators(of item: CreditedItem, accountID: String?) async throws -> CollaboratorList {
        try await collaborate(.get, path(item), accountID: accountID, as: CollaboratorList.self)
    }

    public func saveCollaborators(
        _ channels: [CollaboratorChange], revision: String, of item: CreditedItem, accountID: String?
    ) async throws -> CollaboratorList {
        try await collaborate(
            .put, path(item), body: SaveBody(revision: revision, collaborators: channels), accountID: accountID,
            as: CollaboratorList.self)
    }

    public func channelsToInvite(matching query: String, accountID: String?) async throws -> [CollaborationChannel] {
        let items = [("q", String(query.prefix(100))), ("limit", "6"), ("types", "channel")]
        let data = try await client.sendRaw(
            .get, "/api/search/suggestions", query: items.map { URLQueryItem(name: $0.0, value: $0.1) }, accountID: accountID)
        // A bare array, or one under `data`.
        let found: [Found]
        if let rows = try? StudioHTTPClient.decoder.decode([Found].self, from: data) {
            found = rows
        } else {
            do {
                found = try StudioHTTPClient.decoder.decode(DataEnvelope<[Found]>.self, from: data).data
            } catch {
                UnreadableAnswers.note([Found].self, error)
                throw CoreError.decoding
            }
        }
        return found.compactMap { item in
            guard let id = item.id, let name = item.text ?? item.handle else { return nil }
            return CollaborationChannel(
                id: id, name: name, nameLocalized: item.titleLocalized, handle: item.handle,
                avatarURL: item.thumbnailUrl.flatMap(URL.init(string:)))
        }
    }

    public func collaborations(
        _ view: CollaborationView, channelID: String, cursor: String?, accountID: String?
    ) async throws -> CollaborationPage {
        var query = [URLQueryItem(name: "view", value: view.rawValue)]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await collaborate(
            .get, "/api/channels/\(try Self.checkedSegment(channelID))/collaborations", query: query, accountID: accountID,
            as: CollaborationPage.self)
    }

    public func collaboration(id: String, accountID: String?) async throws -> Collaboration {
        try await collaborate(
            .get, "/api/collaborations/\(try Self.checkedSegment(id))", accountID: accountID, as: Collaboration.self)
    }

    public func answerCollaboration(
        _ id: String, _ answer: CollaborationAnswer, accountID: String?
    ) async throws -> Collaboration {
        let base = "/api/collaborations/\(try Self.checkedSegment(id))"
        let (route, body): (String, DeclineBody?) =
            switch answer {
            case .accept: ("/accept", nil)
            case .decline(let refuse): ("/decline", DeclineBody(refuseChannel: refuse))
            case .withdraw: ("/withdraw", nil)
            }
        return try await collaborate(.post, base + route, body: body, accountID: accountID, as: Collaboration.self)
    }

    public func collaborationPreview(id: String, accountID: String?) async throws -> CollaborationPreview {
        try await collaborate(
            .get, "/api/collaborations/\(try Self.checkedSegment(id))/preview", accountID: accountID,
            as: CollaborationPreview.self)
    }

    public func collaborationAnalytics(
        id: String, period: DateInterval, accountID: String?
    ) async throws -> SharedVideoAnalytics {
        try await collaborate(
            .get, "/api/collaborations/\(try Self.checkedSegment(id))/analytics", query: range(period), accountID: accountID,
            as: SharedVideoAnalytics.self)
    }

    public func collaborationCaption(_ caption: CollaborationPreview.Caption, accountID: String?) async throws -> String {
        let data = try await client.sendRaw(
            .get, caption.url, accountID: accountID, refusals: Refusal.collaborationCodes)
        guard let text = String(data: data, encoding: .utf8) else { throw CoreError.decoding }
        return text
    }

    public func collaborationSettings(
        channelID: String, refusedCursor: String?, accountID: String?
    ) async throws -> CollaborationSettings {
        try await collaborate(
            .get, "/api/channels/\(try Self.checkedSegment(channelID))/collaboration-settings",
            query: refusedCursor.map { [URLQueryItem(name: "refusedCursor", value: $0)] } ?? [], accountID: accountID,
            as: CollaborationSettings.self)
    }

    public func saveCollaborationSettings(
        _ change: CollaborationSettingsChange, channelID: String, accountID: String?
    ) async throws -> CollaborationSettings {
        try await collaborate(
            .put, "/api/channels/\(try Self.checkedSegment(channelID))/collaboration-settings", body: change,
            accountID: accountID, as: CollaborationSettings.self)
    }
}

/// For Studio test stubs without these routes: the feature is off.
struct UnavailableCollaborations: CollaborationsServicing {
    func collaborators(of item: CreditedItem, accountID: String?) async throws -> CollaboratorList { throw CoreError.featureOff }
    func saveCollaborators(
        _ channels: [CollaboratorChange], revision: String, of item: CreditedItem, accountID: String?
    ) async throws -> CollaboratorList { throw CoreError.featureOff }
    func channelsToInvite(matching query: String, accountID: String?) async throws -> [CollaborationChannel] {
        throw CoreError.featureOff
    }
    func collaborations(
        _ view: CollaborationView, channelID: String, cursor: String?, accountID: String?
    ) async throws -> CollaborationPage { throw CoreError.featureOff }
    func collaboration(id: String, accountID: String?) async throws -> Collaboration { throw CoreError.featureOff }
    func answerCollaboration(
        _ id: String, _ answer: CollaborationAnswer, accountID: String?
    ) async throws -> Collaboration { throw CoreError.featureOff }
    func collaborationPreview(id: String, accountID: String?) async throws -> CollaborationPreview { throw CoreError.featureOff }
    func collaborationAnalytics(
        id: String, period: DateInterval, accountID: String?
    ) async throws -> SharedVideoAnalytics { throw CoreError.featureOff }
    func collaborationCaption(_ caption: CollaborationPreview.Caption, accountID: String?) async throws -> String {
        throw CoreError.featureOff
    }
    func collaborationSettings(
        channelID: String, refusedCursor: String?, accountID: String?
    ) async throws -> CollaborationSettings { throw CoreError.featureOff }
    func saveCollaborationSettings(
        _ change: CollaborationSettingsChange, channelID: String, accountID: String?
    ) async throws -> CollaborationSettings { throw CoreError.featureOff }
}
