import Foundation

/// admin-api's Errors page (`/api/errors/causes`) and jobs dashboard (`/api/ops/jobs`). Child-safety work is left out by the
/// server for everybody but super admins.
public struct NativeAdminWork: AdminWorkServicing {
    private let adminAPI: URL
    private let http: AdminHTTP
    /// Causes read at once, the most the server gives.
    static let causeLimit = 100
    /// Jobs read of each state.
    static let jobLimit = 25

    public init(adminAPI: URL, accounts: any AccountServicing, session: URLSession = PrivateMediaSession.shared) {
        self.adminAPI = adminAPI
        http = AdminHTTP(accounts: accounts, session: session, namesRefusals: true)
    }

    // MARK: Causes

    struct CausePage: Decodable, Sendable {
        let causes: Kept<Cause>
        let total: Int
    }

    struct Cause: Decodable, Sendable {
        struct Item: Decodable, Sendable {
            let id: String
            let title: String
            let item_type: String?
            let item_id: String?

            /// What the site can give a title for.
            var named: String? {
                guard let item_type, let item_id, !item_id.isEmpty, ["video", "channel"].contains(item_type) else { return nil }
                return "\(item_type):\(item_id)"
            }
        }

        let group_id: String
        let cause_key: String?
        let app: String
        let title: String
        let reason: String?
        let source: String?
        let items: Int
        let retrying: Int
        let retryable: Int
        let occurrences: Int
        let first_seen: Date
        let last_seen: Date
        let preview: Kept<Item>
    }

    public func causes(_ language: AppLanguage) async throws -> AdminCauseList {
        let page = try AdminHTTP.decode(
            CausePage.self,
            try await http.send(
                "GET", adminAPI, "/api/errors/causes", query: [URLQueryItem(name: "limit", value: "\(Self.causeLimit)")]))
        let names = await names(page.causes.rows.flatMap(\.preview.rows))
        return AdminCauseList(causes: page.causes.rows.map { Self.cause($0, names) }, total: page.total)
    }

