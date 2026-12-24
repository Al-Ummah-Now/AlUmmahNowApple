import Foundation

/// The figures of the app and its widgets.
public protocol AdminFigureReading: Sendable {
    /// What the first page shows: what waits, the site, costs, the last 30 days, live streams and jobs.
    func overview(_ language: AppLanguage) async throws -> AdminFigures
    /// One kind of figures for a period (``AdminPeriod``), with 90 days to compare with; the other parts are unavailable.
    func figures(_ figure: AdminFigure, days: Int, _ language: AppLanguage) async throws -> AdminFigures
    /// The parts all widgets of a device need, by period, in as few requests as the periods allow. Parts nobody asked for
    /// are unavailable.
    func widgets(_ asked: [Int: Set<AdminFigurePart>], _ language: AppLanguage) async throws -> [Int: AdminFigures]
}

/// A section of the summary, by the server's own name.
public enum AdminFigurePart: String, CaseIterable, Codable, Sendable {
    case attention, health, live, jobs, costs, cloud, users, visits, videos, playback, content, newsletter

    /// The others are as they are now, whatever period is asked for.
    var hasPeriod: Bool { [.users, .visits, .videos, .playback, .content, .newsletter].contains(self) }
    /// A curve is drawn over the days before it, so it needs 90 days for a shorter period.
    var hasCurve: Bool { [.visits, .videos, .playback].contains(self) }
}

/// `GET /api/widgets/summary` of admin-api: one request, each section with its own state.
public struct NativeAdminFigures: AdminFigureReading {
    private let adminAPI: URL
    private let http: AdminHTTP

    public init(adminAPI: URL, accounts: any AccountServicing, session: URLSession = PrivateMediaSession.shared) {
        self.adminAPI = adminAPI
        http = AdminHTTP(accounts: accounts, session: session)
    }

    public func overview(_ language: AppLanguage) async throws -> AdminFigures {
        try await ask(
            ["attention": 1, "health": 1, "costs": 1, "live": 1, "jobs": 1, "users": 30, "visits": 30, "videos": 30]
        ).figures(language)
    }

    public func figures(_ figure: AdminFigure, days: Int, _ language: AppLanguage) async throws -> AdminFigures {
        guard figure != .costs else { return try await ask(["costs": 1, "cloud": 1]).figures(language) }
        let section = figure == .views ? "videos" : figure.rawValue
        let wanted = try await ask([section: days])
        // Only a curve has the days before drawn under it.
        guard days < 90, [.visits, .views, .playback].contains(figure) else { return wanted.figures(language) }
        // Without the longer answer the page still has everything but that line.
        return wanted.figures(language, before: try? await ask([section: 90]))
    }

    public func widgets(_ asked: [Int: Set<AdminFigurePart>], _ language: AppLanguage) async throws -> [Int: AdminFigures] {
        let answers = try await withThrowingTaskGroup(of: (Int, AdminSummary).self) { group in
            for (days, parts) in asked where !parts.isEmpty { group.addTask { (days, try await ask(parts, days: days)) } }
            return try await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
        let curves = asked.filter { $0.key < 90 }.values.reduce(into: Set()) { $0.formUnion($1.filter(\.hasCurve)) }
        var before = answers[90]
        if !curves.isEmpty, !curves.isSubset(of: asked[90] ?? []) {
            // Without the longer answer the widgets still have everything but that line.
            before = try? await ask(curves, days: 90)
        }
        return answers.reduce(into: [:]) { all, answer in
            all[answer.key] = answer.value.figures(language, before: answer.key < 90 ? before : nil)
        }
    }

    private func ask(_ parts: Set<AdminFigurePart>, days: Int) async throws -> AdminSummary {
        try await ask(parts.reduce(into: [:]) { $0[$1.rawValue] = $1.hasPeriod ? days : 1 })
    }

    /// Asks for the named sections only; the number is the period of one that has periods.
    func ask(_ sections: [String: Int]) async throws -> AdminSummary {
        let query = sections.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: String($0.value)) }
        return try AdminHTTP.decode(
            AdminSummary.self, try await http.send("GET", adminAPI, "/api/widgets/summary", query: query))
    }
}

/// The sample figures as a service, for UI tests and pictures. `failure` is thrown instead of answering.
public struct SampleAdminFigures: AdminFigureReading {
    private let state: AdminSampleBoard.State
    private let failure: CoreError?

    public init(state: AdminSampleBoard.State = .usual, failure: CoreError? = nil) {
        self.state = state
        self.failure = failure
    }

    public func overview(_ language: AppLanguage) async throws -> AdminFigures {
        if let failure { throw failure }
        return AdminSampleBoard.figures(language, state: state)
    }

    public func figures(_ figure: AdminFigure, days: Int, _ language: AppLanguage) async throws -> AdminFigures {
        try await overview(language)
    }

    public func widgets(_ asked: [Int: Set<AdminFigurePart>], _ language: AppLanguage) async throws -> [Int: AdminFigures] {
        let figures = try await overview(language)
        return asked.mapValues { _ in figures }
    }
}
