import Foundation
import Testing

@testable import AUNCoreBridge

/// `GET /api/widgets/summary`: `admin-summary*.json` are answers of admin-api's own code over made-up rows.
struct AdminFigureServiceTests {
    private let admin = URL(string: "https://admin.api.qa.alummahnow.net")!
    private let now = Date(timeIntervalSince1970: 1_798_041_600)

    private func recorded(_ name: String = "admin-summary") throws -> Data {
        try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json")))
    }

    private func figures(_ name: String = "admin-summary", _ language: AppLanguage = .en) throws -> AdminFigures {
        try AdminHTTP.decode(AdminSummary.self, recorded(name)).figures(language, now: now)
    }

    private func figures(json: String) throws -> AdminFigures {
        try AdminHTTP.decode(AdminSummary.self, Data(#"{"success":true,"result":\#(json)}"#.utf8)).figures(.en, now: now)
    }

    private func service(_ handler: @escaping StubURLProtocol.Handler) -> NativeAdminFigures {
        NativeAdminFigures(
            adminAPI: admin, accounts: FixtureAccountService(signedIn: [StudioAccount(id: "u1", displayName: "Admin")]),
            session: StubURLProtocol.session(handler: handler))
    }

    @Test func everySectionOfTheServerIsRead() throws {
        let all = try figures()
        // The newest of the sections, not the moment of reading.
        #expect(all.asOf == now.addingTimeInterval(-3600))
        let waiting = try #require(all.waiting.value)
        #expect(waiting.count == 8)
        #expect(waiting.first { $0.kind == .reports }?.count == 2)
        #expect(waiting.first { $0.kind == .reports }?.oldest == Date(timeIntervalSince1970: 1_797_760_800))
        #expect(waiting.first { $0.kind == .reviews }?.overdue == 1)
        #expect(waiting.first { $0.kind == .jobs }?.count == 3)

        let users = try #require(all.users.value)
        #expect((users.total, users.creators, users.withoutTier) == (4, 4, 1))
        #expect((users.joined.counts.count, users.joined.today) == (7, 1))
        #expect(users.joined.change(7) == -0.5)

        #expect(try #require(all.visits.value).devices == [AdminShare(id: "phone", amount: 10)])
        #expect(all.visits.value?.visits.change(7) == nil, "nothing to compare with")
        #expect(all.views.value?.top.first?.change == 1)

        let costs = try #require(all.costs.value)
        #expect((costs.monthToDate, costs.projected, costs.budget) == (3.65, 5, nil))
        #expect((costs.days.counts.count, costs.meters.count, costs.isOver) == (23, 33, false))

        let playback = try #require(all.playback.value)
        #expect((playback.plays.today, playback.watchSeconds, playback.startSeconds) == (10, 600, 0.8))
        #expect(abs(try #require(playback.plays.change(7)) - 0.2) < 0.001)

        #expect(all.content.value?.storageBytes == 200)
        #expect(all.content.value?.added.today == 2)
        #expect(all.newsletter.value?.arabic == 1)
        #expect(all.jobs.value?.failed == 3)
        #expect(all.jobs.value?.done.count == 24)
    }

    @Test func theSiteAndTheStreamsAreRead() throws {
        let all = try figures()
        let site = try #require(all.site.value)
        #expect((site.parts.count, site.working, site.uptime, site.days.count) == (2, 1, 0.9, 90))
        #expect(site.incidents.map(\.title) == ["Slow videos"])
        #expect(try figures("admin-summary", .ar).site.value?.incidents.map(\.title) == ["بطء في المرئيات"])

        let live = try #require(all.live.value)
        #expect((live.total, live.watching) == (2, 12))
        #expect(live.onAir.map(\.title) == ["Friday sermon", nil])
        #expect(live.finished.first?.endedAt?.timeIntervalSince(try #require(live.finished.first).startedAt) == 3600)
    }

    @Test func aModeratorIsToldWhatIsNotTheirs() throws {
        let all = try figures("admin-summary-moderator")
        for isForbidden in [
            all.costs.isForbidden, all.playback.isForbidden, all.site.isForbidden, all.jobs.isForbidden,
            all.newsletter.isForbidden,
        ] { #expect(isForbidden) }
        #expect(all.waiting.value?.map(\.kind) == [.reports, .reviews, .signals])
        #expect(all.users.value != nil)
        #expect(all.content.value != nil && all.content.value?.storageBytes == nil)
    }

    /// One section this version cannot read never takes the others with it, and is never shown as zero.
    @Test func aBrokenSectionIsUnavailableAlone() throws {
        let all = try figures(
            json: """
                {"users":{"state":"ok","total":"many"},"live":{"state":"unavailable","code":"failed"},"jobs":{"state":"new"},
                "attention":{"state":"ok","rows":[{"kind":"kids","count":1000,"more":true,"oldest":"2026-12-20 10:00:00"},
                {"kind":"appeals","count":1,"oldest":"yesterday"},{"kind":"categories","count":2,"oldest":null},
                {"kind":"later","count":9,"oldest":null}]}}
                """)
        #expect(all.users.isUnavailable && all.live.isUnavailable && all.jobs.isUnavailable && all.costs.isUnavailable)
        let waiting = try #require(all.waiting.value)
        #expect(waiting.map(\.kind) == [.kids, .appeals, .categories])
        #expect(waiting[0].hasMore)
        #expect(waiting[0].oldest == Date(timeIntervalSince1970: 1_797_760_800))
        #expect(waiting[1].oldest == nil)
    }

    @Test func aStateThisVersionDoesNotKnowIsNotCalledWorking() throws {
        let all = try figures(
            json: """
                {"health":{"state":"ok","components":[{"id":"x","en":"X","ar":"س","state":"on fire","latencyMs":null}],
                "incidents":[],"uptime":null,"daily":[]}}
                """)
        #expect(all.site.value?.working == 0)
    }

    @Test func theFirstPageIsOneRequest() async throws {
        let data = try recorded()
        let asked = Asked()
        let service = service { request in
            #expect(request.url?.path == "/api/widgets/summary")
            #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
            asked.add(request)
            return (200, [:], data)
        }
        _ = try await service.overview(.en)
        #expect(asked.all == ["attention=1&costs=1&health=1&jobs=1&live=1&users=30&videos=30&visits=30"])
    }

    @Test func aPeriodAsksForTheDaysBeforeIt() async throws {
        let data = try recorded()
        let asked = Asked()
        let service = service { request in
            asked.add(request)
            // The days before are a help: without them the page still has its figures.
            return request.url?.query == "visits=90" ? (500, [:], Data()) : (200, [:], data)
        }
        #expect(try await service.figures(.visits, days: 7, .en).visits.value?.visits.counts.count == 7)
        _ = try await service.figures(.views, days: 90, .en)
        _ = try await service.figures(.costs, days: 7, .en)
        _ = try await service.figures(.content, days: 30, .en)
        #expect(asked.all == ["visits=7", "visits=90", "videos=90", "cloud=1&costs=1", "content=30"])
    }

    /// One request a period, and one more for the days before the curves.
    @Test func allWidgetsTogetherAskOnceAPeriod() async throws {
        let data = try recorded()
        let asked = Asked()
        let service = service { request in
            asked.add(request)
            return request.url?.query == "visits=90" ? (500, [:], Data()) : (200, [:], data)
        }
        let answers = try await service.widgets([7: [.visits, .users], 30: [.costs, .cloud, .attention]], .en)
        #expect(Set(answers.keys) == [7, 30])
        #expect(asked.all.sorted() == ["attention=1&cloud=1&costs=1", "users=7&visits=7", "visits=90"])
        let longer = Asked()
        let answering = self.service { request in
            longer.add(request)
            return (200, [:], data)
        }
        _ = try await answering.widgets([7: [.visits], 90: [.visits]], .en)
        #expect(longer.all.sorted() == ["visits=7", "visits=90"], "the 90 days are asked for already")
        let failing = self.service { _ in (503, [:], Data()) }
        await #expect(throws: CoreError.http(status: 503)) { try await failing.widgets([30: [.costs]], .en) }
    }

    /// A step-up answer is a 401 as well: it must not sign the person out.
    @Test func aSignInThatIsTooOldIsNotASignOut() {
        let http = AdminHTTP(accounts: FixtureAccountService(), session: .shared)
        func failure(_ status: Int, _ body: String) -> any Error { http.failure(status: status, data: Data(body.utf8)) }
        #expect(
            failure(401, #"{"success":false,"error":"x","code":"step_up_required","max_age":900}"#) as? ReviewError
                == .stepUpRequired)
        #expect(failure(401, #"{"success":false,"error":"Unauthorized"}"#) as? CoreError == .signInRequired)
        #expect(failure(403, "{}") as? CoreError == .forbidden)
        #expect(failure(503, "<html>") as? CoreError == .http(status: 503))
    }

    private final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var queries: [String] = []
        var all: [String] { lock.withLock { queries } }
        func add(_ request: URLRequest) { lock.withLock { queries.append(request.url?.query ?? "") } }
    }
}

extension AdminPart {
    var isForbidden: Bool { if case .forbidden = self { true } else { false } }
    fileprivate var isUnavailable: Bool { if case .unavailable = self { true } else { false } }
}
