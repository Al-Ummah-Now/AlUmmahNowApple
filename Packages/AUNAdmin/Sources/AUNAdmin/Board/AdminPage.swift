import AUNCoreBridge
import Foundation

/// The five places of the app, tabs on iPhone and a sidebar on iPad and Mac, plus the settings.
public enum AdminSection: String, CaseIterable, Identifiable, Sendable {
    case overview, decisions, errors, people, figures, settings

    public var id: String { rawValue }
    var titleKey: String { "admin.section.\(rawValue)" }

    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .decisions: "checkmark.seal"
        case .errors: "wrench.and.screwdriver"
        case .people: "person.2"
        case .figures: "chart.xyaxis.line"
        case .settings: "gearshape"
        }
    }
}

/// Which figures a page is about.
public enum AdminFigure: String, CaseIterable, Identifiable, Sendable {
    case costs, visits, views, users, playback, content, newsletter

    public var id: String { rawValue }
    var titleKey: String { "admin.figure.\(rawValue)" }

    var icon: String {
        switch self {
        case .costs: "creditcard"
        case .visits: "globe"
        case .views: "play.rectangle"
        case .users: "person.crop.circle.badge.plus"
        case .playback: "waveform"
        case .content: "film.stack"
        case .newsletter: "envelope.open"
        }
    }
}

/// A page that lies over a section's first one.
enum AdminRoute: Hashable {
    case decision(String), cause(String), job(String), person(String), channel(String)
    case site, live, checks, alerts, widgets
}

/// Every page a widget, an alert or a tile can open: `<scheme>://page/<name>`.
public enum AdminPage: Equatable, Sendable {
    case section(AdminSection)
    case decisions(AdminDecision.Kind)
    case jobs, channels, site, live, checks, alerts, widgets
    case figure(AdminFigure)
    /// One item, by its kind of page and its ID (`decision/<id>`).
    case item(String, String)

    /// `decisions/kids`, `costs`, `site`: the path after `page/`.
    public init?(path: String) {
        let parts = path.split(separator: "/").map(String.init)
        guard let first = parts.first else { return nil }
        if parts.count > 1 {
            if first == "decisions", let kind = AdminDecision.Kind(rawValue: parts[1]) {
                self = .decisions(kind)
            } else if ["decision", "cause", "job", "person", "channel"].contains(first), ReviewID.isValid(parts[1]) {
                self = .item(first, parts[1])
            } else {
                return nil
            }
        } else if let section = AdminSection(rawValue: first) {
            self = .section(section)
        } else if let figure = AdminFigure(rawValue: first) {
            self = .figure(figure)
        } else {
            let pages: [String: AdminPage] = [
                "jobs": .jobs, "channels": .channels, "site": .site, "live": .live, "checks": .checks,
                "alerts": .alerts, "widgets": .widgets,
            ]
            guard let page = pages[first] else { return nil }
            self = page
        }
    }
}

/// What this account may see, by the server's own permissions (`GET /api/me`). The server checks again on every call.
struct AdminAccess: Equatable {
    private let roles: Set<String>
    private let permissions: Set<String>

    init(_ profile: StaffProfile?) {
        roles = Set((profile?.roles ?? []).map { $0.lowercased().replacingOccurrences(of: " ", with: "_") })
        permissions = Set(profile?.permissions ?? [])
    }

    private func may(_ permission: String) -> Bool { roles.contains("super_admin") || permissions.contains(permission) }
    /// Super admins, admins and moderators; reviewers see the review queues only.
    var isModerator: Bool { !roles.isDisjoint(with: ["super_admin", "admin", "moderator"]) }
    /// May change the checks and the site's settings.
    var isAdmin: Bool { !roles.isDisjoint(with: ["super_admin", "admin"]) }

    var kinds: [AdminDecision.Kind] {
        AdminDecision.Kind.allCases.filter { kind in
            switch kind {
            case .videos, .appeals, .kids: true
            case .reports, .text, .access, .approvals: isModerator
            case .messages: may("contact:read")
            case .categories: may("videos:categories")
            }
        }
    }

    var seesErrors: Bool { may("errors:read") }
    var seesJobs: Bool { may("ops:read") }
    var figures: [AdminFigure] {
        AdminFigure.allCases.filter { figure in
            switch figure {
            case .costs: may("ops:read")
            case .playback: may("media:manage")
            case .newsletter: may("newsletter:manage")
            case .visits, .views, .users, .content: isModerator
            }
        }
    }
    var seesSite: Bool { may("status:manage") }

    var sections: [AdminSection] {
        AdminSection.allCases.filter { section in
            switch section {
            case .decisions, .settings: true
            case .overview, .people, .figures: isModerator
            case .errors: seesErrors || seesJobs
            }
        }
    }

