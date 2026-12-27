import Foundation

/// One person on a channel's team (`GET /api/channels/:id/members`): the owner first, then the members.
public struct TeamMember: Identifiable, Hashable, Sendable, Decodable {
    public var userID: String
    public var role: StudioChannel.Role
    public var displayName: String?
    public var avatarURL: URL?
    public var isYou: Bool
    public var id: String { userID }

    enum CodingKeys: String, CodingKey {
        case role, displayName, isYou
        case userID = "userId"
        case avatarURL = "avatarUrl"
    }

    public init(
        userID: String, role: StudioChannel.Role, displayName: String? = nil, avatarURL: URL? = nil, isYou: Bool = false
    ) {
        self.userID = userID
        self.role = role
        self.displayName = displayName
        self.avatarURL = avatarURL
        self.isYou = isYou
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userID = try c.decode(String.self, forKey: .userID)
        role = try c.decode(StudioChannel.Role.self, forKey: .role)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        avatarURL = try? c.decodeIfPresent(URL.self, forKey: .avatarURL)
        isYou = try c.decodeIfPresent(Bool.self, forKey: .isYou) ?? false
    }
}

/// An invitation nobody has answered yet. An email invitation carries only the address the inviter typed.
public struct TeamInvite: Identifiable, Hashable, Sendable, Decodable {
    public var id: String
    public var role: StudioChannel.Role
    public var inviteeName: String?
    public var inviteeEmail: String?
    public var expiresAt: Date

    public init(
        id: String, role: StudioChannel.Role, inviteeName: String? = nil, inviteeEmail: String? = nil, expiresAt: Date
    ) {
        self.id = id
        self.role = role
        self.inviteeName = inviteeName
        self.inviteeEmail = inviteeEmail
        self.expiresAt = expiresAt
    }
}

/// The team, its open invitations and how many people it may hold (`studio.teamSeats`, at most 50).
public struct ChannelTeam: Hashable, Sendable, Decodable {
    public var members: [TeamMember]
    public var invites: [TeamInvite]
    public var maxMembers: Int

    public init(members: [TeamMember], invites: [TeamInvite] = [], maxMembers: Int = 50) {
        self.members = members
        self.invites = invites
        self.maxMembers = maxMembers
    }
}

/// One row of the team's activity log. It never carries an email address.
public struct TeamActivity: Identifiable, Hashable, Sendable, Decodable {
    /// How an agent made the change; absent for a person's own action.
    public struct Via: Hashable, Sendable, Decodable {
        public var clientId: String?
        public var clientName: String?
        public var agentName: String?
        public var agentReported: Bool?

        public init(
            clientId: String? = nil, clientName: String? = nil, agentName: String? = nil, agentReported: Bool? = nil
        ) {
            self.clientId = clientId
            self.clientName = clientName
            self.agentName = agentName
            self.agentReported = agentReported
        }
    }

    /// What stands for a person whose account was erased.
    public static let deletedUser = "deleted-user"

    public var id: String
    public var action: String
    public var actorID: String?
    public var actorName: String?
    public var targetUserID: String?
    public var targetName: String?
    public var oldRole: StudioChannel.Role?
    public var newRole: StudioChannel.Role?
    public var createdAt: Date
    public var via: Via?

    enum CodingKeys: String, CodingKey {
        case id, action, actorName, targetName, oldRole, newRole, createdAt, via
        case actorID = "actorId"
        case targetUserID = "targetUserId"
    }

    public init(
        id: String, action: String, actorID: String? = nil, actorName: String? = nil, targetUserID: String? = nil,
        targetName: String? = nil, oldRole: StudioChannel.Role? = nil, newRole: StudioChannel.Role? = nil,
        createdAt: Date, via: Via? = nil
    ) {
        self.id = id
        self.action = action
        self.actorID = actorID
        self.actorName = actorName
        self.targetUserID = targetUserID
        self.targetName = targetName
        self.oldRole = oldRole
        self.newRole = newRole
        self.createdAt = createdAt
        self.via = via
    }
}

public struct TeamActivityPage: Hashable, Sendable, Decodable {
    public var entries: [TeamActivity]
    public var nextCursor: String?

    public init(entries: [TeamActivity], nextCursor: String? = nil) {
        self.entries = entries
        self.nextCursor = nextCursor
    }
}

/// A channel that invited the signed-in person (`GET /api/channel-invites`).
public struct MyChannelInvite: Identifiable, Hashable, Sendable, Decodable {
    public struct Channel: Hashable, Sendable, Decodable {
        public var id: String
        public var name: String
        public var nameLocalized: LocalizedText?
        public var handle: String?
        public var avatarUrl: URL?

        public init(id: String, name: String, nameLocalized: LocalizedText? = nil, handle: String? = nil, avatarUrl: URL? = nil) {
            self.id = id
            self.name = name
            self.nameLocalized = nameLocalized
            self.handle = handle
            self.avatarUrl = avatarUrl
        }

