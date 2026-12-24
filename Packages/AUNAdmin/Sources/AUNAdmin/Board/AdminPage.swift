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

extension AdminFigure {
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
        guard let first = parts.first, parts.count < 3 else { return nil }
        if parts.count > 1 {
            if first == "decisions", let kind = AdminDecision.Kind(rawValue: parts[1]) {
                self = .decisions(kind)
            } else if first == "decision", AdminDecision.parse(parts[1]) != nil {
                self = .item(first, parts[1])
            } else if first == "job", AdminJob.isValidID(parts[1]) {
                self = .item(first, parts[1])
            } else if ["cause", "person", "channel"].contains(first), ReviewID.isValid(parts[1]) {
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
            case .videos, .kids: true
            case .reports, .text, .appeals, .access: isModerator
            case .approvals: isAdmin
            case .messages: may("contact:read")
            case .categories: may("videos:categories")
            }
        }
    }

    /// Those who only read a queue see no answers in it. The others the server offers item by item.
    func mayAnswer(_ kind: AdminDecision.Kind) -> Bool {
        switch kind {
        // The server goes by the role here, and `/api/me` names no permission for it.
        case .access: isAdmin
        case .messages: may("contact:manage")
        case .kids: may("review:decide")
        case .videos, .appeals, .reports, .text, .approvals, .categories: true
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
}

extension AdminAnswer {
    var icon: String {
        switch self {
        case .suitable, .approve, .accept: "checkmark.circle"
        case .notSuitable, .decline, .close: "xmark.circle"
        case .takeDown, .hide, .keepHidden: "eye.slash"
        case .leaveUp, .putBack: "eye"
        case .agree: "checkmark"
        case .reply: "arrowshape.turn.up.left"
        case .chooseOther: "folder"
        case .checkAgain: "arrow.clockwise"
        case .warn: "exclamationmark.bubble"
        case .ban: "person.crop.circle.badge.xmark"
        case .delete: "trash"
        case .spam: "xmark.bin"
        }
    }

    /// Asked again before it counts: what takes something away from a person, or changes who holds something.
    func isAskedAgain(_ item: AdminDecision) -> Bool {
        self == .takeDown || item.moreAnswers.contains(self) || (self == .approve && item.kind == .approvals)
    }

    /// The server may want a sign-in from the last 15 minutes for these.
    func mayNeedSignIn(_ item: AdminDecision) -> Bool {
        self == .ban || (item.kind == .approvals && self == .approve)
    }
}
