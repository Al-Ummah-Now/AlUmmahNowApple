import AUNDesign
import Foundation
import Testing

@testable import AUNCoreBridge
@testable import AUNStudio

/// Answers team calls with one refusal, or from the fixture store.
private actor TeamStub: ChannelTeamServicing {
    let store: FixtureTeamStore
    var error: (any Error)?
    private(set) var reads = 0
    private(set) var queries: [String] = []

    init(_ setup: FixtureTeamStore.Setup = .init(), error: (any Error)? = nil) {
        store = FixtureTeamStore(setup: setup, arabic: false)
        self.error = error
    }

    func fail(_ error: (any Error)?) { self.error = error }
    private func check() throws { if let error { throw error } }

    func team(channelID: String, accountID: String?) async throws -> ChannelTeam {
        reads += 1
        return try await store.team(channelID)
    }
    func people(matching query: String, accountID: String?) async throws -> [TeamPerson] {
        queries.append(query)
        return await store.people(matching: query) + [TeamPerson(id: "c1", name: "This channel", handle: "this")]
    }
    func invite(_ invitee: TeamInvitee, role: StudioChannel.Role, channelID: String, accountID: String?) async throws
        -> ChannelTeam
    {
        try check()
        return try await store.invite(invitee, role: role, channelID)
    }
    func cancelInvite(_ id: String, channelID: String, accountID: String?) async throws -> ChannelTeam {
        try check()
        return try await store.cancel(id, channelID)
    }
    func changeRole(of userID: String, to role: StudioChannel.Role, channelID: String, accountID: String?) async throws
        -> ChannelTeam
    {
        try check()
        return try await store.change(userID, to: role, channelID)
    }
    func removeMember(_ userID: String, channelID: String, accountID: String?) async throws {
        try check()
        try await store.remove(userID, channelID)
    }
    func teamActivity(channelID: String, cursor: String?, accountID: String?) async throws -> TeamActivityPage {
        try check()
        return try await store.activity(channelID, cursor: cursor)
    }
    func myInvites(accountID: String?) async throws -> [MyChannelInvite] { try await store.myInvitations() }
    func acceptInvite(_ id: String, accountID: String?) async throws -> StudioChannel.Role {
        try check()
        return try await store.answer(id, accept: true)
    }
    func declineInvite(_ id: String, accountID: String?) async throws {
        try check()
        _ = try await store.answer(id, accept: false)
    }
}

/// Each server code and the web's words for it (apps/web/src/lib/channels/team-errors.ts).
private let refusals: [(code: String, key: String)] = [
    ("person_not_found", "personNotFound"), ("already_member", "alreadyMember"), ("cannot_invite_owner", "cannotInviteOwner"),
    ("member_limit", "memberLimit"), ("forbidden", "forbidden"), ("already_invited", "alreadyInvited"),
    ("pending_limit", "pendingLimit"), ("rate_limited", "rateLimited"), ("shared_limit", "sharedLimit"),
    ("invite_not_found", "inviteNotFound"), ("invalid_email", "invalidEmail"), ("member_not_found", "generic"),
    ("channel_not_found", "generic"), ("cannot_remove_owner", "generic"), ("invalid_role", "generic"), ("unavailable", "generic"),
]

@MainActor
struct TeamModelTests {
    private func loaded(_ stub: TeamStub) async -> TeamModel {
        let model = TeamModel(channelID: "c1", accountID: "fixture-creator", service: stub)
        await model.refresh()
        return model
    }

    @Test func loadsPeopleAndInvitations() async {
        let model = await loaded(TeamStub())
        #expect(model.load == .loaded)
        #expect(model.team?.members.map(\.role) == [.owner, .admin, .editor, .moderator])
        #expect(model.team?.invites.count == 2)
    }

    @Test func aFailedLoadSaysWhy() async {
        #expect(await loaded(TeamStub(.init(load: .failing))).load == .failed("studio.team.error.loadFailed"))
        #expect(await loaded(TeamStub(.init(load: .forbidden))).load == .failed("studio.team.noAccess"))
    }

