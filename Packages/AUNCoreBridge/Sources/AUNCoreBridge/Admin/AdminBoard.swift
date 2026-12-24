import Foundation

/// A part of the figures: what the server gave, or why there is nothing (`GET /api/widgets/summary`, one state a section).
public enum AdminPart<Value: Sendable>: Sendable {
    case ok(Value)
    /// This account may not see it.
    case forbidden
    /// The server collects it, but has nothing yet or could not read it.
    case unavailable

    public var value: Value? { if case .ok(let value) = self { value } else { nil } }
}

/// A count each day, oldest first; the last day has only begun.
public struct AdminDays: Sendable, Equatable {
    /// The first day, at midnight UTC.
    public var start: Date
    public var counts: [Double]

    public var today: Double { counts.last ?? 0 }

    /// The last `days` days, today included.
    public func last(_ days: Int) -> AdminDays {
        let kept = Array(counts.suffix(days))
        return AdminDays(start: start.addingTimeInterval(Double(counts.count - kept.count) * 86_400), counts: kept)
    }

    public var total: Double { counts.reduce(0, +) }

    /// The whole days of a period against as many before it, 0.12 for 12% more. Nil without a day to compare with.
    public func change(_ days: Int) -> Double? {
        let whole = Array(counts.dropLast())
        guard whole.count >= days * 2 else { return nil }
        let now = whole.suffix(days).reduce(0, +)
        let before = whole.dropLast(days).suffix(days).reduce(0, +)
        return before > 0 ? now / before - 1 : nil
    }

    public func day(_ index: Int) -> Date { start.addingTimeInterval(Double(index) * 86_400) }
}

/// A named share of a total: a source, a page, a vendor.
public struct AdminShare: Sendable, Identifiable, Equatable {
    public var id: String
    public var amount: Double
}

public struct AdminUserFigures: Sendable {
    public var total: Int
    public var joined: AdminDays
    public var creators: Int
    public var withoutTier: Int
}

public struct AdminVisitFigures: Sendable {
    public var visits: AdminDays
    /// Of the last 30 days.
    public var sources: [AdminShare]
    public var landing: [AdminShare]
    public var devices: [AdminShare]
}

public struct AdminTopVideo: Sendable, Identifiable {
    public var id: String
    public var title: String
    public var views: Int
    public var change: Double?
}

public struct AdminViewFigures: Sendable {
    public var views: AdminDays
    public var top: [AdminTopVideo]
}

public struct AdminMeter: Sendable, Identifiable {
    /// `workers_requests`, `kv_writes`: the server's name of a line on the bill.
    public var id: String
    public var used: Double
    public var included: Double
}

public struct AdminCostFigures: Sendable {
    /// Dollars a day, this month.
    public var days: AdminDays
    public var monthToDate: Double
    public var projected: Double
    public var budget: Double
    public var vendors: [AdminShare]
    public var meters: [AdminMeter]
}

public struct AdminPlaybackFigures: Sendable {
    public var plays: AdminDays
    public var errors: AdminDays
    public var watchSeconds: Double
    public var startSeconds: Double
    public var startSecondsBefore: Double
    /// Of the time watched, 0–1.
    public var buffering: Double
    public var neverStarted: Int
}

public struct AdminNewsletterFigures: Sendable {
    public var total: Int
    public var english: Int
    public var arabic: Int
    public var joined: AdminDays
    public var lastSentAt: Date?
}

public struct AdminContentFigures: Sendable {
    public var videos: Int
    public var shorts: Int
    public var channels: Int
    public var added: AdminDays
    public var storageBytes: Int64
}

public enum AdminHealth: String, Sendable { case operational, maintenance, degraded, partial, major }

public struct AdminSitePart: Sendable, Identifiable {
    public var id: String
    public var name: String
    public var health: AdminHealth
    public var milliseconds: Int?
}

public struct AdminIncident: Sendable, Identifiable {
    public var id: String
    public var title: String
    public var status: String
    public var startedAt: Date
}

public struct AdminSiteFigures: Sendable {
    public var parts: [AdminSitePart]
    /// 0–1, the last 90 days.
    public var uptime: Double
    /// Each of the last 90 days, oldest first; nil was not measured.
    public var days: [Double?]
    public var incidents: [AdminIncident]

    public var working: Int { parts.filter { $0.health == .operational }.count }
}

public struct AdminStream: Sendable, Identifiable {
    public var id: String
    /// Nil for a stream that is not public.
    public var title: String?
    public var startedAt: Date
    public var viewers: Int
    public var peak: Int
    public var endedAt: Date?
}