        public func displayName(_ language: AppLanguage) -> String {
            nameLocalized?.value(for: language, fallback: name) ?? name
        }
    }

    public struct Inviter: Hashable, Sendable, Decodable {
        public var userId: String
        public var displayName: String?

        public init(userId: String, displayName: String? = nil) {
            self.userId = userId
            self.displayName = displayName
        }
    }

    public var id: String
    public var role: StudioChannel.Role
    public var channel: Channel
    public var invitedBy: Inviter
    public var expiresAt: Date

    public init(id: String, role: StudioChannel.Role, channel: Channel, invitedBy: Inviter, expiresAt: Date) {
        self.id = id
        self.role = role
        self.channel = channel
        self.invitedBy = invitedBy
        self.expiresAt = expiresAt
    }
}

/// Someone to invite, found through their public channel.
public struct TeamPerson: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var handle: String
    public var avatarURL: URL?

    public init(id: String, name: String, handle: String, avatarURL: URL? = nil) {
        self.id = id
        self.name = name
        self.handle = handle
        self.avatarURL = avatarURL
    }
}

/// Who an invitation goes to, read the way the web reads the field: an address when it holds an @ that is not its first
/// character, otherwise a handle.
public enum TeamInvitee: Equatable, Sendable {
    case email(String)
    case handle(String)

    public init(_ typed: String) {
        let value = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.hasPrefix("@"), value.contains("@") {
            self = .email(value)
        } else {
            self = .handle(String(value.drop { $0 == "@" }))
        }
    }

    public var isEmpty: Bool {
        switch self {
        case .email(let value), .handle(let value): value.isEmpty
        }
    }
}

extension StudioChannel {
    /// The roles that can be given, in the web's order. Ownership only moves by a super admin's transfer.
    public static let memberRoles: [Role] = [.admin, .editor, .moderator]

    /// Whether the signed-in person may give, change or remove `target` here (shared-types `canManageRole`): the owner
    /// manages everyone, a channel admin manages editors and moderators only.
    public func canManage(_ target: Role) -> Bool {
        switch target {
        case .owner: false
        case .admin: can("members.manage_admins")
        case .editor, .moderator: can("members.manage")
        }
    }

    public var grantableRoles: [Role] { Self.memberRoles.filter(canManage) }
}

extension Refusal {
    /// The team API's refusals (channelMembers.ts, channelInvites.ts). The apps have the web's words for the first eleven;
    /// the rest read as "something went wrong" there too, but say that what is on screen is out of date.
    public static let teamCodes: Set<String> = [
        "person_not_found", "already_member", "cannot_invite_owner", "member_limit", "forbidden", "already_invited",
        "pending_limit", "rate_limited", "shared_limit", "invite_not_found", "invalid_email",
        "member_not_found", "channel_not_found", "cannot_remove_owner", "invalid_role", "unavailable",
    ]
}

/// A channel's team and the signed-in person's own invitations. The server checks every call again.
public protocol ChannelTeamServicing: Sendable {
    func team(channelID: String, accountID: String?) async throws -> ChannelTeam
    /// Public channels matching a name or handle, to pick who to invite.
    func people(matching query: String, accountID: String?) async throws -> [TeamPerson]
    func invite(_ invitee: TeamInvitee, role: StudioChannel.Role, channelID: String, accountID: String?) async throws
        -> ChannelTeam
    func cancelInvite(_ id: String, channelID: String, accountID: String?) async throws -> ChannelTeam
    func changeRole(
        of userID: String, to role: StudioChannel.Role, channelID: String, accountID: String?
    ) async throws -> ChannelTeam
    /// Removes a member; with the person's own id, leaves the channel.
    func removeMember(_ userID: String, channelID: String, accountID: String?) async throws
    func teamActivity(channelID: String, cursor: String?, accountID: String?) async throws -> TeamActivityPage
    func myInvites(accountID: String?) async throws -> [MyChannelInvite]
    /// The role the person now has.
    func acceptInvite(_ id: String, accountID: String?) async throws -> StudioChannel.Role
    func declineInvite(_ id: String, accountID: String?) async throws
}

extension NativeStudioService: ChannelTeamServicing {
    private struct InviteBody: Encodable {
        var handle: String?
        var email: String?
        let role: String
    }
    private struct RoleBody: Encodable { let role: String }
    private struct Invites: Decodable { let invites: [MyChannelInvite] }
    private struct Accepted: Decodable { let role: StudioChannel.Role }
    private struct Suggestion: Decodable {
        let id: String?
        let text: String?
        let handle: String?
        let thumbnailUrl: String?
    }

    private func path(_ channelID: String, _ rest: String...) throws -> String {
        try "/api/channels/" + ([channelID] + rest).map(Self.checkedSegment).joined(separator: "/")
    }

    private func call<T: Decodable>(
        _ method: StudioHTTPClient.Method, _ path: String, query: [URLQueryItem] = [], body: (any Encodable)? = nil,
        accountID: String?, as type: T.Type
    ) async throws -> T {
        try await client.send(
            method, path, query: query, body: body, accountID: accountID, refusals: Refusal.teamCodes,
            as: DataEnvelope<T>.self
        ).data
    }

