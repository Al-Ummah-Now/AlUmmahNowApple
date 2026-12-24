import Foundation

/// A reason things fail, with everything it stopped. A class, because a view holds one.
public final class AdminCause: Sendable, Identifiable {
    /// Something that stopped: its name, or what the server calls it.
    public struct Item: Sendable, Identifiable {
        public var id: String
        public var name: String
        /// `video`, `channel`: what `name` is of; nil when the name says it.
        public var kind: String?
    }

    /// `<group>-<cause>`, safe in a link.
    public var id: String { "\(group)-\(cause ?? "none")" }
    public let group: String
    /// Nil for items the site has not sorted yet.
    public let cause: String?
    /// As the part that failed wrote them, in English; the strings know the usual ones.
    public let title: String
    public let reason: String?
    /// `web`, `processor`: named in the strings as `admin.part.<app>`.
    public let app: String
    /// `queue`, `email`: what kind of work failed, where the reason says nothing.
    public let source: String
    public let items: [Item]
    public let count: Int
    public let retryable: Int
    /// Being tried again now.
    public let retrying: Int
    public let times: Int
    public let firstSeen: Date
    public let lastSeen: Date

    public init(
        group: String, cause: String?, title: String, reason: String?, app: String, source: String, items: [Item],
        count: Int, retryable: Int, retrying: Int = 0, times: Int, firstSeen: Date, lastSeen: Date
    ) {
        self.group = group
        self.cause = cause
        self.title = title
        self.reason = reason
        self.app = app
        self.source = source
        self.items = items
        self.count = count
        self.retryable = retryable
        self.retrying = retrying
        self.times = times
        self.firstSeen = firstSeen
        self.lastSeen = lastSeen
    }
}

public struct AdminCauseList: Sendable {
    public var causes: [AdminCause]
    /// How many there are, listed or not.
    public var total: Int

    public init(causes: [AdminCause], total: Int) {
        self.causes = causes
        self.total = total
    }
}

/// A job of the site's own machinery.
public final class AdminJob: Sendable, Identifiable {
    public enum State: String, CaseIterable, Sendable {
        case failed, dlq, running, cancelling, queued, retrying, waiting, succeeded, skipped, cancelled

        public var hasFailed: Bool { self == .failed || self == .dlq }
        public var isOpen: Bool { [.running, .cancelling, .queued, .retrying, .waiting].contains(self) }
    }

    /// A step of the log, as codes the strings have words for.
    public struct Line: Sendable, Identifiable {
        public var id: Int
        public var at: Date
        public var code: String
        public var phase: String?
        public var reason: String?
        public var progress: Double?
    }

    public enum Action: String, CaseIterable, Sendable { case retry, cancel }

    /// Retry or Stop as somebody asked for it: the site carries it out a moment later.
    public struct Command: Sendable {
        public enum State: String, Sendable { case queued, running, done, rejected, failed }

        public var action: Action
        public var state: State
        public var reason: String?

        public init(action: Action, state: State, reason: String? = nil) {
            self.action = action
            self.state = state
            self.reason = reason
        }

        public var isUnderWay: Bool { state == .queued || state == .running }
    }

    public let id: String
    /// `media`, `captions`: named in the strings as `admin.pipeline.<id>`.
    public let pipeline: String
    /// `transcode`, `channel.purge`: named as `admin.jobKind.<code>`.
    public let kind: String
    /// What it works on; nil when that has no name.
    public let title: String?
    public let channel: String?
    public let state: State
    public let phase: String?
    public let reason: String?
    /// 0 before the first try.
    public let attempt: Int
    public let attempts: Int?
    /// 0–1 while it runs.
    public let progress: Double?
    public let updatedAt: Date
    public let nextTry: Date?
    public let lines: [Line]
    /// Which run and which state of it was read: an answer about an older one is refused.
    public let generation: Int
    public let revision: Int
    /// What may be done to it here; empty in lists.
    public let actions: Set<Action>
    /// Why the action that fits its state is not there: `admin.job.why.<code>`.
    public let blocked: String?
    public let command: Command?

    init(
        id: String, pipeline: String, kind: String, title: String?, channel: String?, state: State, phase: String? = nil,
        reason: String? = nil, attempt: Int = 1, attempts: Int? = 3, progress: Double? = nil, updatedAt: Date,
        nextTry: Date? = nil, lines: [Line] = [], generation: Int = 1, revision: Int = 1, actions: Set<Action> = [],
        blocked: String? = nil, command: Command? = nil
    ) {
        self.id = id
        self.pipeline = pipeline
        self.kind = kind
        self.title = title
        self.channel = channel
        self.state = state
        self.phase = phase
        self.reason = reason
        self.attempt = attempt
        self.attempts = attempts
        self.progress = progress
        self.updatedAt = updatedAt
        self.nextTry = nextTry
        self.lines = lines
        self.generation = generation
        self.revision = revision
        self.actions = actions
        self.blocked = blocked
        self.command = command
    }

    /// `<source>:<its own ID>`, as the server checks them. An ID arrives from links too, and becomes a step of a path.
    public static func isValidID(_ id: String) -> Bool {
        (1...200).contains(id.utf8.count) && id != "." && id != ".."
            && id.unicodeScalars.allSatisfy {
                $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "_.:@|-".unicodeScalars.contains($0))
            }
    }
}

public struct AdminJobList: Sendable {
    /// What failed first, then what runs and waits.
    public var jobs: [AdminJob]
    public var failed: Int
    public var hasMore: Bool

    public init(jobs: [AdminJob], failed: Int, hasMore: Bool) {
        self.jobs = jobs
        self.failed = failed
        self.hasMore = hasMore
    }
}

/// What failed, and the site's jobs.
public protocol AdminWorkServicing: Sendable {
    func causes(_ language: AppLanguage) async throws -> AdminCauseList
    /// Asks for another try of everything the cause stopped; returns how many items will be tried.
    func retry(_ cause: AdminCause) async throws -> Int
    /// Marks everything the cause stopped as fixed. What fails again opens it again.
    func close(_ cause: AdminCause) async throws
    func jobs(_ language: AppLanguage) async throws -> AdminJobList
    func job(_ id: String, _ language: AppLanguage) async throws -> AdminJob
    /// The site carries it out a moment later. Asked twice with one key, it is one request.
    func ask(_ action: AdminJob.Action, of job: AdminJob, key: String) async throws -> AdminJob.Command
}
