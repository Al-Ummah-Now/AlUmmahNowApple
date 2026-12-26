import Foundation

/// What a person can decide. The names are the strings' (`admin.answer.<name>` and `.done`).
public enum AdminAnswer: String, CaseIterable, Identifiable, Sendable {
    case suitable, notSuitable, takeDown, leaveUp, hide, putBack, keepHidden, agree, approve, decline
    case reply, close, accept, chooseOther, checkAgain, warn, ban, delete, spam
    /// The emails about a message that failed, once more.
    case sendAgain

    public var id: String { rawValue }

    /// What must be given with it.
    public enum Needs: Sendable { case nothing, choice, text, textOrNothing }
}

/// Something that waits for a person: a report, a check's finding, a request. A class, because a view holds one: an
/// iPhone's main thread has 1 MB of stack.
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
        /// The text in the reader's language, made by the site.
        public var isTranslation = false
        /// The words of it that the check marked.
        public var quote: String?
        /// It was found in this text, and the one there now is another.
        public var isEarlier = false
        /// The text there now, beside an earlier one.
        public var isNow = false
        /// The check's own sentence about it.
        public var said: String?
        /// What it shows, a code like ``AdminDecision/reasons``: for a moment in the video that nothing was said at.
        public var reason: String?
    }

    /// One of several values to choose from, with its name in the reader's language.
    public struct Choice: Sendable, Hashable, Identifiable {
        public var id: String
        public var name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    /// A line of what an approval would change.
    public struct Change: Sendable, Identifiable {
        public enum Value: Sendable, Equatable {
            case none
            case text(String)
            case number(Double)
            /// Of 1: 0.25 is 25%.
            case percent(Double)
            case money(Decimal, currency: String)
            case flag(Bool)
            case date(Date)
            /// A secret: only that it is there or was replaced.
            case secret
        }

        public var id: Int
        public var name: String
        public var before: Value
        public var after: Value
    }

    /// An email about a message that failed.
    public struct Unsent: Sendable, Hashable {
        /// The reply, the automatic confirmation to the sender, and the alert to the team. The names are the server's.
        public enum Email: String, CaseIterable, Sendable { case reply, ack, notify }

        public var email: Email
        /// The note of the thread that a reply is.
        public var note: String?

        public init(_ email: Email, note: String? = nil) {
            self.email = email
            self.note = note
        }
    }

    /// `<kind>-<ref>`, so that a link or an alert can name one thing.
    public var id: String { "\(kind.rawValue)-\(ref)" }
    public let kind: Kind
    /// The server's own ID; a report's is its item's, `<type>-<id>`.
    public let ref: String
    /// Empty when the server has none.
    public let title: String
    /// What it is: a code with a name in the strings, `admin.item.<code>`.
    public let what: String?
    /// The channel, the author or the person asking; empty when nobody is known.
    public let by: String
    /// Where a comment or a message was written.
    public let place: String?
    /// `<group>.<code>`, with a name in the strings: `admin.why.<group>.<code>`.
    public let reasons: [String]
    public let evidence: [Evidence]
    public let changes: [Change]
    /// Nil only when the server gave no date that can be read.
    public let since: Date?
    public let due: Date?
    /// How many people reported it, 0 where that says nothing.
    public let reports: Int
    /// How sure the check was, 0–1.
    public let score: Double?
    /// What the decision would change: the tier asked for or the category suggested.
    public let proposal: String?
    /// Taken down for child safety, and this account may not see what it is.
    public let isWithheld: Bool
    /// Sent to child safety: its picture and its video are shown to nobody here.
    public let isHeld: Bool
    /// The video a person watches before deciding, or nil where there is none to watch.
    public let videoID: String?
    /// The two answers most items get, yes then no.
    public let answers: [AdminAnswer]
    /// The rest, behind the More button.
    public let moreAnswers: [AdminAnswer]
    /// What another category or value may be.
    public let choices: [Choice]
    /// Why this account has no answer, a code: `admin.closed.<code>`.
    public let closed: String?
    /// What was looked at, for the server to refuse an answer about something that has changed since.
    public let seen: String?
    public let picture: URL?
    /// Its page on the site: a path after the language, like `video/<id>`.
    public let sitePath: String?
    /// An email about it failed for good.
    public let isUnsent: Bool
    /// Which ones; known with the whole item only.
    public let unsent: [Unsent]

    public init(
        kind: Kind, ref: String, title: String, what: String? = nil, by: String = "", place: String? = nil,
        reasons: [String] = [], evidence: [Evidence] = [], changes: [Change] = [], since: Date?, due: Date? = nil,
        reports: Int = 0, score: Double? = nil, proposal: String? = nil, isWithheld: Bool = false,
        isHeld: Bool = false, videoID: String? = nil, answers: [AdminAnswer] = [], moreAnswers: [AdminAnswer] = [],
        choices: [Choice] = [], closed: String? = nil,
        seen: String? = nil, picture: URL? = nil, sitePath: String? = nil, isUnsent: Bool = false,
        unsent: [Unsent] = []
    ) {
        self.kind = kind
        self.ref = ref
        self.title = title
        self.what = what
        self.by = by
        self.place = place
        self.reasons = reasons
        self.evidence = evidence
        self.changes = changes
        self.since = since
        self.due = due
        self.reports = reports
        self.score = score
        self.proposal = proposal
        self.isWithheld = isWithheld
        self.isHeld = isHeld
        self.videoID = videoID
        self.answers = answers
        self.moreAnswers = moreAnswers
        self.choices = choices
        self.closed = closed
        self.seen = seen
        self.picture = picture
        self.sitePath = sitePath
        self.isUnsent = isUnsent
        self.unsent = unsent
    }

    /// The kind and the server's ID in an ID that came from a link or an alert; nil for anything but plain IDs.
    public static func parse(_ id: String) -> (kind: Kind, ref: String)? {
        guard let dash = id.firstIndex(of: "-"), let kind = Kind(rawValue: String(id[..<dash])) else { return nil }
        let ref = String(id[id.index(after: dash)...])
        return isPlain(ref) ? (kind, ref) : nil
    }

    /// A report's or a comment's ID may be longer than a review's (``ReviewID``); the letters are the same.
    static func isPlain(_ ref: String) -> Bool {
        (1...200).contains(ref.utf8.count)
            && ref.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") }
    }

    /// What this answer needs with it on this kind of item.
    public func needs(_ answer: AdminAnswer) -> AdminAnswer.Needs {
        switch answer {
        case .chooseOther: .choice
        case .reply: .text
        // A person asking for approval is told why not; one asking to publish may be.
        case .decline: kind == .approvals ? .text : .textOrNothing
        default: .nothing
        }
    }
}