    public func team(channelID: String, accountID: String?) async throws -> ChannelTeam {
        try await call(.get, path(channelID, "members"), accountID: accountID, as: ChannelTeam.self)
    }

    public func people(matching query: String, accountID: String?) async throws -> [TeamPerson] {
        let items = [("q", String(query.prefix(100))), ("limit", "6"), ("types", "channel")]
        let data = try await client.sendRaw(
            .get, "/api/search/suggestions", query: items.map { URLQueryItem(name: $0.0, value: $0.1) }, accountID: accountID)
        // A bare array, or one under `data`.
        let found =
            (try? StudioHTTPClient.decoder.decode([Suggestion].self, from: data))
            ?? (try? StudioHTTPClient.decoder.decode(DataEnvelope<[Suggestion]>.self, from: data))?.data
        if found == nil { UnreadableAnswers.note([Suggestion].self, CoreError.decoding) }
        return (found ?? []).compactMap { item in
            guard let handle = item.handle, !handle.isEmpty else { return nil }
            return TeamPerson(
                id: item.id ?? handle, name: item.text ?? handle, handle: handle,
                avatarURL: item.thumbnailUrl.flatMap(URL.init(string:)))
        }
    }

    public func invite(
        _ invitee: TeamInvitee, role: StudioChannel.Role, channelID: String, accountID: String?
    ) async throws -> ChannelTeam {
        let body =
            switch invitee {
            case .email(let email): InviteBody(email: email, role: role.rawValue)
            case .handle(let handle): InviteBody(handle: handle, role: role.rawValue)
            }
        return try await call(.post, path(channelID, "invites"), body: body, accountID: accountID, as: ChannelTeam.self)
    }

    public func cancelInvite(_ id: String, channelID: String, accountID: String?) async throws -> ChannelTeam {
        try await call(.delete, path(channelID, "invites", id), accountID: accountID, as: ChannelTeam.self)
    }

    public func changeRole(
        of userID: String, to role: StudioChannel.Role, channelID: String, accountID: String?
    ) async throws -> ChannelTeam {
        try await call(
            .put, path(channelID, "members", userID), body: RoleBody(role: role.rawValue), accountID: accountID,
            as: ChannelTeam.self)
    }

    public func removeMember(_ userID: String, channelID: String, accountID: String?) async throws {
        try await client.sendRaw(
            .delete, path(channelID, "members", userID), accountID: accountID, refusals: Refusal.teamCodes)
    }

    public func teamActivity(channelID: String, cursor: String?, accountID: String?) async throws -> TeamActivityPage {
        let query = cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? []
        return try await call(.get, path(channelID, "audit"), query: query, accountID: accountID, as: TeamActivityPage.self)
    }

    public func myInvites(accountID: String?) async throws -> [MyChannelInvite] {
        try await call(.get, "/api/channel-invites", accountID: accountID, as: Invites.self).invites
    }

    public func acceptInvite(_ id: String, accountID: String?) async throws -> StudioChannel.Role {
        let id = try Self.checkedSegment(id)
        return try await call(.post, "/api/channel-invites/\(id)/accept", accountID: accountID, as: Accepted.self).role
    }

    public func declineInvite(_ id: String, accountID: String?) async throws {
        let id = try Self.checkedSegment(id)
        try await client.sendRaw(
            .post, "/api/channel-invites/\(id)/decline", accountID: accountID, refusals: Refusal.teamCodes)
    }
}

extension UnavailableStudioRoutes: ChannelTeamServicing {
    func team(channelID: String, accountID: String?) async throws -> ChannelTeam { throw CoreError.notFound }
    func people(matching query: String, accountID: String?) async throws -> [TeamPerson] { throw CoreError.notFound }
    func invite(
        _ invitee: TeamInvitee, role: StudioChannel.Role, channelID: String, accountID: String?
    ) async throws -> ChannelTeam { throw CoreError.notFound }
    func cancelInvite(_ id: String, channelID: String, accountID: String?) async throws -> ChannelTeam {
        throw CoreError.notFound
    }
    func changeRole(
        of userID: String, to role: StudioChannel.Role, channelID: String, accountID: String?
    ) async throws -> ChannelTeam { throw CoreError.notFound }
    func removeMember(_ userID: String, channelID: String, accountID: String?) async throws { throw CoreError.notFound }
    func teamActivity(channelID: String, cursor: String?, accountID: String?) async throws -> TeamActivityPage {
        throw CoreError.notFound
    }
    func myInvites(accountID: String?) async throws -> [MyChannelInvite] { throw CoreError.notFound }
    func acceptInvite(_ id: String, accountID: String?) async throws -> StudioChannel.Role { throw CoreError.notFound }
    func declineInvite(_ id: String, accountID: String?) async throws { throw CoreError.notFound }
}
