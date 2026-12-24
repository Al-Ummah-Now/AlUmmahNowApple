import Foundation
import Testing

@testable import AUNCoreBridge

/// The alert settings as admin-api keeps them: one switch per kind for the hourly email, one list for the cost emails.
struct AdminAlertServiceTests {
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [(String, NSDictionary?)] = []

        func add(_ request: URLRequest) {
            let body = try? JSONSerialization.jsonObject(with: StubURLProtocol.body(of: request)) as? NSDictionary
            lock.withLock { kept.append(("\(request.httpMethod ?? "") \(request.url?.path() ?? "")", body)) }
        }

        var all: [String] { lock.withLock { kept.map(\.0) } }
        var last: NSDictionary? { lock.withLock { kept.last?.1 } }
    }

    private func service(_ answers: [String: String], log: Log = Log()) -> NativeAdminAlerts {
        NativeAdminAlerts(
            adminAPI: URL(string: "https://admin.api.qa.alummahnow.net")!,
            accounts: FixtureAccountService(signedIn: [StudioAccount(id: "u1", displayName: "Admin")]),
            session: StubURLProtocol.session { request in
                log.add(request)
                guard let answer = answers[request.url?.path() ?? ""] else { return (403, [:], Data("{}".utf8)) }
                return (200, [:], Data(#"{"success":true,"result":\#(answer)}"#.utf8))
            })
    }

    private static let costs = #"{"kinds":["budget","digest"],"locale":"en","email":"a@example.org"}"#

    @Test func onlyWhatTheServerOffersIsThere() async throws {
        let log = Log()
        let found = try await service(
            [
                "/api/notifications":
                    #"{"email":{"reports":true,"approvals":false,"later":true},"push":{"site_down":true,"later":true},"items":[{"id":1}],"unread":1}"#
            ],
            log: log
        ).alerts(reviewsOnly: false)
        #expect(found == AdminAlerts(emails: [.reports: true, .approvals: false], pushes: [.siteDown: true]))
        #expect(log.all == ["GET /api/notifications"], "who may not see the costs is not asked about them")
    }

    @Test func costsHaveTheirOwnEmails() async throws {
        let found = try await service([
            "/api/notifications": #"{"email":{"costs":true},"items":[],"unread":0}"#, "/api/costs/subscriptions/me": Self.costs,
        ]).alerts(reviewsOnly: false)
        #expect(found.emails == [.costs: true, .costDigest: true, .costCapacity: false])
        #expect(found.pushes.isEmpty, "a server without the app's alerts offers none")
    }

    /// Whoever only reviews may not open the other route.
    @Test func theAppsAlertsAreReadAndSetWhereThisPersonMay() async throws {
        let log = Log()
        let service = service(
            [
                "/api/review/alerts/app": #"{"push":{"review_waiting":true,"review_decided":false}}"#,
                "/api/notifications/push": #"{"ok":true}"#,
            ], log: log)
        let found = try await service.alerts(reviewsOnly: true)
        #expect(found == AdminAlerts(pushes: [.reviewWaiting: true, .reviewDecided: false]))
        try await service.set(.reviewDecided, isOn: true, reviewsOnly: true)
        #expect(log.last == ["kind": "review_decided", "enabled": true])
        try await service.set(.siteDown, isOn: false, reviewsOnly: false)
        #expect(log.last == ["kind": "site_down", "enabled": false])
        #expect(
            log.all == ["GET /api/review/alerts/app", "PUT /api/review/alerts/app", "PUT /api/notifications/push"])
    }

    @Test func aSwitchOfTheHourlyEmail() async throws {
        let log = Log()
        try await service(["/api/notifications/email": #"{"ok":true}"#], log: log).set(.reports, isOn: true, .ar)
        #expect(log.all == ["PUT /api/notifications/email"])
        #expect(log.last == ["category": "reports", "enabled": true, "locale": "ar"])
    }

    /// The server replaces the list, so the kinds this app does not show have to go along.
    @Test func aCostEmailKeepsTheOthers() async throws {
        let log = Log()
        let service = service(["/api/costs/subscriptions/me": Self.costs], log: log)
        try await service.set(.costCapacity, isOn: true, .en)
        #expect(log.last == ["kinds": ["budget", "digest", "capacity"], "locale": "en"])
        try await service.set(.costDigest, isOn: false, .en)
        #expect(log.last == ["kinds": ["budget"], "locale": "en"])
    }
}
