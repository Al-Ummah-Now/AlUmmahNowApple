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
    /// The server's own comparisons by period, where it sends fewer days than one needs.
    public var changes: [Int: Double] = [:]

    public var today: Double { counts.last ?? 0 }

    /// The last `days` days, today included.
    public func last(_ days: Int) -> AdminDays {
        let kept = Array(counts.suffix(days))
        return AdminDays(
            start: start.addingTimeInterval(Double(counts.count - kept.count) * 86_400), counts: kept, changes: changes)
    }

    public var total: Double { counts.reduce(0, +) }

    /// The whole days of a period against as many before it, 0.12 for 12% more. Nil without a day to compare with.
    public func change(_ days: Int) -> Double? {
        if let change = changes[days] { return change }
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
    /// Nil while the server still counts them.
    public var creators: Int?
    public var withoutTier: Int?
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
    /// Nil when nobody set one.
    public var budget: Double?
    public var vendors: [AdminShare]
    public var meters: [AdminMeter]

    public var isOver: Bool { budget.map { projected > $0 } ?? false }
}

public struct AdminPlaybackFigures: Sendable {
    public var plays: AdminDays
    public var errors: AdminDays
    public var watchSeconds: Double
    /// Nil when nothing was played.
    public var startSeconds: Double?
    public var startSecondsBefore: Double?
    /// Of the time watched, 0–1.
    public var buffering: Double?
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
    /// Nil for an account that may not see it, or where it is not collected.
    public var storageBytes: Int64?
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
    /// 0–1, the last 90 days; nil when nothing was measured.
    public var uptime: Double?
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
    /// Nil when the server could not count them.
    public var viewers: Int?
    public var peak: Int
    public var endedAt: Date?
}

public struct AdminLiveFigures: Sendable {
    public var onAir: [AdminStream]
    /// How many are on air: the list stops after the most watched ones.
    public var total: Int
    public var next: [AdminStream]
    public var finished: [AdminStream]

    public var watching: Int { onAir.reduce(0) { $0 + ($1.viewers ?? 0) } }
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
    /// There are more than were counted.
    public var hasMore = false

    public var id: Kind { kind }
    /// Nothing of this kind waits.
    public var isEmpty: Bool { count < 1 }
}

/// Which figures a page or a widget is about.
public enum AdminFigure: String, CaseIterable, Identifiable, Sendable {
    case costs, visits, views, users, playback, content, newsletter

    public var id: String { rawValue }
}

/// The periods the server keeps figures for.
public enum AdminPeriod {
    public static let all = [7, 30, 90]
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
        asOf: Date, waiting: AdminPart<[AdminWaiting]> = .unavailable, users: AdminPart<AdminUserFigures> = .unavailable,
        visits: AdminPart<AdminVisitFigures> = .unavailable, views: AdminPart<AdminViewFigures> = .unavailable,
        costs: AdminPart<AdminCostFigures> = .unavailable, playback: AdminPart<AdminPlaybackFigures> = .unavailable,
        newsletter: AdminPart<AdminNewsletterFigures> = .unavailable, content: AdminPart<AdminContentFigures> = .unavailable,
        site: AdminPart<AdminSiteFigures> = .unavailable, live: AdminPart<AdminLiveFigures> = .unavailable,
        jobs: AdminPart<AdminJobFigures> = .unavailable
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

/// An automatic check and how it is set now.
public struct AdminCheck: Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Sendable { case videos, kids, text }

    /// `recording` keeps results without acting on them; `narrow` acts on nudity only.
    public enum State: String, CaseIterable, Sendable { case off, recording, narrow, on }

    public var kind: Kind
    public var state: State
    /// False where this environment never runs it, whatever the setting says.
    public var isAllowedHere: Bool
    /// What it can be set to from here.
    public var states: [State]

    public var id: Kind { kind }

    public init(kind: Kind, state: State, states: [State]? = nil, isAllowedHere: Bool = true) {
        self.kind = kind
        self.state = state
        self.isAllowedHere = isAllowedHere
        self.states = states ?? (kind == .videos ? State.allCases : [.off, .on])
    }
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
    public let causes: [AdminCause]
    public let jobs: [AdminJob]
    public let people: [AdminPerson]
    public let channels: [AdminChannel]

    init(
        figures: AdminFigures, causes: [AdminCause], jobs: [AdminJob],
        people: [AdminPerson], channels: [AdminChannel]
    ) {
        self.figures = figures
        self.causes = causes
        self.jobs = jobs
        self.people = people
        self.channels = channels
    }
}