public struct AdminLiveFigures: Sendable {
    public var onAir: [AdminStream]
    public var next: [AdminStream]
    public var finished: [AdminStream]

    public var watching: Int { onAir.reduce(0) { $0 + $1.viewers } }
}

public struct AdminPipeline: Sendable, Identifiable {
    public var id: String
    public var running: Int
    public var queued: Int
    public var failed: Int
}

public struct AdminJobFigures: Sendable {
    public var running: Int
    public var queued: Int
    public var waiting: Int
    public var failed: Int
    /// The last 24 hours, oldest first.
    public var done: [Double]
    public var failedByHour: [Double]
    public var pipelines: [AdminPipeline]
}

/// What waits for a person, by kind.
public struct AdminWaiting: Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Sendable {
        case reviews, appeals, kids, reports, signals, access, approvals, contact, categories, errors, jobs
    }

    public var kind: Kind
    public var count: Int
    public var oldest: Date?
    public var overdue: Int

    public var id: Kind { kind }
    /// Nothing of this kind waits.
    public var isEmpty: Bool { count < 1 }
}

/// Everything the app and its widgets show in figures, by reference: a view that held it by value would carry it on the
/// main thread's 1 MB stack.
public final class AdminFigures: Sendable {
    public let asOf: Date
    public let waiting: AdminPart<[AdminWaiting]>
    public let users: AdminPart<AdminUserFigures>
    public let visits: AdminPart<AdminVisitFigures>
    public let views: AdminPart<AdminViewFigures>
    public let costs: AdminPart<AdminCostFigures>
    public let playback: AdminPart<AdminPlaybackFigures>
    public let newsletter: AdminPart<AdminNewsletterFigures>
    public let content: AdminPart<AdminContentFigures>
    public let site: AdminPart<AdminSiteFigures>
    public let live: AdminPart<AdminLiveFigures>
    public let jobs: AdminPart<AdminJobFigures>

    public init(
        asOf: Date, waiting: AdminPart<[AdminWaiting]>, users: AdminPart<AdminUserFigures>,
        visits: AdminPart<AdminVisitFigures>, views: AdminPart<AdminViewFigures>, costs: AdminPart<AdminCostFigures>,
        playback: AdminPart<AdminPlaybackFigures>, newsletter: AdminPart<AdminNewsletterFigures>,
        content: AdminPart<AdminContentFigures>, site: AdminPart<AdminSiteFigures>, live: AdminPart<AdminLiveFigures>,
        jobs: AdminPart<AdminJobFigures>
    ) {
        self.asOf = asOf
        self.waiting = waiting
        self.users = users
        self.visits = visits
        self.views = views
        self.costs = costs
        self.playback = playback
        self.newsletter = newsletter
        self.content = content
        self.site = site
        self.live = live
        self.jobs = jobs
    }
}

/// One thing a person decides, whichever queue of admin-api it is in.
public final class AdminDecision: Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Sendable {
        case videos, appeals, kids, reports, text, access, approvals, messages, categories
    }

    /// A line of what the check or the person said, and where in the video it was.
    public struct Evidence: Sendable, Identifiable {
        public var id: Int
        public var text: String
        /// Who said it, or nil for the item's own words.
        public var by: String?
        public var seconds: Double?
    }

    public let id: String
    public let kind: Kind
    public let title: String
    /// The channel, the author or the person asking.
    public let by: String
    /// Codes with a name in the strings: `admin.why.<code>`.
    public let reasons: [String]
    public let evidence: [Evidence]
    public let since: Date
    public let due: Date?
    /// How many people reported it, 0 where that says nothing.
    public let reports: Int
    /// How sure the check was, 0–1.
    public let score: Double?
    /// What the decision would change: the tier asked for, the category suggested, the action awaiting approval.
    public let proposal: String?
    /// The account must have signed in within 15 minutes (the server's step-up rule).
    public let needsSignIn: Bool

    init(
        id: String, kind: Kind, title: String, by: String, reasons: [String] = [], evidence: [Evidence] = [], since: Date,
        due: Date? = nil, reports: Int = 0, score: Double? = nil, proposal: String? = nil, needsSignIn: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.by = by
        self.reasons = reasons
        self.evidence = evidence
        self.since = since
        self.due = due
        self.reports = reports
        self.score = score
        self.proposal = proposal
        self.needsSignIn = needsSignIn
    }
}

