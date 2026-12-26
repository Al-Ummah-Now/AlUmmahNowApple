import Foundation

/// Push registration for the Admin app (`PUT /api/v1/devices/:installId` with `app: "admin"`).
public protocol PushRegistering: Sendable {
    func register(installID: String, token: String, platform: String, locale: String, appVersion: String) async throws
    func unregister(installID: String) async throws
}

/// What the Admin app talks to. Fixtures for UI tests; admin-api and api-videos otherwise.
public struct AdminServices: Sendable {
    public var accounts: any AccountServicing
    public var review: any ReviewServicing
    public var push: any PushRegistering
    public var telemetry: any TelemetryServicing
    /// The auth server's native passkey endpoints, and the issuer they live on.
    public var passkeys: any PasskeyServicing
    public var authIssuer: URL
    /// The brand's public site, for links to what is decided.
    public var site: URL
    /// The figures of the overview, the figures page and the widgets.
    public var figures: any AdminFigureReading
    /// What waits for a person, and the automatic checks that fill some of it.
    public var decisions: any AdminDecisionServicing
    public var checks: any AdminCheckServicing
    /// What failed, and the site's jobs.
    public var work: any AdminWorkServicing
    /// Users and channels.
    public var people: any AdminPeopleServicing
    /// What this account is emailed about.
    public var alerts: any AdminAlertServicing
    /// The whole app instead of the review queue alone: with fixtures and in QA builds, until it has been tried there.
    public var isWhole: Bool

    public init(
        accounts: any AccountServicing, review: any ReviewServicing, push: any PushRegistering,
        telemetry: any TelemetryServicing = NullTelemetryService.shared,
        passkeys: any PasskeyServicing = NativePasskeyService(), authIssuer: URL = AppEnvironment.qaAuthIssuer,
        site: URL = AppEnvironment.qa.webBaseURL,
        figures: any AdminFigureReading = SampleAdminFigures(),
        decisions: any AdminDecisionServicing = SampleAdminDecisions(), checks: any AdminCheckServicing = SampleAdminChecks(),
        work: any AdminWorkServicing = SampleAdminWork(),
        people: any AdminPeopleServicing = SampleAdminPeople(), alerts: any AdminAlertServicing = SampleAdminAlerts(),
        isWhole: Bool = false
    ) {
        self.accounts = accounts
        self.review = review
        self.push = push
        self.telemetry = telemetry
        self.passkeys = passkeys
        self.authIssuer = authIssuer
        self.site = site
        self.figures = figures
        self.decisions = decisions
        self.checks = checks
        self.work = work
        self.people = people
        self.alerts = alerts
        self.isWhole = isWhole
    }
}