    @Test(arguments: [
        (
            AppLanguage.en, "We couldn’t load the activity. Please try again.",
            "We couldn’t load your invitations. Please try again."
        ),
        (.ar, "تعذّر تحميل النشاط. حاول مرة أخرى.", "تعذّر تحميل دعواتك. حاول مرة أخرى."),
    ]) func aFailedLoadNamesWhatDidNotLoad(language: AppLanguage, activity: String, invitations: String) {
        #expect(L10n(language)("studio.team.error.activityLoadFailed") == activity)
        #expect(L10n(language)("studio.team.error.invitationsLoadFailed") == invitations)
    }

    @Test func invitesAndClearsTheField() async {
        let model = await loaded(TeamStub())
        model.invitee = " @hu da "
        #expect(model.invitee == "@huda")
        model.invitee = "new@example.org"
        await model.invite()
        #expect(model.invitee.isEmpty)
        #expect(model.team?.invites.first?.inviteeEmail == "new@example.org")
        #expect(model.team?.invites.first?.role == .editor)
        #expect(model.message(at: .form)?.key == "studio.team.invited")
        #expect(!model.canInvite)
    }

    @Test func changesRemovesAndCancels() async throws {
        let model = await loaded(TeamStub())
        var changes = 0
        model.onChange = { changes += 1 }
        let editor = try #require(model.team?.members.first { $0.role == .editor })
        await model.change(editor, to: .editor)
        #expect(model.message == nil)
        await model.change(editor, to: .moderator)
        #expect(model.message(at: .member(editor.userID))?.key == "studio.team.roleSaved")
        #expect(model.team?.members.first { $0.id == editor.id }?.role == .moderator)
        await model.remove(editor)
        #expect(model.team?.members.contains { $0.id == editor.id } == false)
        // Its row is gone, so the message stands above the list.
        #expect(model.message(at: .people)?.key == "studio.team.removed")
        #expect(changes == 2)
        let invite = try #require(model.team?.invites.first)
        await model.cancel(invite)
        #expect(model.team?.invites.count == 1)
        #expect(model.message(at: .people)?.key == "studio.team.inviteCancelled")
    }

