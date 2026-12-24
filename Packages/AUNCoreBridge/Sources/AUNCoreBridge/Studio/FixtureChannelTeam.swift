import Foundation

/// The fixture channels' teams and invitations, shared by every copy of one `FixtureStudioService`, following the rules
/// of api-videos (channelMembers.ts, channelInvites.ts). Nothing is sent anywhere.
actor FixtureTeamStore {
    /// What a UI test asks for: `-AUNFixtureChannelRole admin` changes the person's role on the main channel,
    /// `-AUNFixtureTeam empty|failing|forbidden` starts without anyone else or with a load that fails,
    /// `-AUNFixtureTeamRefusal <code>` refuses every change with that server code, and `-AUNFixtureInvitations YES` has
    /// two channels inviting the person.
    struct Setup: Sendable {
        enum Load: String, Sendable { case normal, empty, failing, forbidden }

        var role: StudioChannel.Role?
        var load: Load = .normal
        var refusal: String?
        var hasInvitations = false

        static func launch(_ defaults: UserDefaults = .standard) -> Setup {
            Setup(
                role: defaults.string(forKey: "AUNFixtureChannelRole").flatMap(StudioChannel.Role.init(rawValue:)),
                load: defaults.string(forKey: "AUNFixtureTeam").flatMap(Load.init(rawValue:)) ?? .normal,
                refusal: defaults.string(forKey: "AUNFixtureTeamRefusal"),
                hasInvitations: defaults.bool(forKey: "AUNFixtureInvitations"))
        }
    }

    static let me = "fixture-creator"
    private static let day: TimeInterval = 86_400

    private let setup: Setup
    private let arabic: Bool
    private var teams: [String: ChannelTeam] = [:]
    private var logs: [String: [TeamActivity]] = [:]
    private var invitations: [MyChannelInvite]
    private var joined: [StudioChannel] = []
    private var left: Set<String> = []
    private var serial = 0

    init(setup: Setup = .launch(), arabic: Bool = FixtureLibrary.prefersArabic(), now: Date = Date()) {
        self.setup = setup
        self.arabic = arabic
        invitations = setup.hasInvitations ? Self.invitations(arabic: arabic, now: now) : []
    }

    private func pick(_ en: String, _ ar: String) -> String { arabic ? ar : en }

    /// What each role may do (shared-types `channel-roles.ts`).
    static func capabilities(of role: StudioChannel.Role) -> [String] {
        let videos = [
            "channel.speak", "video.upload", "video.view_private", "video.edit", "video.delete", "video.schedule", "post.manage",
            "playlist.manage",
        ]
        let admin =
            videos + [
                "channel.view_private", "channel.edit", "channel.design", "comment.moderate", "live.manage", "live.moderate",
                "analytics.view", "members.view", "members.manage",
            ]
        return switch role {
        case .owner: admin + ["channel.handle", "channel.delete", "members.manage_admins"]
        case .admin: admin
        case .editor: videos
        case .moderator: ["channel.speak", "comment.moderate", "live.moderate"]
        }
    }

    /// The channels the person can work in, after what they accepted and left.
    func channels(_ all: [StudioChannel]) -> [StudioChannel] {
        (all + joined).filter { !left.contains($0.id) }.map { channel in
            guard let role = setup.role, channel.id == "fixture-channel" else { return channel }
            var changed = channel
            (changed.role, changed.capabilities) = (role, Self.capabilities(of: role))
            return changed
        }
    }

    func team(_ channelID: String, now: Date = Date()) throws -> ChannelTeam {
        switch setup.load {
        case .failing: throw CoreError.http(status: 500)
        case .forbidden: throw refused("forbidden")
        case .normal, .empty: return teams[channelID] ?? start(channelID, now: now)
        }
    }

    private func start(_ channelID: String, now: Date) -> ChannelTeam {
        let me = TeamMember(
            userID: Self.me, role: setup.role ?? .owner, displayName: pick("Yusuf Rahman", "يوسف رحمن"), isYou: true)
        var team = ChannelTeam(members: [me])
        if setup.load != .empty {
            if me.role != .owner {
                team.members.insert(
                    TeamMember(userID: "fixture-owner", role: .owner, displayName: pick("Amina Yusuf", "أمينة يوسف")), at: 0)
            }
            team.members += [
                TeamMember(userID: "fixture-admin", role: .admin, displayName: pick("Maryam Haddad", "مريم حداد")),
                TeamMember(userID: "fixture-editor", role: .editor, displayName: pick("Omar Saleh", "عمر صالح")),
                TeamMember(userID: "fixture-moderator", role: .moderator, displayName: pick("Khalid Mansour", "خالد منصور")),
            ]
            team.invites = [
                TeamInvite(
                    id: "fixture-invite-1", role: .editor, inviteeName: pick("Huda Karim", "هدى كريم"),
                    expiresAt: now.addingTimeInterval(11.5 * Self.day)),
                TeamInvite(
                    id: "fixture-invite-2", role: .moderator, inviteeEmail: "guest@example.org",
                    expiresAt: now.addingTimeInterval(0.5 * Self.day)),
            ]
        }
        teams[channelID] = team
        return team
    }

    private func refused(_ code: String) -> CoreError { .refused(Refusal(code: code)) }

    private func checkChange() throws { if let code = setup.refusal { throw refused(code) } }

    private func log(_ action: String, _ channelID: String, target: TeamMember? = nil, role: StudioChannel.Role? = nil) {
        serial += 1
        logs[channelID, default: []].insert(
            TeamActivity(
                id: "fixture-activity-new-\(serial)", action: action, actorID: Self.me,
                actorName: pick("Yusuf Rahman", "يوسف رحمن"),
                targetUserID: target?.userID, targetName: target?.displayName, oldRole: target?.role, newRole: role,
                createdAt: Date()), at: 0)
    }

    func invite(_ invitee: TeamInvitee, role: StudioChannel.Role, _ channelID: String) throws -> ChannelTeam {
        try checkChange()
        var team = try team(channelID)
        serial += 1
        var invite = TeamInvite(
            id: "fixture-invite-new-\(serial)", role: role, expiresAt: Date().addingTimeInterval(14 * Self.day - 60))
        switch invitee {
        case .email(let email):
            guard email.contains("."), !email.hasSuffix("@") else { throw refused("invalid_email") }
            invite.inviteeEmail = email
        case .handle(let handle):
            guard let person = people.first(where: { $0.handle == handle }) else { throw refused("person_not_found") }
            guard !team.invites.contains(where: { $0.inviteeName == person.name }) else { throw refused("already_invited") }
            invite.inviteeName = person.name
        }
        team.invites.insert(invite, at: 0)
        teams[channelID] = team
        log("invite_sent", channelID, role: role)
        return team
    }

    func cancel(_ id: String, _ channelID: String) throws -> ChannelTeam {
        try checkChange()
        var team = try team(channelID)
        guard team.invites.contains(where: { $0.id == id }) else { throw refused("invite_not_found") }
        team.invites.removeAll { $0.id == id }
        teams[channelID] = team
        return team
    }

    func change(_ userID: String, to role: StudioChannel.Role, _ channelID: String) throws -> ChannelTeam {
        try checkChange()
        var team = try team(channelID)
        guard let index = team.members.firstIndex(where: { $0.userID == userID }) else { throw refused("member_not_found") }
        log("role_changed", channelID, target: team.members[index], role: role)
        team.members[index].role = role
        teams[channelID] = team
        return team
    }

    func remove(_ userID: String, _ channelID: String) throws {
        try checkChange()
        if userID == Self.me {
            left.insert(channelID)
            return
        }
        var team = try team(channelID)
        guard let member = team.members.first(where: { $0.userID == userID }) else { throw refused("member_not_found") }
        log("member_removed", channelID, target: member)
        team.members.removeAll { $0.userID == userID }
        teams[channelID] = team
    }

    /// Public channels to find people by.
    var people: [TeamPerson] {
        [
            TeamPerson(id: "fixture-person-1", name: pick("Huda Karim", "هدى كريم"), handle: "huda"),
            TeamPerson(id: "fixture-person-2", name: pick("Hadith circle", "حلقة الحديث"), handle: "hadith.circle"),
            TeamPerson(id: "fixture-person-3", name: pick("Bilal Noor", "بلال نور"), handle: "bilal"),
        ]
    }

    func people(matching query: String) -> [TeamPerson] {
        let text = query.lowercased()
        return people.filter { $0.handle.hasPrefix(text) || $0.name.lowercased().contains(text) }
    }

    func activity(_ channelID: String, cursor: String?, now: Date = Date()) throws -> TeamActivityPage {
        if setup.load == .failing { throw CoreError.http(status: 500) }
        if setup.load == .empty { return TeamActivityPage(entries: logs[channelID] ?? []) }
        let me = (id: Self.me, name: pick("Yusuf Rahman", "يوسف رحمن"))
        let maryam = (id: "fixture-admin", name: pick("Maryam Haddad", "مريم حداد"))
        let omar = (id: "fixture-editor", name: pick("Omar Saleh", "عمر صالح"))
        func entry(
            _ id: Int, _ action: String, _ actor: (id: String, name: String), _ target: (id: String, name: String)? = nil,
            old: StudioChannel.Role? = nil, new: StudioChannel.Role? = nil, hours: Double, via: TeamActivity.Via? = nil
        ) -> TeamActivity {
            TeamActivity(
                id: "fixture-activity-\(id)", action: action, actorID: actor.id, actorName: actor.name, targetUserID: target?.id,
                targetName: target?.name, oldRole: old, newRole: new, createdAt: now.addingTimeInterval(-hours * 3600), via: via)
        }
        if cursor != nil {
            return TeamActivityPage(entries: [
                entry(6, "invite_accepted", maryam, new: .admin, hours: 220),
                entry(7, "invite_sent", me, maryam, new: .admin, hours: 240),
            ])
        }
        let entries = [
            entry(1, "invite_sent", me, new: .moderator, hours: 2),
            entry(
                2, "video_deleted", omar, hours: 5,
                via: .init(clientId: "studio", clientName: "Studio", agentName: "Claude", agentReported: true)),
            entry(3, "role_changed", me, omar, old: .moderator, new: .editor, hours: 26),
            entry(4, "invite_accepted", omar, new: .moderator, hours: 50),
            entry(5, "member_removed", maryam, (TeamActivity.deletedUser, ""), hours: 98),
        ]
        return TeamActivityPage(entries: (logs[channelID] ?? []) + entries, nextCursor: "fixture-older")
    }

    private static func invitations(arabic: Bool, now: Date) -> [MyChannelInvite] {
        func pick(_ en: String, _ ar: String) -> String { arabic ? ar : en }
        return [
            MyChannelInvite(
                id: "fixture-invitation-1", role: .editor,
                channel: .init(
                    id: "fixture-channel-4", name: "Seerah Studio",
                    nameLocalized: LocalizedText(en: "Seerah Studio", ar: "استوديو السيرة"), handle: "seerah"),
                invitedBy: .init(userId: "fixture-inviter", displayName: pick("Amina Yusuf", "أمينة يوسف")),
                expiresAt: now.addingTimeInterval(9.5 * day)),
            MyChannelInvite(
                id: "fixture-invitation-2", role: .moderator,
                channel: .init(
                    id: "fixture-channel-5", name: "Community Q&A",
                    nameLocalized: LocalizedText(en: "Community Q&A", ar: "أسئلة المجتمع"), handle: "community.qa"),
                invitedBy: .init(userId: "fixture-inviter-2"), expiresAt: now.addingTimeInterval(0.5 * day)),
        ]
    }

    func myInvitations() throws -> [MyChannelInvite] {
        if setup.load == .failing { throw CoreError.http(status: 500) }
        return invitations
    }

    func answer(_ id: String, accept: Bool) throws -> StudioChannel.Role {
        try checkChange()
        guard let invite = invitations.first(where: { $0.id == id }) else { throw refused("invite_not_found") }
        invitations.removeAll { $0.id == id }
        if accept {
            let channel = invite.channel
            joined.append(
                StudioChannel(
                    id: channel.id, name: channel.name, nameLocalized: channel.nameLocalized, handle: channel.handle,
                    role: invite.role, capabilities: Self.capabilities(of: invite.role)))
        }
        return invite.role
    }
}

