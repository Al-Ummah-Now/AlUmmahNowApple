import Foundation

/// What the site can email a member of staff about. The first ones share an email that goes out at most once an hour; the
/// last two about costs are emails of their own.
public enum AdminAlert: String, CaseIterable, Identifiable, Sendable {
    case errors, contact, reports, approvals, tiers, costs
    case costDigest, costCapacity

    public var id: String { rawValue }
    public var isHourly: Bool { self != .costDigest && self != .costCapacity }
}

/// What the site can alert a member of staff about in this app, on every device of theirs that takes alerts. The raw
/// value is the server's name.
public enum AdminPushAlert: String, CaseIterable, Identifiable, Sendable {
    case reviewWaiting = "review_waiting"
    case reviewDecided = "review_decided"
    case overdueReports = "overdue_reports"
    case siteDown = "site_down"
    case costs, approvals

    /// An email about the same thing has the bare name.
    public var id: String { "push-\(rawValue)" }
}

/// Those the server offers this account, and whether each is on.
public struct AdminAlerts: Equatable, Sendable {
    public var emails: [AdminAlert: Bool]
    public var pushes: [AdminPushAlert: Bool]

    public init(emails: [AdminAlert: Bool] = [:], pushes: [AdminPushAlert: Bool] = [:]) {
        self.emails = emails
        self.pushes = pushes
    }
}

public protocol AdminAlertServicing: Sendable {
    /// `reviewsOnly`: for someone who only reviews, whose switches are the review queue's own.
    func alerts(reviewsOnly: Bool) async throws -> AdminAlerts
    /// Returns once the server has it; `language` is the one the emails come in.
    func set(_ alert: AdminAlert, isOn: Bool, _ language: AppLanguage) async throws
    /// Returns once the server has it.
    func set(_ alert: AdminPushAlert, isOn: Bool, reviewsOnly: Bool) async throws
}

/// admin-api's own notification settings (`/api/notifications`) and the cost emails (`/api/costs/subscriptions/me`).
public struct NativeAdminAlerts: AdminAlertServicing {
    private let adminAPI: URL
    private let http: AdminHTTP
    private static let hourly = "/api/notifications"
    private static let costs = "/api/costs/subscriptions/me"
    private static let reviews = "/api/review/alerts/app"

    public init(adminAPI: URL, accounts: any AccountServicing, session: URLSession = PrivateMediaSession.shared) {
        self.adminAPI = adminAPI
        http = AdminHTTP(accounts: accounts, session: session, namesRefusals: true)
    }

    /// Only the settings: the notifications in the same answer name people and are not read.
    private struct Hourly: Decodable, Sendable {
        let email: [String: Bool]
        let push: [String: Bool]?
    }
    private struct Pushes: Decodable, Sendable { let push: [String: Bool] }
    private struct Costs: Decodable, Sendable { let kinds: [String] }

    private static let kinds: [AdminAlert: String] = [.costDigest: "digest", .costCapacity: "capacity"]

    public func alerts(reviewsOnly: Bool) async throws -> AdminAlerts {
        if reviewsOnly {
            let push = try AdminHTTP.decode(Pushes.self, try await http.send("GET", adminAPI, Self.reviews)).push
            return AdminAlerts(pushes: Self.offered(push))
        }
        let settings = try AdminHTTP.decode(Hourly.self, try await http.send("GET", adminAPI, Self.hourly))
        var found = AdminAlerts(pushes: Self.offered(settings.push ?? [:]))
        for alert in AdminAlert.allCases where alert.isHourly { found.emails[alert] = settings.email[alert.rawValue] }
        // Whoever is offered the hourly cost alerts may read the costs.
        guard found.emails[.costs] != nil else { return found }
        let kinds = try await costKinds()
        for (alert, kind) in Self.kinds { found.emails[alert] = kinds.contains(kind) }
        return found
    }

    private static func offered(_ push: [String: Bool]) -> [AdminPushAlert: Bool] {
        var found: [AdminPushAlert: Bool] = [:]
        for alert in AdminPushAlert.allCases { found[alert] = push[alert.rawValue] }
        return found
    }

    public func set(_ alert: AdminPushAlert, isOn: Bool, reviewsOnly: Bool) async throws {
        _ = try await http.send(
            "PUT", adminAPI, reviewsOnly ? Self.reviews : Self.hourly + "/push",
            body: ["kind": alert.rawValue, "enabled": isOn])
    }

    private func costKinds() async throws -> [String] {
        try AdminHTTP.decode(Costs.self, try await http.send("GET", adminAPI, Self.costs)).kinds
    }

    public func set(_ alert: AdminAlert, isOn: Bool, _ language: AppLanguage) async throws {
        guard let kind = Self.kinds[alert] else {
            _ = try await http.send(
                "PUT", adminAPI, Self.hourly + "/email",
                body: ["category": alert.rawValue, "enabled": isOn, "locale": language.rawValue])
            return
        }
        // The server replaces the whole list, so it is read just before: the web admin may have changed the others.
        let others = try await costKinds().filter { $0 != kind }
        _ = try await http.send(
            "PUT", adminAPI, Self.costs, body: ["kinds": isOn ? others + [kind] : others, "locale": language.rawValue])
    }
}

/// Alert settings that live in memory, for UI tests and pictures.
public actor SampleAdminAlerts: AdminAlertServicing {
    private let failure: CoreError?
    private var found = AdminAlerts(
        emails: [
            .errors: true, .contact: false, .reports: false, .approvals: true, .tiers: false, .costs: true, .costDigest: false,
            .costCapacity: false,
        ],
        pushes: [
            .reviewWaiting: true, .reviewDecided: false, .overdueReports: false, .siteDown: true, .costs: false,
            .approvals: false,
        ])

    public init(failure: CoreError? = nil) { self.failure = failure }

    public func alerts(reviewsOnly: Bool) async throws -> AdminAlerts {
        if let failure { throw failure }
        guard reviewsOnly else { return found }
        return AdminAlerts(pushes: found.pushes.filter { [.reviewWaiting, .reviewDecided].contains($0.key) })
    }

    public func set(_ alert: AdminPushAlert, isOn: Bool, reviewsOnly: Bool) async throws {
        if let failure { throw failure }
        found.pushes[alert] = isOn
    }

    public func set(_ alert: AdminAlert, isOn: Bool, _ language: AppLanguage) async throws {
        if let failure { throw failure }
        found.emails[alert] = isOn
    }
}
