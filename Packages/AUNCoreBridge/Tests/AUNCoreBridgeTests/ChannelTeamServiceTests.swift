import Foundation
import Testing

@testable import AUNCoreBridge

/// The team calls against what api-videos accepts and answers (channelMembers.ts, channelInvites.ts, channelAudit.ts).
struct ChannelTeamServiceTests {
    private static let state = #"""
        {"success":true,"data":{"members":[
          {"userId":"u1","role":"owner","displayName":"Amina","isYou":true},
          {"userId":"u2","role":"moderator","avatarUrl":"https://cdn.example.test/a.png","addedAt":"2026-12-01T10:00:00.000Z","isYou":false}],
        "invites":[
          {"id":"i1","role":"editor","inviteeEmail":"guest@example.org","invitedBy":"u1","createdAt":"2026-12-01T10:00:00.000Z","expiresAt":"2026-12-15T10:00:00.000Z"}],
        "maxMembers":50}}
        """#

    private func service(_ handler: @escaping StubURLProtocol.Handler) -> NativeStudioService {
        NativeStudioService(
            baseURL: URL(string: "https://api.example.test")!,
            accounts: FixtureAccountService(signedIn: [FixtureAccountService.creator]),
            session: StubURLProtocol.session(handler: handler))
    }

    private func body(_ request: URLRequest) -> [String: String]? {
        (try? JSONSerialization.jsonObject(with: StubURLProtocol.body(of: request))) as? [String: String]
    }

    private func answer(_ text: String, _ status: Int = 200) -> (Int, [String: String], Data) {
        (status, ["Content-Type": "application/json"], Data(text.utf8))
    }

    @Test func readsTheTeam() async throws {
        let team = try await service { request in
            #expect(request.httpMethod == "GET")
            #expect(request.url?.path() == "/api/channels/c1/members")
            return answer(Self.state)
        }.team(channelID: "c1", accountID: nil)
        #expect(team.members.map(\.role) == [.owner, .moderator])
        #expect(team.members.first?.isYou == true)
        #expect(team.members.last?.displayName == nil)
        #expect(team.invites.first?.inviteeEmail == "guest@example.org")
        #expect(team.maxMembers == 50)
    }

    /// The server takes exactly one of `handle` and `email`; the other key must not be sent, not even as null.
    @Test(arguments: [
        ("guest@example.org", "email", "guest@example.org"), ("@@amina", "handle", "amina"), ("amina", "handle", "amina"),
    ])
    func invitesByOneOfHandleAndEmail(typed: String, key: String, value: String) async throws {
        _ = try await service { request in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.path() == "/api/channels/c1/invites")
            #expect(body(request) == [key: value, "role": "moderator"])
            return answer(Self.state)
        }.invite(TeamInvitee(typed), role: .moderator, channelID: "c1", accountID: nil)
    }

    @Test func changesRemovesAndCancels() async throws {
        _ = try await service { request in
            #expect(request.httpMethod == "PUT")
            #expect(request.url?.path() == "/api/channels/c1/members/u2")
            #expect(body(request) == ["role": "editor"])
            return answer(Self.state)
        }.changeRole(of: "u2", to: .editor, channelID: "c1", accountID: nil)
        try await service { request in
            #expect(request.httpMethod == "DELETE")
            #expect(request.url?.path() == "/api/channels/c1/members/u2")
            return answer(#"{"success":true}"#)
        }.removeMember("u2", channelID: "c1", accountID: nil)
        _ = try await service { request in
            #expect(request.httpMethod == "DELETE")
            #expect(request.url?.path() == "/api/channels/c1/invites/i1")
            return answer(Self.state)
        }.cancelInvite("i1", channelID: "c1", accountID: nil)
    }

    @Test func readsTheActivityByCursor() async throws {
        let page = try await service { request in
            #expect(request.url?.path() == "/api/channels/c1/audit")
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
            #expect(query == [URLQueryItem(name: "cursor", value: "2026-12-01T10:00:00.000Z|a1")])
            return answer(
                #"""
                {"success":true,"data":{"entries":[{"id":"a2","action":"role_changed","actorId":"u1","actorName":"Amina","targetUserId":"u2",
                "oldRole":"moderator","newRole":"editor","createdAt":"2026-12-01T09:00:00.000Z",
                "via":{"clientId":"studio","clientName":"Studio","agentName":"Claude","agentReported":true}}],"nextCursor":null}}
                """#)
        }.teamActivity(channelID: "c1", cursor: "2026-12-01T10:00:00.000Z|a1", accountID: nil)
        #expect(page.nextCursor == nil)
        #expect(page.entries.first?.newRole == .editor)
        #expect(page.entries.first?.via?.agentReported == true)
    }

    @Test func answersInvitations() async throws {
        let mine = try await service { request in
            #expect(request.url?.path() == "/api/channel-invites")
            return answer(
                #"""
                {"success":true,"data":{"invites":[{"id":"i1","role":"editor","channel":{"id":"c1","name":"Seerah",
                "nameLocalized":{"en":"Seerah","ar":"السيرة"},"handle":"seerah"},"invitedBy":{"userId":"u1"},
                "createdAt":"2026-12-01T10:00:00.000Z","expiresAt":"2026-12-15T10:00:00.000Z"}]}}
                """#)
        }.myInvites(accountID: nil)
        #expect(mine.first?.channel.displayName(.ar) == "السيرة")
        #expect(mine.first?.invitedBy.displayName == nil)
        let role = try await service { request in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.path() == "/api/channel-invites/i1/accept")
            return answer(#"{"success":true,"data":{"channelId":"c1","role":"editor"}}"#)
        }.acceptInvite("i1", accountID: nil)
        #expect(role == .editor)
        try await service { request in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.path() == "/api/channel-invites/i1/decline")
            return answer(#"{"success":true}"#)
        }.declineInvite("i1", accountID: nil)
    }

    /// Every code the team routes refuse with arrives as itself, whatever its status.
    @Test(arguments: [
        ("invalid_role", 400), ("invalid_email", 400), ("forbidden", 403), ("cannot_remove_owner", 403),
        ("person_not_found", 404),
        ("member_not_found", 404), ("channel_not_found", 404), ("invite_not_found", 404), ("cannot_invite_owner", 409),
        ("already_member", 409), ("already_invited", 409), ("pending_limit", 409), ("member_limit", 409), ("shared_limit", 409),
        ("rate_limited", 429), ("unavailable", 503),
    ])
    func keepsEveryRefusal(code: String, status: Int) async {
        let service = service { _ in answer(#"{"success":false,"code":"\#(code)","error":"x"}"#, status) }
        await #expect(throws: CoreError.refused(Refusal(code: code))) {
            try await service.invite(.handle("amina"), role: .editor, channelID: "c1", accountID: nil)
        }
        await #expect(throws: CoreError.refused(Refusal(code: code))) {
            try await service.removeMember("u2", channelID: "c1", accountID: nil)
        }
        await #expect(throws: CoreError.refused(Refusal(code: code))) { try await service.declineInvite("i1", accountID: nil) }
    }

    /// Other calls keep reading these codes by their status, as before.
    @Test func otherCallsAreUnchanged() async {
        await #expect(throws: CoreError.forbidden) {
            _ = try await service { _ in answer(#"{"success":false,"code":"forbidden"}"#, 403) }.channels(accountID: nil)
        }
    }

    @Test(arguments: [
        #"[{"id":"p1","text":"Amina","handle":"amina"},{"id":"p2","text":"No handle"}]"#,
        #"{"success":true,"data":[{"id":"p1","text":"Amina","handle":"amina"},{"id":"p2","text":"No handle"}]}"#,
    ])
    func findsPeopleThroughTheirChannels(answer text: String) async throws {
        let people = try await service { request in
            #expect(request.url?.path() == "/api/search/suggestions")
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(
                Set(query) == [
                    .init(name: "q", value: "ami"), .init(name: "types", value: "channel"), .init(name: "limit", value: "6"),
                ])
            return answer(text)
        }.people(matching: "ami", accountID: nil)
        #expect(people == [TeamPerson(id: "p1", name: "Amina", handle: "amina")])
    }

    /// The web's `canManageRole` for each role.
    @Test func rolesManageWhatTheServerAllows() {
        func grantable(_ role: StudioChannel.Role) -> [StudioChannel.Role] {
            StudioChannel(id: "c", name: "c", role: role, capabilities: FixtureTeamStore.capabilities(of: role)).grantableRoles
        }
        #expect(grantable(.owner) == [.admin, .editor, .moderator])
        #expect(grantable(.admin) == [.editor, .moderator])
        #expect(grantable(.editor).isEmpty)
        #expect(grantable(.moderator).isEmpty)
    }

    @Test func permissionsAddress() {
        #expect(
            AppLink.parse(URL(string: "https://videos.alummahnow.net/studio/c1/settings/permissions")!)
                == .studio(StudioLink(channelID: "c1", section: .permissions)))
        #expect(
            AppLink.parse(URL(string: "https://videos.alummahnow.net/studio/c1/settings")!)
                == .studio(StudioLink(channelID: "c1", section: .home)))
        #expect(
            StudioLink(channelID: "c1", section: .permissions).url(host: "h.example")?.absoluteString
                == "https://h.example/studio/c1/settings/permissions")
    }
}