    var alerts: [AdminAlert] {
        AdminAlert.allCases.filter { alert in
            switch alert {
            case .reviews: true
            case .costs, .costBudget, .costSpike, .costDigest, .costCapacity: may("ops:read")
            case .errors: seesErrors
            case .contact: may("contact:read")
            case .reports, .approvals, .tiers, .releases: isModerator
            }
        }
    }

    /// `admin.role.admin`: the highest role.
    var roleKey: String { isAdmin ? "admin.role.admin" : isModerator ? "admin.role.moderator" : "admin.role.reviewer" }

    func sees(_ waiting: AdminWaiting.Kind) -> Bool {
        switch waiting {
        case .errors: seesErrors
        case .jobs: seesJobs
        default: waiting.decision.map(kinds.contains) ?? false
        }
    }
}

/// What the site can tell a member of staff about: on this device, by email, and costs in more detail.
enum AdminAlert: String, CaseIterable, Identifiable {
    case reviews
    case errors, contact, reports, approvals, tiers, releases, costs
    case costBudget, costSpike, costDigest, costCapacity

    var id: String { rawValue }

    var group: String {
        switch self {
        case .reviews: "device"
        case .errors, .contact, .reports, .approvals, .tiers, .releases, .costs: "email"
        case .costBudget, .costSpike, .costDigest, .costCapacity: "costs"
        }
    }
}

extension AdminWaiting.Kind {
    /// The queue the count is of; nil for errors and jobs, which have a section of their own.
    var decision: AdminDecision.Kind? {
        switch self {
        case .reviews: .videos
        case .appeals: .appeals
        case .kids: .kids
        case .reports: .reports
        case .signals: .text
        case .access: .access
        case .approvals: .approvals
        case .contact: .messages
        case .categories: .categories
        case .errors, .jobs: nil
        }
    }

    var page: AdminPage { decision.map(AdminPage.decisions) ?? (self == .jobs ? .jobs : .section(.errors)) }
    var icon: String { decision?.icon ?? (self == .jobs ? "gearshape.arrow.triangle.2.circlepath" : "exclamationmark.triangle") }
    var titleKey: String { "admin.waiting.\(rawValue)" }
}

extension AdminDecision.Kind {
    var titleKey: String { "admin.kind.\(rawValue)" }

    var icon: String {
        switch self {
        case .videos: "film"
        case .appeals: "arrow.uturn.backward.circle"
        case .kids: "figure.and.child.holdinghands"
        case .reports: "flag"
        case .text: "text.bubble"
        case .access: "person.badge.plus"
        case .approvals: "signature"
        case .messages: "envelope"
        case .categories: "tag"
        }
    }

    /// The check that fills this queue, if one does.
    var check: AdminCheck.Kind? {
        switch self {
        case .videos: .videos
        case .kids: .kids
        case .text: .text
        default: nil
        }
    }

    /// The two answers most items get: yes, then no.
    var answers: [AdminAnswer] {
        switch self {
        case .videos, .appeals: [.publish, .keepOffline]
        case .kids: [.suitable, .notSuitable]
        case .reports: [.takeDown, .leaveUp]
        case .text: [.hide, .leaveUp]
        case .access, .approvals: [.approve, .decline]
        case .messages: [.reply, .close]
        case .categories: [.accept, .chooseOther]
        }
    }

    /// The rest, behind the More button.
    var moreAnswers: [AdminAnswer] {
        switch self {
        case .videos: [.requestChanges, .escalate]
        case .appeals: [.escalate]
        case .kids: [.checkAgain, .chooseOther]
        case .reports: [.warn, .ban, .delete]
        case .text: [.ban]
        case .messages: [.spam]
        case .access, .approvals, .categories: []
        }
    }
}

/// What a person can decide. The names are the strings' (`admin.answer.<name>` and `.done`).
enum AdminAnswer: String {
    case publish, keepOffline, suitable, notSuitable, takeDown, leaveUp, hide, approve, decline, reply, close, accept
    case chooseOther, requestChanges, escalate, checkAgain, warn, ban, delete, spam

    var icon: String {
        switch self {
        case .publish, .suitable, .approve, .accept: "checkmark.circle"
        case .keepOffline, .notSuitable, .decline, .close: "xmark.circle"
        case .takeDown, .hide: "eye.slash"
        case .leaveUp: "eye"
        case .reply: "arrowshape.turn.up.left"
        case .chooseOther: "folder"
        case .requestChanges: "pencil.circle"
        case .escalate: "arrow.up.circle"
        case .checkAgain: "arrow.clockwise"
        case .warn: "exclamationmark.bubble"
        case .ban: "person.crop.circle.badge.xmark"
        case .delete: "trash"
        case .spam: "xmark.bin"
        }
    }

    /// The server wants a sign-in from the last 15 minutes for these.
    var needsSignIn: Bool { self == .ban || self == .delete }
}
