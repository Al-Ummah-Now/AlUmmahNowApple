import AUNCoreBridge
import Foundation

/// The Admin app's services. `-AUNUseFixtures YES` selects the in-memory queue (UI tests); `-AUNFixtureRole
/// reviewer|senior|viewer|moderator|admin` picks who is signed in, `-AUNFixtureSignedIn YES` starts signed in and
/// `-AUNFixtureOffline YES` starts with the device offline, `-AUNFixturePasskey success|cancel|noCredential|stepUp|rateLimited`
/// picks how passkey calls answer. `-AUNFixtureBoard usual|trouble|quiet` opens the whole app on made-up figures and items
/// instead of the review queue alone, and `-AUNFixtureBoardFailure offline|forbidden|server` lets its reading fail.
public enum AdminBootstrap {
    public static let callbackScheme = AdminApp.urlScheme

    @MainActor public static func usesFixtures(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: "AUNUseFixtures")
    }

    private static func bundleID(_ bundle: Bundle) -> String { bundle.bundleIdentifier ?? AdminApp.bundleID }

    /// A brand's settings on this device.
    public static func defaults(for brand: AdminBrand, bundle: Bundle = .main) -> UserDefaults {
        brand.storage.defaults(bundleID: bundleID(bundle))
    }

    public static func environment(for brand: AdminBrand, bundle: Bundle = .main) -> AppEnvironment {
        brand.environment(build: .fromInfoDictionary(bundle.infoDictionary))
    }

    /// One brand's services, on its own hosts and with its own sign-in. `defaults` is the brand's
    /// (``defaults(for:bundle:)``).
    public static func services(
        for brand: AdminBrand = AdminBrand(brand: .current), defaults: UserDefaults = .standard, bundle: Bundle = .main
    ) -> AdminServices {
        if defaults.bool(forKey: "AUNUseFixtures") {
            let role = defaults.string(forKey: "AUNFixtureRole").flatMap(FixtureReviewService.Role.init) ?? .reviewer
            // Offline is the device's network state (NetworkMonitor): the fixture queue still answers, the buttons do not.
            let review = FixtureReviewService(role: role)
            let account = StudioAccount(
                id: role == .senior ? "fx-senior" : "fx-reviewer", email: "reviewer@example.org",
                displayName: role == .senior ? "Huda Karim" : "Yusuf Haddad")
            let accounts = FixtureAccountService(signedIn: defaults.bool(forKey: "AUNFixtureSignedIn") ? [account] : [])
            let failure = failure(defaults)
            let state = defaults.string(forKey: "AUNFixtureBoard").flatMap(AdminSampleBoard.State.init) ?? .usual
            let passkey = defaults.string(forKey: "AUNFixturePasskey").flatMap(FixturePasskeyService.Outcome.init)
            return AdminServices(
                accounts: accounts, review: review, push: review,
                passkeys: FixturePasskeyService(outcome: passkey ?? .success),
                figures: SampleAdminFigures(state: state, failure: failure),
                decisions: SampleAdminDecisions(state: state, failure: failure),
                checks: SampleAdminChecks(failure: failure), work: SampleAdminWork(state: state, failure: failure),
                people: SampleAdminPeople(failure: failure), alerts: SampleAdminAlerts(failure: failure),
                isWhole: defaults.string(forKey: "AUNFixtureBoard").flatMap(AdminSampleBoard.State.init) != nil)
        }
        let environment = environment(for: brand, bundle: bundle)
        let bundleID = bundleID(bundle)
        let accounts: any AccountServicing
        do {
            accounts = try CoreAccountService.live(
                environment: environment, bundleID: bundleID, callbackScheme: callbackScheme)
        } catch {
            AUNLog.admin.fault("Admin sign-in could not start: \(error)")
            accounts = FixtureAccountService()
        }
        let native = NativeReviewService(
            adminAPI: environment.adminAPIBaseURL, videosAPI: environment.apiBaseURL, accounts: accounts,
            servesAllStaff: isWhole(environment))
        let telemetry = CoreTelemetryService.live(
            environment: environment, bundle: bundle, defaults: defaults,
            userAgentPrefix: AdminApp.userAgent,
            bufferFilename: "admin-telemetry-buffer.json")
        CrashTelemetryHook.install(service: telemetry)
        return AdminServices(
            accounts: accounts, review: native, push: native, telemetry: telemetry,
            passkeys: NativePasskeyService(), authIssuer: environment.authIssuer, site: environment.webBaseURL,
            figures: NativeAdminFigures(adminAPI: environment.adminAPIBaseURL, accounts: accounts),
            decisions: NativeAdminDecisions(adminAPI: environment.adminAPIBaseURL, accounts: accounts, review: native),
            checks: NativeAdminChecks(adminAPI: environment.adminAPIBaseURL, accounts: accounts),
            work: NativeAdminWork(adminAPI: environment.adminAPIBaseURL, accounts: accounts),
            people: NativeAdminPeople(adminAPI: environment.adminAPIBaseURL, accounts: accounts),
            alerts: NativeAdminAlerts(adminAPI: environment.adminAPIBaseURL, accounts: accounts),
            isWhole: isWhole(environment), hasWidgets: false)
    }

    /// Production keeps the review queue alone until the whole app has been tried against QA.
    static func isWhole(_ environment: AppEnvironment) -> Bool { environment.name == "qa" }

    /// What reading the sample board answers with instead, if anything.
    private static func failure(_ defaults: UserDefaults) -> CoreError? {
        let failures: [String: CoreError] = ["offline": .offline, "forbidden": .forbidden, "server": .http(status: 500)]
        return defaults.string(forKey: "AUNFixtureBoardFailure").flatMap { failures[$0] }
    }

    /// A stable id for this install and brand (the push registry key): 8–64 of [A-Za-z0-9_-].
    public static func installID(defaults: UserDefaults = .standard) -> String {
        if let id = defaults.string(forKey: "AUNAdminInstallID") { return id }
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        defaults.set(id, forKey: "AUNAdminInstallID")
        return id
    }
}
