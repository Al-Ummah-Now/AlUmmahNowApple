import Foundation
import Testing

@testable import AUNCoreBridge

/// Users and channels as admin-api sends them, over made-up rows.
struct AdminPeopleServiceTests {
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [URLRequest] = []

        func add(_ request: URLRequest) { lock.withLock { kept.append(request) } }

        var all: [URLRequest] { lock.withLock { kept } }
        var last: (String, String)? { all.last.map { ($0.httpMethod ?? "", $0.url?.path() ?? "") } }

        func query(_ path: String) -> [String: String] {
            let url = all.first { $0.url?.path() == path }?.url
            let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
            return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        }

        var lastBody: NSDictionary? {
            all.last.flatMap { try? JSONSerialization.jsonObject(with: StubURLProtocol.body(of: $0)) } as? NSDictionary
        }
    }

    private static let tiers = """
        {"items":[{"id":"free","name":"Free","nameAr":"مجاني"},{"id":"pro","name":"Pro"},{"broken":1}]}
        """

    /// Answers by path; the tiers are always there, anything else is a 404. An answer with a status is a refusal.
    private func service(_ answers: [String: String], refusal: (Int, String)? = nil, log: Log = Log()) -> NativeAdminPeople {
        NativeAdminPeople(
            adminAPI: URL(string: "https://admin.api.qa.alummahnow.net")!,
            accounts: FixtureAccountService(signedIn: [StudioAccount(id: "u1", displayName: "Admin")]),
            session: StubURLProtocol.session { request in
                log.add(request)
                if let (status, code) = refusal {
                    return (status, [:], Data(#"{"success":false,"error":"\#(code)","code":"\#(code)"}"#.utf8))
                }
                let path = request.url?.path() ?? ""
                guard let answer = answers[path] ?? (path.hasSuffix("/creator-tiers") ? Self.tiers : nil) else {
                    return (404, [:], Data("{}".utf8))
                }
                return (200, [:], Data(#"{"success":true,"result":\#(answer)}"#.utf8))
            })
    }

    private static let user = """
        {"id":"usr_1","displayName":"","userName":"mariam","email":"m@example.org","createdAt":"2026-01-02T03:04:05.000Z",
        "isBanned":false,"warningCount":2,"creator":{"assignment":{"tierId":"free"}}}
        """

    @Test func theServerIsAskedForTheNewestThatMatch() async throws {
        let log = Log()
        let found = try await service(
            ["/api/content/users": #"{"items":[\#(Self.user),{"no":"id"}],"total":120}"#], log: log
        ).people("  mariam ", .ar)
        #expect(log.query("/api/content/users") == ["q": "mariam", "sort": "newest", "pageSize": "50"])
        // A row that cannot be read hides none of the others.
        #expect((found.items.count, found.total) == (1, 120))
        let person = try #require(found.items.first)
        #expect((person.name, person.tier, person.tierID, person.warnings) == ("mariam", "مجاني", "free", 2))
        #expect(person.whole == nil && person.joined != nil)
    }

    @Test func onePersonHasEverything() async throws {
        let detail = """
            {"id":"usr_1","displayName":"Mariam","userName":null,"email":null,"createdAt":null,"isBanned":true,
            "warningCount":0,"creatorTier":{"tierId":"gone"},"ban":{"reason":"Spam"},"counts":{"videos":3,"comments":4},
            "channels":[{"id":"ch1","name":"Old city","nameLocalized":{"ar":"المدينة"},"subscribers":9}],
            "emailLanguage":"ar"}
            """
        let person = try await service(["/api/content/users/usr_1": detail]).person("usr_1", .ar)
        #expect((person.tier, person.isBanned, person.handle, person.email) == ("gone", true, nil, nil))
        let whole = try #require(person.whole)
        #expect((whole.banReason, whole.videos, whole.comments, whole.emailLanguage) == ("Spam", 3, 4, .ar))
        #expect(whole.channels.map(\.name) == ["المدينة"])
    }

    @Test func oneChannelNamesItsOwner() async throws {
        let detail = """
            {"id":"ch1","name":"Old city","handle":"oldcity","ownerId":"usr_1","isVerified":true,"isSuspended":true,
            "isPrivate":true,"subscribers":9,"views":70,"openReports":1,"stats":{"videos":5},
            "owner":{"id":"usr_1","displayName":"Mariam","email":"m@example.org"},"suspension":{"reason":"Copies"}}
            """
        let channel = try await service(["/api/content/channels/ch1": detail]).channel("ch1", .en)
        #expect((channel.videos, channel.openReports, channel.suspensionReason) == (5, 1, "Copies"))
        #expect(channel.isVerified && channel.isSuspended && channel.isPrivate)
        #expect((channel.owner?.name, channel.owner?.email) == ("Mariam", "m@example.org"))
    }

    /// An ID comes from a link too, and must stay one step of the path.
    @Test func anIDCannotLeaveItsPath() async throws {
        let log = Log()
        let service = service([:], log: log)
        await #expect(throws: CoreError.notFound) { try await service.person("../costs", .en) }
        await #expect(throws: CoreError.notFound) { try await service.channel("a/b", .en) }
        await #expect(throws: CoreError.notFound) {
            try await service.change(.suspend, "a/b", choice: nil, text: nil, email: .en)
        }
        #expect(log.all.allSatisfy { $0.url?.path().hasSuffix("/creator-tiers") == true })
    }

    private struct Change: Sendable, CustomTestStringConvertible {
        let action: AdminAccountAction
        var choice: String?
        var text: String?
        let request: (String, String)
        let body: @Sendable () -> NSDictionary

        var testDescription: String { action.rawValue }
    }

    @Test(arguments: [
        Change(
            action: .warn, choice: "spam", text: "Third time", request: ("POST", "/api/content/users/x1/warnings"),
            body: { ["reasonCode": "spam", "locale": "ar", "note": "Third time"] }),
        Change(
            action: .tier, choice: "pro", request: ("PUT", "/api/content/users/x1/creator-tier"), body: { ["tierId": "pro"] }),
        Change(action: .ban, text: "Spam", request: ("POST", "/api/content/users/x1/ban"), body: { ["reason": "Spam"] }),
        Change(action: .unban, request: ("POST", "/api/content/users/x1/unban"), body: { [:] }),
        Change(action: .suspend, request: ("POST", "/api/content/channels/x1/suspend"), body: { [:] }),
        Change(action: .restore, request: ("POST", "/api/content/channels/x1/unsuspend"), body: { [:] }),
        Change(
            action: .verify, choice: "scholar", text: "Known", request: ("PUT", "/api/channels/x1/verification"),
            body: { ["verified": true, "kind": "scholar", "reason": "Known"] }),
        Change(
            action: .unverify, text: "Asked for it", request: ("PUT", "/api/channels/x1/verification"),
            body: { ["verified": false, "reason": "Asked for it"] }),
    ])
    private func everyChangeIsItsOwnRequest(_ change: Change) async throws {
        let log = Log()
        let outcome = try await service([change.request.1: "{}"], log: log)
            .change(change.action, "x1", choice: change.choice, text: change.text, email: .ar)
        #expect(outcome == .done)
        let sent = try #require(log.last)
        #expect(sent == change.request)
        #expect((log.lastBody ?? [:]) == change.body())
    }

    @Test func aTierMayWaitForAnother() async throws {
        let path = "/api/content/users/x1/creator-tier"
        let outcome = try await service([path: #"{"status":"pending_approval","requestId":"r1"}"#])
            .change(.tier, "x1", choice: "pro", text: nil, email: .en)
        #expect(outcome == .sentForApproval)
    }

    @Test func aRefusalKeepsItsReason() async throws {
        let service = service([:], refusal: (400, "super_admin_tier"))
        await #expect(throws: AdminRefusal(code: "super_admin_tier")) {
            try await service.change(.tier, "x1", choice: "pro", text: nil, email: .en)
        }
        let stepUp = self.service([:], refusal: (401, "step_up_required"))
        await #expect(throws: ReviewError.stepUpRequired) {
            try await stepUp.change(.ban, "x1", choice: nil, text: nil, email: .en)
        }
    }
}