    private static func cause(_ row: Cause, _ names: [String: String]) -> AdminCause {
        AdminCause(
            group: row.group_id, cause: row.cause_key, title: row.title,
            reason: row.reason.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 },
            app: row.app, source: row.source ?? "other",
            items: row.preview.rows.map { item in
                if let name = item.named.flatMap({ names[$0] }) { return AdminCause.Item(id: item.id, name: name) }
                return AdminCause.Item(
                    id: item.id, name: item.item_id ?? item.title, kind: item.item_id == nil ? nil : item.item_type)
            }, count: row.items, retryable: row.retryable, retrying: row.retrying, times: row.occurrences,
            firstSeen: row.first_seen, lastSeen: row.last_seen)
    }

    private struct Names: Decodable, Sendable {
        struct Item: Decodable, Sendable { let title: String? }
        let items: [String: Item]
    }

    /// Titles of the videos and channels that stopped, by `<type>:<id>`; without them the list still says what failed. The
    /// server names nothing this account may not see.
    private func names(_ items: [Cause.Item]) async -> [String: String] {
        let named = Set(items.compactMap(\.named)).prefix(100).map { $0.split(separator: ":", maxSplits: 1).map(String.init) }
        guard !named.isEmpty,
            let data = try? await http.send(
                "POST", adminAPI, "/api/names", body: ["items": named.map { ["kind": $0[0], "id": $0[1]] }]),
            let names = try? AdminHTTP.decode(Names.self, data)
        else { return [:] }
        return names.items.compactMapValues(\.title)
    }

    private struct Queued: Decodable, Sendable { let queued: Int }

    private static func body(_ cause: AdminCause) -> [String: Any] {
        ["groupId": cause.group, "cause": cause.cause ?? NSNull()]
    }

    public func retry(_ cause: AdminCause) async throws -> Int {
        do {
            let data = try await http.send("POST", adminAPI, "/api/errors/causes/retry", body: Self.body(cause))
            return try AdminHTTP.decode(Queued.self, data).queued
        } catch let refusal as AdminRefusal where refusal.code == "conflict" {
            // Nothing is left to try, or nothing that this account may.
            throw AdminRefusal(code: "nothing_to_retry")
        }
    }

    public func close(_ cause: AdminCause) async throws {
        var body = Self.body(cause)
        body["status"] = "resolved"
        _ = try await http.send("PATCH", adminAPI, "/api/errors/causes", body: body)
    }

    // MARK: Jobs

    struct JobPage: Decodable, Sendable {
        let jobs: Kept<Job>
        let nextCursor: String?
        let total: Int?
    }

    struct Job: Decodable, Sendable {
        struct Item: Decodable, Sendable { let title: String? }
        struct Attempt: Decodable, Sendable { let lines: Kept<Line> }
        struct Line: Decodable, Sendable {
            let at: Double
            let code: String
            let phase: String?
            let reason: String?
            let progress: Double?
        }
        struct Actions: Decodable, Sendable {
            struct One: Decodable, Sendable {
                let allowed: Bool
                let why: String?
            }
            let retry: One
            let cancel: One
        }

        let id: String
        let pipeline: String
        let kind: String
        let item: Item?
        let channel: AdminNamed?
        let state: String
        let phase: String?
        let reason: String?
        let attempt: Int
        let maxAttempts: Int?
        let progress: Double?
        let updatedAt: Double
        let nextRunAt: Double?
        // Only of one job:
        let generation: Int?
        let revision: Int?
        let current: Attempt?
        let actions: Actions?
        let command: Command?
    }

    struct Command: Decodable, Sendable {
        let action: String
        let state: String
        let reason: String?

        var value: AdminJob.Command? {
            guard let action = AdminJob.Action(rawValue: action), let state = AdminJob.Command.State(rawValue: state)
            else { return nil }
            return AdminJob.Command(action: action, state: state, reason: reason)
        }
    }

    /// The states shown, what failed first; what is over is on the web.
    private static let states = ["failed", "dlq", "running", "queued", "waiting"]

    public func jobs(_ language: AppLanguage) async throws -> AdminJobList {
        let pages = try await withThrowingTaskGroup(of: (Int, JobPage).self) { group in
            for (index, state) in Self.states.enumerated() {
                group.addTask {
                    let query = [
                        URLQueryItem(name: "state", value: state), URLQueryItem(name: "limit", value: "\(Self.jobLimit)"),
                    ]
                    return (
                        index,
                        try AdminHTTP.decode(
                            JobPage.self, try await http.send("GET", adminAPI, "/api/ops/jobs", query: query))
                    )
                }
            }
            return try await group.reduce(into: [Int: JobPage]()) { $0[$1.0] = $1.1 }
        }
        let ordered = Self.states.indices.compactMap { pages[$0] }
        return AdminJobList(
            jobs: ordered.flatMap(\.jobs.rows).compactMap(Self.job),
            failed: ordered.prefix(2).reduce(0) { $0 + ($1.total ?? $1.jobs.rows.count) },
            hasMore: ordered.contains { $0.nextCursor != nil })
    }

    public func job(_ id: String, _ language: AppLanguage) async throws -> AdminJob {
        guard AdminJob.isValidID(id) else { throw CoreError.notFound }
        let row = try AdminHTTP.decode(Job.self, try await http.send("GET", adminAPI, "/api/ops/jobs/\(id)"))
        guard let job = Self.job(row) else { throw CoreError.decoding }
        return job
    }

    public func ask(_ action: AdminJob.Action, of job: AdminJob, key: String) async throws -> AdminJob.Command {
        guard AdminJob.isValidID(job.id) else { throw CoreError.notFound }
        let data: Data
        do {
            data = try await http.send(
                "POST", adminAPI, "/api/ops/jobs/\(job.id)/\(action.rawValue)",
                body: ["generation": job.generation, "revision": job.revision], headers: ["Idempotency-Key": key])
        } catch CoreError.featureOff {
            throw AdminRefusal(code: "job_actions_off")
        }
        guard let command = try AdminHTTP.decode(Command.self, data).value else { throw CoreError.decoding }
        return command
    }

    private static func date(_ milliseconds: Double) -> Date { Date(timeIntervalSince1970: milliseconds / 1000) }

    /// Nil for a state this app does not know.
    private static func job(_ row: Job) -> AdminJob? {
        guard let state = AdminJob.State(rawValue: row.state) else { return nil }
        var actions: Set<AdminJob.Action> = []
        if row.actions?.retry.allowed == true { actions.insert(.retry) }
        if row.actions?.cancel.allowed == true { actions.insert(.cancel) }
        // The one action that fits the state says why it is not there.
        let fitting = state.hasFailed ? row.actions?.retry : state.isOpen ? row.actions?.cancel : nil
        return AdminJob(
            id: row.id, pipeline: row.pipeline, kind: row.kind, title: row.item?.title, channel: row.channel?.name,
            state: state, phase: row.phase, reason: row.reason, attempt: row.attempt, attempts: row.maxAttempts,
            progress: state == .running ? row.progress.map { $0 / 100 } : nil, updatedAt: date(row.updatedAt),
            nextTry: state.isOpen ? row.nextRunAt.map(date) : nil,
            lines: (row.current?.lines.rows ?? []).enumerated().map { index, line in
                AdminJob.Line(
                    id: index, at: date(line.at), code: line.code, phase: line.phase, reason: line.reason,
                    progress: line.progress.map { $0 / 100 })
            }, generation: row.generation ?? 0, revision: row.revision ?? 0, actions: actions,
            blocked: fitting.flatMap { $0.allowed || $0.why == "state" ? nil : $0.why }, command: row.command?.value)
    }
}
