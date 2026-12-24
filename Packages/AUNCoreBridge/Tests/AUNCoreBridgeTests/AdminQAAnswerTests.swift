import Foundation
import Testing

@testable import AUNCoreBridge

/// `admin-qa-answers.json`: what admin-api on QA really answered to each request of this app, as an admin and as a moderator.
/// Every name, address, id, text and cost in it was replaced; the shapes, states and codes are the server's.
struct AdminQAAnswerTests {
    enum Role: String { case admin, moderator }

    /// The app's own services, answered from the file by path and query. A request it does not hold fails the test.
    private struct Server: @unchecked Sendable {
        let api = URL(string: "https://admin.api.qa.alummahnow.net")!
        let accounts = FixtureAccountService(signedIn: [StudioAccount(id: "u1", displayName: "Admin")])
        let answers: [String: Any]
        let session: URLSession

        init(_ role: Role, withItems: Bool = false) throws {
            let file = try #require(Bundle.module.url(forResource: "admin-qa-answers", withExtension: "json"))
            let all = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: [String: Any]])
            var answers = try #require(all[role.rawValue])
            if withItems { answers.merge(try #require(all["items"])) { $1 } }
            let data = try answers.mapValues { answer -> (Int, Data) in
                let answer = try #require(answer as? [String: Any])
                return (try #require(answer["status"] as? Int), try JSONSerialization.data(withJSONObject: answer["body"] as Any))
            }
            self.answers = answers
            session = StubURLProtocol.session { request in
                let url = request.url
                let query = url?.query(percentEncoded: false).map { "?\($0)" } ?? ""
                let method = request.httpMethod == "GET" ? "" : "\(request.httpMethod ?? "") "
                let key = method + (url?.path() ?? "") + query
                guard let answer = data[key] else {
                    Issue.record("QA was never asked for \(key)")
                    return (500, [:], Data())
                }
                return (answer.0, [:], answer.1)
            }
        }

        /// How many rows the server sent, to compare with how many the app could read.
        func rows(_ path: String, _ list: String = "items") throws -> Int {
            let answer = try #require(answers[path] as? [String: Any], "\(path)")
            let result = try #require((answer["body"] as? [String: Any])?["result"] as? [String: Any])
            return try #require(result[list] as? [Any]).count
        }

        var review: NativeReviewService {
            NativeReviewService(adminAPI: api, videosAPI: api, accounts: accounts, session: session, servesAllStaff: true)
        }
        var figures: NativeAdminFigures { NativeAdminFigures(adminAPI: api, accounts: accounts, session: session) }
        var decisions: NativeAdminDecisions {
            NativeAdminDecisions(adminAPI: api, accounts: accounts, review: review, session: session)
        }
        var work: NativeAdminWork { NativeAdminWork(adminAPI: api, accounts: accounts, session: session) }
        var people: NativeAdminPeople { NativeAdminPeople(adminAPI: api, accounts: accounts, session: session) }
        var checks: NativeAdminChecks { NativeAdminChecks(adminAPI: api, accounts: accounts, session: session) }
        var alerts: NativeAdminAlerts { NativeAdminAlerts(adminAPI: api, accounts: accounts, session: session) }
    }

    private func isRefused(_ work: () async throws -> some Any) async -> Bool {
        do {
            _ = try await work()
            return false
        } catch CoreError.forbidden, ReviewError.notStaff { return true } catch { return false }
    }

    @Test func anAdminReadsEveryFigure() async throws {
        let server = try Server(.admin)
        let all = try await server.figures.overview(.en)
        #expect(all.waiting.value?.count == 11)
        #expect(all.users.value?.joined.counts.count == 30)
        #expect(all.visits.value?.visits.counts.count == 30)
        #expect(all.visits.value?.sources.map(\.id) == ["direct", "platform", "search"])
        #expect(all.views.value != nil && all.live.value != nil && all.jobs.value != nil)
        #expect(all.site.value?.parts.isEmpty == false)
        #expect(try #require(all.costs.value).monthToDate > 0)
        for figure in AdminFigure.allCases {
            _ = try await server.figures.figures(figure, days: 30, .ar)
        }
    }

    @Test func aModeratorReadsTheirPartAndIsToldOfTheRest() async throws {
        let server = try Server(.moderator)
        let all = try await server.figures.overview(.en)
        #expect(all.users.value != nil && all.visits.value != nil && all.views.value != nil && all.live.value != nil)
        for isForbidden in [all.costs.isForbidden, all.site.isForbidden, all.jobs.isForbidden] { #expect(isForbidden) }
        #expect(await isRefused { try await server.work.causes(.en) })
        #expect(await isRefused { try await server.decisions.list(.messages, .en) })
        #expect(await isRefused { try await server.decisions.list(.approvals, .en) })
        #expect(try await server.checks.checks().count == 3)
        #expect(try await server.alerts.alerts(reviewsOnly: false).emails.keys.allSatisfy { $0.isHourly })
    }

    @Test(arguments: [Role.admin, .moderator]) func noUserOrChannelIsLost(_ role: Role) async throws {
        let server = try Server(role)
        let users = try await server.people.people("qa", .en)
        #expect(users.items.count == (try server.rows("/api/content/users?q=qa&sort=newest&pageSize=50")))
        #expect(users.items.allSatisfy { $0.joined != nil && !$0.name.isEmpty })
        let channels = try await server.people.channels("qa", .ar)
        #expect(channels.items.count == (try server.rows("/api/content/channels?q=qa&sort=newest&pageSize=50")))
        #expect(channels.items.allSatisfy { $0.created != nil && !$0.name.isEmpty })
        for user in users.items.prefix(2) {
            #expect(try await server.people.person(user.id, .en).whole != nil)
        }
        for channel in channels.items.prefix(2) {
            #expect(try await server.people.channel(channel.id, .en).owner != nil)
        }
        #expect(try await server.people.tiers(.ar).count == 3)
    }

    @Test func noErrorIsLostAndSwitchedOffJobsAreNotAnError() async throws {
        let server = try Server(.admin)
        let causes = try await server.work.causes(.en)
        #expect(causes.causes.count == (try server.rows("/api/errors/causes?limit=100", "causes")))
        #expect(causes.causes.allSatisfy { !$0.items.isEmpty && $0.lastSeen >= $0.firstSeen })
        await #expect(throws: CoreError.featureOff) { try await server.work.jobs(.en) }
    }

    @Test func everyQueueIsReadAndEachItemOpens() async throws {
        let server = try Server(.admin, withItems: true)
        for kind in AdminDecision.Kind.allCases {
            let list = try await server.decisions.list(kind, .ar)
            let expected = [.reports, .access, .messages, .kids].contains(kind) ? 1 : 0
            #expect(list.items.count == expected, "\(kind)")
            for item in list.items {
                let whole = try await server.decisions.detail(kind, item.ref, .en)
                #expect(whole.since != nil && !whole.answers.isEmpty, "\(kind)")
            }
        }
    }

    /// Somebody else was first: the server's code reaches the page, which then reads the item again.
    @Test(arguments: [
        (AdminDecision.Kind.reports, AdminAnswer.takeDown, "already_closed"),
        (.access, .decline, "tier_request_not_pending"),
    ]) func aSecondAnswerIsRefusedByName(_ kind: AdminDecision.Kind, _ answer: AdminAnswer, _ code: String) async throws {
        let decisions = try Server(.admin, withItems: true).decisions
        let item = try #require(try await decisions.list(kind, .en).items.first)
        let whole = try await decisions.detail(kind, item.ref, .en)
        await #expect(throws: AdminRefusal(code: code)) {
            try await decisions.decide(whole, answer, text: "Test", choice: nil)
        }
    }

    @Test func checksAlertsAndTheProfileAreRead() async throws {
        let server = try Server(.admin)
        #expect(try await server.checks.checks().map(\.kind) == AdminCheck.Kind.allCases)
        #expect(try await server.alerts.alerts(reviewsOnly: false).emails.count == AdminAlert.allCases.count)
        #expect(try await server.review.profile().permissions.isEmpty == false)
        for tab in ReviewTab.allCases {
            #expect(try await server.review.queue(tab, query: nil, cursor: nil).items.isEmpty)
        }
    }
}