    @Test(arguments: refusals) func everyRefusalStandsBesideItsControl(code: String, key: String) async throws {
        let stub = TeamStub(error: CoreError.refused(Refusal(code: code)))
        let model = await loaded(stub)
        let text = "studio.team.error.\(key)"
        for language in AppLanguage.allCases { #expect(!L10n(language)(text).hasPrefix("⟦")) }
        let member = try #require(model.team?.members.last)
        let invite = try #require(model.team?.invites.first)

        model.invitee = "@huda"
        await model.invite()
        #expect(model.message(at: .form) == .init(key: text, isError: true, place: .form))
        #expect(model.invitee == "@huda")
        await model.change(member, to: .editor)
        #expect(model.message(at: .member(member.id))?.key == text)
        await model.remove(member)
        #expect(model.message(at: .member(member.id))?.key == text)
        #expect(model.team?.members.contains(member) == true)
        await model.cancel(invite)
        #expect(model.message(at: .invitation(invite.id))?.key == text)
        var left = false
        model.onLeft = { left = true }
        await model.leave()
        #expect(model.message(at: .leave)?.key == text)
        #expect(!left)
        #expect(model.busy == nil)
    }

    @Test func staleRowsAreReadAgain() async throws {
        let stub = TeamStub()
        let model = await loaded(stub)
        let member = try #require(model.team?.members.last)
        // Someone else removed them meanwhile.
        try await stub.store.remove(member.userID, "c1")
        await model.change(member, to: .editor)
        #expect(model.team?.members.contains { $0.id == member.id } == false)
        #expect(model.message(at: .people)?.isError == true)
        #expect(await stub.reads == 2)
    }

    @Test func aLostRoleReadsTheChannelsAgain() async throws {
        let model = await loaded(TeamStub(error: CoreError.refused(Refusal(code: "forbidden"))))
        var changes = 0
        model.onChange = { changes += 1 }
        model.invitee = "@huda"
        await model.invite()
        #expect(changes == 1)
    }

    @Test func offlineAndAccountStatesKeepTheAppsWords() {
        #expect(TeamText.message(CoreError.offline) == "studio.error.offline")
        #expect(TeamText.message(CoreError.signInRequired) == "studio.error.signIn")
        #expect(TeamText.message(CoreError.refused(Refusal(code: Refusal.banned))) == "studio.account.banned")
        #expect(TeamText.message(CoreError.http(status: 500)) == "studio.team.error.generic")
        #expect(TeamText.message(CoreError.cancelled) == nil)
    }

    @Test func suggestsPeopleButNeverForAnAddress() async throws {
        let stub = TeamStub()
        let model = await loaded(stub)
        model.invitee = "h"
        await model.suggest()
        model.invitee = "huda@example.org"
        await model.suggest()
        #expect(await stub.queries.isEmpty)
        model.invitee = "@hu"
        await model.suggest()
        #expect(await stub.queries == ["hu"])
        // Never the channel itself.
        #expect(model.people.map(\.handle) == ["huda"])
        model.pick(try #require(model.people.first))
        #expect(model.invitee == "@huda")
        await model.suggest()
        #expect(model.people.isEmpty)
    }

    @Test func activityPagesByCursor() async {
        let stub = TeamStub()
        let model = await loaded(stub)
        await model.loadActivity()
        #expect(model.activity?.count == 5)
        await stub.fail(CoreError.offline)
        await model.loadActivity(more: true)
        #expect(model.activityFailed)
        #expect(model.activity?.count == 5)
        await stub.fail(nil)
        await model.loadActivity(more: true)
        #expect(model.activity?.count == 7)
        #expect(model.cursor == nil)
        #expect(!model.activityFailed)
    }
}

struct TeamTextTests {
    private let now = Date(timeIntervalSince1970: 1_795_000_000)

    /// Without the invisible marks that keep a value's direction inside an Arabic sentence.
    private func plain(_ text: String) -> String { text.filter { $0 != "\u{2068}" && $0 != "\u{2069}" } }

    @Test func daysLeftReadAsOnTheWeb() {
        func pending(_ days: Double, _ language: AppLanguage) -> String {
            let invite = TeamInvite(id: "i", role: .editor, expiresAt: now.addingTimeInterval(days * 86_400))
            return plain(TeamText.pending(invite, now: now, L10n(language)))
        }
        #expect(pending(11.5, .en) == "Editor • expires in 11 days")
        #expect(pending(1.2, .en) == "Editor • expires in 1 day")
        #expect(pending(0.9, .en) == "Editor • expires today")
        #expect(pending(-1, .en) == "Editor • expires today")
        #expect(pending(1, .ar) == "محرر، تنتهي بعد يوم")
        #expect(pending(2, .ar) == "محرر، تنتهي بعد يومين")
        #expect(pending(3, .ar) == "محرر، تنتهي بعد ٣ أيام")
        #expect(pending(11, .ar) == "محرر، تنتهي بعد ١١ يومًا")
        #expect(plain(TeamText.expires(now.addingTimeInterval(14 * 86_400), now: now, L10n(.ar))) == "تنتهي بعد ١٤ يومًا")
        #expect(DisplayFormat.counted(50, "studio.team.limit", L10n(.en)) == "Up to 50 people")
        #expect(plain(DisplayFormat.counted(50, "studio.team.limit", L10n(.ar))) == "حتى ٥٠ شخصًا")
    }

    @Test(arguments: AppLanguage.allCases) func everyActionIsASentence(_ language: AppLanguage) {
        let l10n = L10n(language)
        for action in TeamText.actions + ["something_new"] {
            let line = TeamText.activity(
                TeamActivity(
                    id: "a", action: action, actorID: "1", actorName: "Amina", targetUserID: "2", targetName: "Omar",
                    oldRole: .moderator, newRole: .editor, createdAt: now), l10n)
            #expect(!line.contains("%") && !line.contains("⟦") && !line.contains("null"), "\(line)")
        }
    }

    @Test func activityNamesPeopleAndRoles() {
        func line(_ entry: TeamActivity) -> String {
            TeamText.activity(entry, L10n(.en)).filter { $0 != "\u{2068}" && $0 != "\u{2069}" }
        }
        var entry = TeamActivity(
            id: "a", action: "role_changed", actorID: "1", actorName: "Amina", targetUserID: "2", targetName: "Omar",
            oldRole: .moderator, newRole: .admin, createdAt: now)
        #expect(line(entry) == "Amina changed Omar from Channel moderator to Channel admin")
        entry.targetUserID = TeamActivity.deletedUser
        entry.actorName = nil
        #expect(line(entry) == "Someone changed a deleted account from Channel moderator to Channel admin")
        // An email invitation has no account, and the address never shows.
        entry.action = "invite_sent"
        entry.targetUserID = nil
        #expect(line(entry) == "Someone invited someone by email as Channel admin")
        entry.action = "something_new"
        #expect(line(entry) == "Someone edited the channel")
    }

    /// Our own word starts a line with a capital; a name keeps the spelling its owner chose.
    @Test func someoneWithoutANameStartsTheLine() {
        func line(_ name: String?, _ language: AppLanguage = .en) -> String {
            TeamText.invited(
                MyChannelInvite(
                    id: "i", role: .editor, channel: .init(id: "c", name: "Seerah"),
                    invitedBy: .init(userId: "u", displayName: name), expiresAt: now), L10n(language)
            ).filter { $0 != "\u{2068}" && $0 != "\u{2069}" }
        }
        #expect(line(nil) == "Someone invited you as Editor")
        #expect(line("amina") == "amina invited you as Editor")
        #expect(line(nil, .ar).hasPrefix("دعاك شخص"))
        #expect(TeamText.name(TeamInvite(id: "i", role: .editor, expiresAt: now), L10n(.en)) == "Someone")
    }

    @Test func viaNamesTheAgentOrTheApp() {
        func via(_ via: TeamActivity.Via?) -> String? {
            TeamText.via(via, L10n(.en))?.filter { $0 != "\u{2068}" && $0 != "\u{2069}" }
        }
        #expect(via(nil) == nil)
        #expect(
            via(.init(clientId: "studio", clientName: "Studio", agentName: "Claude", agentReported: true))
                == "via Claude in Studio")
        #expect(via(.init(clientId: "x", clientName: "Helper", agentName: "Claude", agentReported: false)) == "via Helper")
        #expect(via(.init(clientId: "x")) == "via x")
    }

    @Test func teamAddresses() {
        func link(_ text: String) -> TeamLink? { TeamLink(URL(string: text)!, host: "videos.example") }
        #expect(link("https://videos.example/settings/channel/c1/team") == .team(channelID: "c1"))
        #expect(link("https://videos.example/ar/settings/channel-invites") == .invitations)
        #expect(link("https://other.example/settings/channel-invites") == nil)
        #expect(link("https://videos.example/channels/c1") == nil)
    }
}

@MainActor
struct TeamSessionTests {
    /// A session whose channels and team follow one fixture store.
    private struct Studio {
        let session: StudioSession
        let stub: TeamStub
    }