extension FixtureStudioService: ChannelTeamServicing {
    public func team(channelID: String, accountID: String?) async throws -> ChannelTeam { try await teams.team(channelID) }
    public func people(matching query: String, accountID: String?) async throws -> [TeamPerson] {
        await teams.people(matching: query)
    }
    public func invite(
        _ invitee: TeamInvitee, role: StudioChannel.Role, channelID: String, accountID: String?
    ) async throws -> ChannelTeam {
        try refuseWrites()
        return try await teams.invite(invitee, role: role, channelID)
    }
    public func cancelInvite(_ id: String, channelID: String, accountID: String?) async throws -> ChannelTeam {
        try await teams.cancel(id, channelID)
    }
    public func changeRole(
        of userID: String, to role: StudioChannel.Role, channelID: String, accountID: String?
    ) async throws -> ChannelTeam { try await teams.change(userID, to: role, channelID) }
    public func removeMember(_ userID: String, channelID: String, accountID: String?) async throws {
        try await teams.remove(userID, channelID)
    }
    public func teamActivity(channelID: String, cursor: String?, accountID: String?) async throws -> TeamActivityPage {
        try await teams.activity(channelID, cursor: cursor)
    }
    public func myInvites(accountID: String?) async throws -> [MyChannelInvite] { try await teams.myInvitations() }
    public func acceptInvite(_ id: String, accountID: String?) async throws -> StudioChannel.Role {
        try await teams.answer(id, accept: true)
    }
    public func declineInvite(_ id: String, accountID: String?) async throws { _ = try await teams.answer(id, accept: false) }
}