/// What waits of one kind.
public struct AdminDecisionList: Sendable {
    public var items: [AdminDecision]
    /// All that wait; more than `items` when the server has further pages, nil when it did not count them.
    public var total: Int?
    public var hasMore: Bool { total.map { $0 > items.count } ?? true }

    public init(items: [AdminDecision], total: Int?) {
        self.items = items
        self.total = total
    }
}

/// What became of an answer the server took.
public enum AdminDecisionOutcome: Sendable, Equatable {
    case done
    /// The site's rules want a second person for this.
    case sentForApproval
}

/// The server's own reason for not taking an answer, a code with words in the strings: `admin.refused.<code>`.
public struct AdminRefusal: Error, Equatable {
    public let code: String

    public init(code: String) { self.code = code }

    /// Codes that mean the item is no longer as it was shown, so it must be read again.
    static let changed: Set<String> = [
        "conflict", "already_closed", "already_decided", "kids_changed_since", "request_closed", "version_conflict",
        "tier_request_not_pending", "job_changed", "job_in_progress", "not_banned", "tier_not_found",
        "reply_not_sent",
    ]
    public static let known: Set<String> = changed.union([
        "different_reviewer", "kids_age_restricted", "kids_kids_category", "kids_not_marked", "kids_still_kids",
        "change_pending", "approval_not_allowed", "request_stale", "unsupported", "passkey_required",
        "job_action_unsupported", "job_runs_to_end", "job_pipeline_off", "job_actions_off", "jobs_not_ready", "rate_limited",
        "nothing_to_retry", "super_admin_tier", "no_email",
    ])

    public var itemHasChanged: Bool { Self.changed.contains(code) }
}

/// The queues a person decides.
public protocol AdminDecisionServicing: Sendable {
    func list(_ kind: AdminDecision.Kind, _ language: AppLanguage) async throws -> AdminDecisionList
    /// One item with all it takes to decide it.
    func detail(_ kind: AdminDecision.Kind, _ ref: String, _ language: AppLanguage) async throws -> AdminDecision
    /// Where to watch the item's video now: its copies in the order to try them, none when it has nothing to play. Never kept.
    func video(_ item: AdminDecision) async throws -> [URL]
    /// Returns once the server has taken the answer. `text` is a reply or a reason, `choice` one of the item's choices.
    func decide(
        _ item: AdminDecision, _ answer: AdminAnswer, text: String?, choice: String?
    ) async throws -> AdminDecisionOutcome
}