    private func start(_ setup: FixtureTeamStore.Setup = .init()) async -> Studio {
        let stub = TeamStub(setup)
        var services = StudioServices.fixtures(signedIn: true)
        services.studio = FixtureStudioService(teams: stub.store)
        services.team = stub
        let name = "team-tests-\(UUID().uuidString)"
        let session = StudioSession(
            services: services, authenticator: FixtureWebAuthenticator(), defaults: UserDefaults(suiteName: name)!)
        await session.start()
        await session.invitations.load(session)
        return Studio(session: session, stub: stub)
    }

    @Test func eachRoleSeesWhatTheWebShowsIt() async throws {
        let session = await start().session
        #expect(session.showsPermissions)
        for id in ["fixture-channel-2", "fixture-channel-3"] {
            await session.select(try #require(session.channels.first { $0.id == id }))
            #expect(!session.showsPermissions)
            #expect(session.channel?.grantableRoles == [])
        }
        let admin = await start(.init(role: .admin)).session
        #expect(admin.showsPermissions)
        #expect(admin.channel?.grantableRoles == [.editor, .moderator])
        #expect(admin.channel?.canManage(.admin) == false)
    }

    #if os(macOS)
        @Test func theSidebarHasPermissionsOnlyForRolesThatSeeTheTeam() async throws {
            let session = await start().session
            #expect(StudioShell.sections(for: session).contains(.permissions))
            await session.select(try #require(session.channels.first { $0.role == .editor }))
            #expect(!StudioShell.sections(for: session).contains(.permissions))
        }
    #endif

    @Test func leavingOpensAnotherChannel() async throws {
        let session = await start().session
        let editor = try #require(session.channels.first { $0.role == .editor })
        await session.select(editor)
        #expect(await session.leave(editor))
        #expect(!session.channels.contains { $0.id == editor.id })
        #expect(session.channel?.id == "fixture-channel")
    }

    @Test func aRefusedLeaveKeepsTheChannel() async throws {
        let studio = await start()
        await studio.stub.fail(CoreError.offline)
        let editor = try #require(studio.session.channels.first { $0.role == .editor })
        #expect(await !studio.session.leave(editor))
        #expect(studio.session.channels.contains { $0.id == editor.id })
    }

    @Test func acceptingAddsTheChannel() async throws {
        let session = await start(.init(hasInvitations: true)).session
        #expect(session.invitations.count == 2)
        let invitation = try #require(session.invitations.invitations?.first)
        await session.invitations.answer(invitation, accept: true, in: session)
        #expect(session.invitations.count == 1)
        #expect(session.channels.first { $0.id == invitation.channel.id }?.role == .editor)
        #expect(session.channel?.id == "fixture-channel")
        let message = try #require(session.invitations.message(for: nil))
        #expect(message.key == "studio.invitations.accepted")
        #expect(message.joined?.role == .editor)
        let other = try #require(session.invitations.invitations?.first)
        await session.invitations.answer(other, accept: false, in: session)
        #expect(session.invitations.isEmpty)
        #expect(session.invitations.message(for: nil)?.key == "studio.invitations.declined")
    }

    @Test(arguments: refusals) func everyRefusedAnswerIsShown(code: String, key: String) async throws {
        let studio = await start(.init(hasInvitations: true))
        await studio.stub.fail(CoreError.refused(Refusal(code: code)))
        let model = studio.session.invitations
        let invitation = try #require(model.invitations?.first)
        for accept in [true, false] {
            await model.answer(invitation, accept: accept, in: studio.session)
            #expect(model.message(for: invitation.id)?.key == "studio.team.error.\(key)")
            #expect(model.message(for: nil) == nil)
            #expect(model.count == 2)
        }
    }

    @Test func notificationsOpenTheTeamOfTheirChannel() async throws {
        let session = await start().session
        let window = StudioWindowState()
        await session.select(try #require(session.channels.first { $0.role == .editor }))
        await window.open(TeamLink.team(channelID: "fixture-channel"), in: session)
        #expect(session.channel?.id == "fixture-channel")
        #expect(window.linkedSection == .permissions)
        // No longer a member, or a role that has no team page.
        await window.open(TeamLink.team(channelID: "gone"), in: session)
        #expect(window.linkedSection == .home)
        await window.open(TeamLink.team(channelID: "fixture-channel-3"), in: session)
        #expect(window.linkedSection == .home)
        await window.open(TeamLink.invitations, in: session)
        #expect(window.teamSheet == .invitations)
    }
}
