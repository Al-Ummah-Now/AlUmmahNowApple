import Foundation
import Testing

@testable import AUNCoreBridge

/// The Errors page and the jobs dashboard as admin-api sends them, over made-up rows.
struct AdminWorkServiceTests {
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [URLRequest] = []

        func add(_ request: URLRequest) { lock.withLock { kept.append(request) } }

        var all: [URLRequest] { lock.withLock { kept } }

        func body(_ path: String) -> [String: Any]? {
            guard let request = all.first(where: { $0.url?.path() == path }) else { return nil }
            return (try? JSONSerialization.jsonObject(with: StubURLProtocol.body(of: request))) as? [String: Any]
        }
    }

    private let admin = URL(string: "https://admin.api.qa.alummahnow.net")!

    /// Answers by `<path>` or `<path>?state=<state>`; anything else is a 404. An answer with a status is a refusal.
    private func service(_ answers: [String: String], refusals: [String: (Int, String)] = [:], log: Log = Log())
        -> NativeAdminWork
    {
        NativeAdminWork(
            adminAPI: admin, accounts: FixtureAccountService(signedIn: [StudioAccount(id: "u1", displayName: "Admin")]),
            session: StubURLProtocol.session { request in
                log.add(request)
                let path = request.url?.path() ?? ""
                if let (status, code) = refusals[path] {
                    return (status, [:], Data(#"{"success":false,"error":"\#(code)","code":"\#(code)"}"#.utf8))
                }
                let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }
                let state = items?.first { $0.name == "state" }?.value
                guard let answer = answers[state.map { "\(path)?state=\($0)" } ?? path] else {
                    return (404, [:], Data("{}".utf8))
                }
                return (200, [:], Data(#"{"success":true,"result":\#(answer)}"#.utf8))
            })
    }

    // MARK: Causes

    private static let cause = """
        {"group_id":"g1","cause_key":"k1","app":"processor","title":"Caption job failed","reason":" ","source":"queue",
        "items":3,"retrying":1,"retryable":2,"occurrences":9,"first_seen":"2026-12-22T09:00:00.000Z",
        "last_seen":"2026-12-24T09:00:00.000Z","preview":[
        {"id":"a1","title":"Caption job failed","item_type":"video","item_id":"v1"},
        {"id":"a2","title":"Caption job failed","item_type":"video","item_id":"v2"},
        {"id":"a3","title":"A nightly run","item_type":null,"item_id":null}]}
        """

    @Test func aCauseNamesWhatItStopped() async throws {
        let log = Log()
        let list = try await service(
            [
                "/api/errors/causes": #"{"causes":[\#(Self.cause),{"title":"broken"}],"total":12}"#,
                "/api/names": #"{"users":{},"items":{"video:v1":{"title":"A walk"},"video:v2":{"title":null}}}"#,
            ], log: log
        ).causes(.en)
        // A row that cannot be read hides none of the others.
        #expect((list.causes.count, list.total) == (1, 12))
        let cause = try #require(list.causes.first)
        #expect((cause.id, cause.count, cause.retryable, cause.retrying) == ("g1-k1", 3, 2, 1))
        #expect(cause.reason == nil, "blank words are no reason")
        // A title the server withholds is not replaced by a guess: the ID stays.
        #expect(cause.items.map(\.name) == ["A walk", "v2", "A nightly run"])
        #expect(cause.items.map(\.kind) == [nil, "video", nil])
        let asked = log.body("/api/names")?["items"] as? [[String: String]]
        #expect(Set(asked?.compactMap { $0["id"] } ?? []) == ["v1", "v2"])
    }

    @Test func withoutNamesTheListStillSaysWhatFailed() async throws {
        let list = try await service(["/api/errors/causes": #"{"causes":[\#(Self.cause)],"total":1}"#]).causes(.ar)
        #expect(list.causes.first?.items.first?.name == "v1")
    }

    private func cause(_ key: String? = "k1") -> AdminCause {
        AdminCause(
            group: "g1", cause: key, title: "t", reason: nil, app: "web", source: "queue", items: [], count: 2, retryable: 2,
            times: 1, firstSeen: .now, lastSeen: .now)
    }

    @Test func aRetryIsAboutTheWholeCause() async throws {
        let log = Log()
        let queued = try await service(["/api/errors/causes/retry": #"{"queued":2,"causes":[]}"#], log: log).retry(cause())
        #expect(queued == 2)
        #expect(log.body("/api/errors/causes/retry") as? [String: String] == ["groupId": "g1", "cause": "k1"])
    }

    @Test func nothingLeftToTryIsNotAConflict() async throws {
        await #expect(throws: AdminRefusal(code: "nothing_to_retry")) {
            try await service([:], refusals: ["/api/errors/causes/retry": (409, "conflict")]).retry(cause())
        }
    }

    @Test func fixedClosesTheUnsortedOnesToo() async throws {
        let log = Log()
        try await service(["/api/errors/causes": "{}"], log: log).close(cause(nil))
        #expect(log.all.first?.httpMethod == "PATCH")
        let body = try #require(log.body("/api/errors/causes"))
        #expect(body["cause"] is NSNull)
        #expect(body["status"] as? String == "resolved")
    }

    // MARK: Jobs

    private static func job(_ id: String, _ state: String, more: String = "") -> String {
        #"{"id":"\#(id)","pipeline":"media","kind":"transcode","item":{"type":"video","id":"v","title":"A walk"},"#
            + #""channel":{"id":"c","name":"Paths"},"state":"\#(state)","phase":null,"reason":null,"attempt":2,"#
            + #""maxAttempts":3,"progress":40,"updatedAt":1797930000000\#(more)}"#
    }

    @Test func whatFailedComesFirst() async throws {
        let jobs = "/api/ops/jobs?state="
        let none = #"{"jobs":[],"nextCursor":null,"total":0}"#
        let list = try await service([
            jobs + "failed": #"{"jobs":[\#(Self.job("transcode:1", "failed")),{}],"nextCursor":"n","total":40}"#,
            jobs + "dlq": #"{"jobs":[\#(Self.job("transcode:2", "dlq"))],"nextCursor":null,"total":2}"#,
            jobs + "running": #"{"jobs":[\#(Self.job("transcode:3", "running"))],"nextCursor":null,"total":1}"#,
            jobs + "queued": none, jobs + "waiting": none,
        ]).jobs(.en)
        #expect(list.jobs.map(\.id) == ["transcode:1", "transcode:2", "transcode:3"])
        #expect((list.failed, list.hasMore) == (42, true))
        #expect(list.jobs.map(\.progress) == [nil, nil, 0.4], "only what runs has got somewhere")
    }

    /// Half a list would look like all there is.
    @Test func oneStateThatCannotBeReadFailsTheList() async {
        await #expect(throws: CoreError.notFound) {
            try await service(["/api/ops/jobs?state=failed": #"{"jobs":[],"nextCursor":null,"total":0}"#]).jobs(.en)
        }
    }

    private static let actions =
        #","generation":4,"revision":7,"actions":{"retry":{"allowed":true,"why":null},"#
        + #""cancel":{"allowed":false,"why":"state"}},"command":null,"current":{"lines":["#
        + #"{"at":1797930000000,"code":"started"},{"at":1797930001000,"code":"failed","reason":"timeout"}]}"#

    @Test func aJobIsAskedAboutTheStateThatWasRead() async throws {
        let log = Log()
        let service = service(
            [
                "/api/ops/jobs/transcode:1": Self.job("transcode:1", "failed", more: Self.actions),
                "/api/ops/jobs/transcode:1/retry": #"{"id":"x","action":"retry","state":"queued","reason":null}"#,
            ], log: log)
        let job = try await service.job("transcode:1", .en)
        #expect((job.actions, job.blocked) == ([.retry], nil))
        #expect(job.lines.map(\.code) == ["started", "failed"])
        #expect(job.lines.last?.reason == "timeout")
        let command = try await service.ask(.retry, of: job, key: "one")
        #expect(command.isUnderWay)
        #expect(log.body("/api/ops/jobs/transcode:1/retry") as? [String: Int] == ["generation": 4, "revision": 7])
        #expect(log.all.last?.value(forHTTPHeaderField: "Idempotency-Key") == "one")
    }

    /// The jobs page has its own switch on the server, and its answers another one.
    @Test func jobsThatAreSwitchedOffSaySo() async throws {
        let list = service([:], refusals: ["/api/ops/jobs": (404, "feature_off")])
        await #expect(throws: CoreError.featureOff) { try await list.jobs(.en) }
        let service = service(
            ["/api/ops/jobs/x:1": Self.job("x:1", "failed", more: Self.actions)],
            refusals: ["/api/ops/jobs/x:1/retry": (404, "feature_off")])
        let job = try await service.job("x:1", .en)
        await #expect(throws: AdminRefusal(code: "job_actions_off")) { try await service.ask(.retry, of: job, key: "one") }
    }

    @Test func aJobSaysWhyNothingCanBeDone() async throws {
        let off =
            #","actions":{"retry":{"allowed":false,"why":"pipeline_off"},"cancel":{"allowed":false,"why":"state"}}"#
        let job = try await service(["/api/ops/jobs/x:1": Self.job("x:1", "dlq", more: off)]).job("x:1", .en)
        #expect((job.actions, job.blocked) == ([], "pipeline_off"))
    }

    @Test(arguments: ["../me", "a/b", "", "..", "a?b", "a b"]) func anIDIsNeverAPath(_ id: String) async {
        let log = Log()
        await #expect(throws: CoreError.notFound) { try await service([:], log: log).job(id, .en) }
        #expect(log.all.isEmpty)
    }
}
