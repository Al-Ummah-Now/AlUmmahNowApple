import Foundation

/// What the site can email a member of staff about. The first ones share an email that goes out at most once an hour; the
/// last two about costs are emails of their own.
public enum AdminAlert: String, CaseIterable, Identifiable, Sendable {
    case errors, contact, reports, approvals, tiers, costs
    case costDigest, costCapacity

    public var id: String { rawValue }
    public var isHourly: Bool { self != .costDigest && self != .costCapacity }
}

public protocol AdminAlertServicing: Sendable {
    /// Those the server offers this account, and whether each is on.
    func alerts() async throws -> [AdminAlert: Bool]
    /// Returns once the server has it; `language` is the one the emails come in.
    func set(_ alert: AdminAlert, isOn: Bool, _ language: AppLanguage) async throws
}

/// admin-api's own notification settings (`/api/notifications`) and the cost emails (`/api/costs/subscriptions/me`).
public struct NativeAdminAlerts: AdminAlertServicing {
    private let adminAPI: URL
    private let http: AdminHTTP
    private static let hourly = "/api/notifications"
    private static let costs = "/api/costs/subscriptions/me"

    public init(adminAPI: URL, accounts: any AccountServicing, session: URLSession = PrivateMediaSession.shared) {
        self.adminAPI = adminAPI
        http = AdminHTTP(accounts: accounts, session: session, namesRefusals: true)
    }

    /// Only the settings: the notifications in the same answer name people and are not read.
    private struct Hourly: Decodable, Sendable { let email: [String: Bool] }
    private struct Costs: Decodable, Sendable { let kinds: [String] }

    private static let kinds: [AdminAlert: String] = [.costDigest: "digest", .costCapacity: "capacity"]

    public func alerts() async throws -> [AdminAlert: Bool] {
        let hourly = try AdminHTTP.decode(Hourly.self, try await http.send("GET", adminAPI, Self.hourly)).email
        var found: [AdminAlert: Bool] = [:]
        for alert in AdminAlert.allCases where alert.isHourly { found[alert] = hourly[alert.rawValue] }
        // Whoever is offered the hourly cost alerts may read the costs.
        guard found[.costs] != nil else { return found }
        let kinds = try await costKinds()
        for (alert, kind) in Self.kinds { found[alert] = kinds.contains(kind) }
        return found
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
    private var found: [AdminAlert: Bool] = [
        .errors: true, .contact: false, .reports: false, .approvals: true, .tiers: false, .costs: true, .costDigest: false,
        .costCapacity: false,
    ]

    public init(failure: CoreError? = nil) { self.failure = failure }

    public func alerts() async throws -> [AdminAlert: Bool] {
        if let failure { throw failure }
        return found
    }

    public func set(_ alert: AdminAlert, isOn: Bool, _ language: AppLanguage) async throws {
        if let failure { throw failure }
        found[alert] = isOn
    }
}
