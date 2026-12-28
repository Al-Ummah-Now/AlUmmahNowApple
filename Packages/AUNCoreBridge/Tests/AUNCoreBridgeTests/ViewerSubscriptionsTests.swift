import Foundation
import Testing

@testable import AUNCoreBridge

/// The Subscriptions page's row and All subscriptions against the server's own answers.
struct ViewerSubscriptionsTests {
    private struct SignedIn: AuthSessionProviding {
        func accessToken() async throws -> String? { "tok_viewer" }
        func currentUserID() async throws -> String? { "user-1" }
    }
    private struct Guest: AuthSessionProviding {
        func accessToken() async throws -> String? { nil }
        func currentUserID() async throws -> String? { nil }
    }

    private typealias Log = ViewerActionsServiceTests.Log

    private func service(
        _ log: Log, auth: any AuthSessionProviding = SignedIn(), _ reply: @escaping @Sendable (String) -> (Int, String)
    ) throws -> NativeSubscriptionFeed {
        let session = StubURLProtocol.session { request in
            log.add(request)
            let (status, body) = reply(log.lines.last ?? "")
            return (status, [:], Data(body.utf8))
        }
        return NativeSubscriptionFeed(
            baseURL: try #require(URL(string: "https://api.example.test")), auth: auth, session: session)
    }

    /// The menu route's paged answer: an optional field is left out, never null.
    private static let rowAnswer = #"""
        {"success":true,"data":[
          {"id":"live1","name":"Quran Daily","nameLocalized":{"ar":"القرآن يوميًا"},"avatarUrl":"https://cdn.example.test/a.jpg","handle":"quran",
           "isLive":true,"hasNew":false},
          {"id":"new1","name":"Garden Notes","isLive":false,"hasNew":true},
          {"id":"bare","name":"","handle":"bare","isLive":false,"hasNew":false}
        ],"total":42,"page":1,"pageSize":30,"hasMore":true}
        """#

    @Test func theRowKeepsTheServersOrderAndMarks() async throws {
        let log = Log()
        let page = try await service(log) { _ in (200, Self.rowAnswer) }.row(page: 1)
        #expect(log.lines == ["GET /api/profile/subscriptions/menu?page=1&pageSize=30"])
        #expect(log.bearers == ["Bearer tok_viewer"])
        #expect(page.data.map(\.id) == ["live1", "new1", "bare"])
        #expect(page.data.map(\.isLive) == [true, false, false])
        #expect(page.data.map(\.hasNew) == [false, true, false])
        #expect(page.total == 42)
        #expect(page.hasMore)
    }

    @Test func aNameIsInTheReadersLanguageElseTheChannelsElseItsHandle() async throws {
        let channels = try await service(Log()) { _ in (200, Self.rowAnswer) }.row(page: 1).data
        #expect(channels.map { $0.displayName(.ar) } == ["القرآن يوميًا", "Garden Notes", "@bare"])
        #expect(channels.map { $0.displayName(.en) } == ["Quran Daily", "Garden Notes", "@bare"])
        #expect(channels.map(\.avatarURL?.lastPathComponent) == ["a.jpg", nil, nil])
    }

    /// A server without pages answers the side menu's eight channels, without `hasMore`.
    @Test func anOlderServersAnswerIsTheOnlyPage() async throws {
        let page = try await service(Log()) { _ in
            (200, #"{"success":true,"data":[{"id":"a","name":"A","isLive":false,"hasNew":false}],"total":12}"#)
        }.row(page: 1)
        #expect(page.data.count == 1)
        #expect(page.total == 12)
        #expect(!page.hasMore)
    }

    @Test func anOddPictureLeavesTheChannelInTheRow() async throws {
        let page = try await service(Log()) { _ in
            (200, #"{"success":true,"data":[{"id":"a","name":"A","avatarUrl":"","isLive":false,"hasNew":false}],"total":1}"#)
        }.row(page: 1)
        #expect(page.data.first?.avatarURL == nil)
        #expect(page.data.first?.id == "a")
    }

    @Test func aFailedRowIsAnErrorAndAGuestAsksForNothing() async throws {
        let log = Log()
        let failing = try service(log) { _ in (503, #"{"success":false,"error":"index_unavailable","code":"index_unavailable"}"#)
        }
        await #expect(throws: (any Error).self) { try await failing.row(page: 1) }
        let guest = try service(log, auth: Guest()) { _ in (200, Self.rowAnswer) }
        await #expect(throws: CoreError.signInRequired) { try await guest.row(page: 1) }
        #expect(log.lines.count == 1)
    }

    private static let listAnswer = #"""
        {"success":true,"data":[{"id":"ch1","name":"Garden Notes","subscribersCount":1200,"isVerified":true,
          "latestVideoAt":"2026-12-20T10:00:00.000Z","isLive":false,"hasNew":true}],
         "total":25,"page":1,"pageSize":24,"counts":{"all":40,"new":25,"live":2}}
        """#

    @Test func allSubscriptionsAreSearchedFilteredAndOrderedByTheServer() async throws {
        let log = Log()
        var query = SubscribedChannelsQuery()
        query.text = "gar"
        query.filter = .new
        query.sort = .name
        query.language = .ar
        let page = try await service(log) { _ in (200, Self.listAnswer) }.channels(query, page: 1)
        #expect(log.lines == ["GET /api/profile/subscriptions?sort=name&lang=ar&filter=new&q=gar&page=1&pageSize=24"])
        #expect(page.counts == .init(all: 40, new: 25, live: 2))
        #expect(page.nextPage == 2)
        #expect(page.data.first?.latestVideoAt?.value != nil)
        #expect(page.data.first?.subscribersCount == 1200)
    }

    /// The answer of a server that only has the plain list has no counts; one that cannot read it is an error.
    @Test func aPlainListHasNoCountsAndAnUnreadableOneFails() async throws {
        let plain = try await service(Log()) { _ in (200, #"{"data":[{"id":"ch1","name":"A"}],"total":1,"page":1,"pageSize":24}"#)
        }
        .channels(.init(), page: 1)
        #expect(plain.data.map(\.id) == ["ch1"])
        #expect(plain.counts == nil)
        let failing = try service(Log()) { _ in
            (503, #"{"success":false,"error":"index_unavailable","code":"index_unavailable"}"#)
        }
        await #expect(throws: (any Error).self) { try await failing.channels(.init(), page: 1) }
    }

    @Test func aPageCanBeShortAndAnotherStillFollows() async throws {
        let page = try await service(Log()) { _ in
            (200, #"{"success":true,"data":[{"id":"ch1","name":"A","latestVideoAt":null}],"total":49,"page":2,"pageSize":24}"#)
        }.channels(.init(), page: 2)
        #expect(page.nextPage == 3)
        #expect(page.data.first?.latestVideoAt?.value == nil)
    }

    /// Undo ends what the unsubscribe did: the same subscribers, and the bell they had.
    @Test func undoSubscribesTheSameOnesAgainWithTheirBell() async throws {
        let log = Log()
        let acting = Acting()
        let session = StubURLProtocol.session { request in
            log.add(request)
            acting.add(request.value(forHTTPHeaderField: "channelId"))
            let answer =
                #"{"success":true,"result":{"channelId":"ch1","isSubscribed":false,"subscriberCount":9,"unsubscribed":["me","mine"],"bell":"all"}}"#
            return (200, [:], Data((request.httpMethod == "DELETE" ? answer : #"{"success":true}"#).utf8))
        }
        let service = NativeSubscriptionFeed(
            baseURL: try #require(URL(string: "https://api.example.test")), auth: SignedIn(), session: session)
        let ended = try await service.unsubscribe(channelID: "ch1")
        #expect(ended == EndedSubscription(channelID: "ch1", channels: ["mine"], asViewer: true, bell: .all))
        try await service.resubscribe(ended)
        #expect(
            log.lines == [
                "DELETE /api/channels/ch1/subscriptions?scope=all", "POST /api/channels/ch1/subscriptions",
                "POST /api/channels/ch1/subscriptions", "PUT /api/notifications/channels/ch1/bell",
            ])
        #expect(acting.values == [nil, nil, "mine", nil])
        #expect(log.bodies[3]?["bell"] as? String == "all")
    }

    private final class Acting: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [String?] = []
        func add(_ value: String?) { lock.withLock { all.append(value) } }
        var values: [String?] { lock.withLock { all } }
    }

    /// An older server does not say who was subscribed: Undo subscribes the viewer.
    @Test func undoOnAnOlderServerSubscribesTheViewer() async throws {
        let log = Log()
        let service = try service(log) { _ in
            (200, #"{"success":true,"result":{"channelId":"ch1","isSubscribed":false,"subscriberCount":9}}"#)
        }
        try await service.resubscribe(service.unsubscribe(channelID: "ch1"))
        #expect(log.lines == ["DELETE /api/channels/ch1/subscriptions?scope=all", "POST /api/channels/ch1/subscriptions"])
    }

    @Test func aVisitAndAnUnsubscribeAreSentAsTheWebsiteSendsThem() async throws {
        let log = Log()
        let service = try service(log) { _ in (200, #"{"success":true}"#) }
        try await service.markVisited(channelID: "ch1")
        try await service.markAllVisited()
        _ = try await service.unsubscribe(channelID: "ch1")
        await #expect(throws: CoreError.notFound) { try await service.unsubscribe(channelID: "../x") }
        #expect(
            log.lines == [
                "POST /api/profile/subscriptions/visits", "POST /api/profile/subscriptions/visits",
                "DELETE /api/channels/ch1/subscriptions?scope=all",
            ])
        try #require(log.bodies.count >= 2)
        #expect(log.bodies[0]?["target"] as? String == "channel")
        #expect(log.bodies[0]?["channelId"] as? String == "ch1")
        #expect(log.bodies[1]?["target"] as? String == "all")
        #expect(log.bodies[1]?["channelId"] == nil)
    }
}