/// An automatic check and how it is set now.
public struct AdminCheck: Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Sendable { case videos, kids, text }

    /// `recording` keeps results without acting on them.
    public enum State: String, CaseIterable, Sendable { case off, recording, on }

    public var kind: Kind
    public var state: State
    /// Set on the server for this environment, whatever the setting says.
    public var isAllowedHere = true

    public var id: Kind { kind }
    /// The kids check has no recording mode.
    public var states: [State] { kind == .kids ? [.off, .on] : State.allCases }
}

/// A reason things fail, with everything it stopped.
public final class AdminCause: Sendable, Identifiable {
    public let id: String
    public let title: String
    public let reason: String
    public let part: String
    public let items: [String]
    public let count: Int
    public let retryable: Int
    public let times: Int
    public let firstSeen: Date
    public let lastSeen: Date

    init(
        id: String, title: String, reason: String, part: String, items: [String], count: Int, retryable: Int, times: Int,
        firstSeen: Date, lastSeen: Date
    ) {
        self.id = id
        self.title = title
        self.reason = reason
        self.part = part
        self.items = items
        self.count = count
        self.retryable = retryable
        self.times = times
        self.firstSeen = firstSeen
        self.lastSeen = lastSeen
    }
}

public final class AdminJob: Sendable, Identifiable {
    public enum State: String, CaseIterable, Sendable { case failed, running, queued, waiting }

    public struct Line: Sendable, Identifiable {
        public var id: Int
        public var at: Date
        public var text: String
    }

    public let id: String
    /// `media`, `captions`: named in the strings as `admin.pipeline.<id>`.
    public let pipeline: String
    public let title: String
    public let channel: String?
    public let state: State
    public let reason: String?
    public let attempt: Int
    public let attempts: Int
    /// 0–1 while it runs.
    public let progress: Double?
    public let updatedAt: Date
    public let lines: [Line]

    init(
        id: String, pipeline: String, title: String, channel: String?, state: State, reason: String? = nil, attempt: Int = 1,
        attempts: Int = 3, progress: Double? = nil, updatedAt: Date, lines: [Line] = []
    ) {
        self.id = id
        self.pipeline = pipeline
        self.title = title
        self.channel = channel
        self.state = state
        self.reason = reason
        self.attempt = attempt
        self.attempts = attempts
        self.progress = progress
        self.updatedAt = updatedAt
        self.lines = lines
    }
}

public final class AdminPerson: Sendable, Identifiable {
    public let id: String
    public let name: String
    public let handle: String
    public let email: String
    public let joined: Date
    public let tier: String
    public let isBanned: Bool
    public let warnings: Int
    public let videos: Int
    public let comments: Int
    public let channels: [String]

    init(
        id: String, name: String, handle: String, email: String, joined: Date, tier: String, isBanned: Bool = false,
        warnings: Int = 0, videos: Int = 0, comments: Int = 0, channels: [String] = []
    ) {
        self.id = id
        self.name = name
        self.handle = handle
        self.email = email
        self.joined = joined
        self.tier = tier
        self.isBanned = isBanned
        self.warnings = warnings
        self.videos = videos
        self.comments = comments
        self.channels = channels
    }
}

public final class AdminChannel: Sendable, Identifiable {
    public let id: String
    public let name: String
    public let handle: String
    public let ownerID: String
    public let subscribers: Int
    public let views: Int
    public let videos: Int
    public let isVerified: Bool
    public let isSuspended: Bool
    public let openReports: Int
    public let created: Date

    init(
        id: String, name: String, handle: String, ownerID: String, subscribers: Int, views: Int, videos: Int,
        isVerified: Bool = false, isSuspended: Bool = false, openReports: Int = 0, created: Date
    ) {
        self.id = id
        self.name = name
        self.handle = handle
        self.ownerID = ownerID
        self.subscribers = subscribers
        self.views = views
        self.videos = videos
        self.isVerified = isVerified
        self.isSuspended = isSuspended
        self.openReports = openReports
        self.created = created
    }
}

/// Everything the Admin app shows besides the video review page, by reference.
public final class AdminBoard: Sendable {
    public let figures: AdminFigures
    public let decisions: [AdminDecision]
    public let checks: [AdminCheck]
    public let causes: [AdminCause]
    public let jobs: [AdminJob]
    public let people: [AdminPerson]
    public let channels: [AdminChannel]

    init(
        figures: AdminFigures, decisions: [AdminDecision], checks: [AdminCheck], causes: [AdminCause], jobs: [AdminJob],
        people: [AdminPerson], channels: [AdminChannel]
    ) {
        self.figures = figures
        self.decisions = decisions
        self.checks = checks
        self.causes = causes
        self.jobs = jobs
        self.people = people
        self.channels = channels
    }
}
