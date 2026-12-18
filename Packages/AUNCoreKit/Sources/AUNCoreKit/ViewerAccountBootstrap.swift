import AUNCoreBridge
import Foundation

/// Sign-in for the viewer apps (iPhone, iPad, Mac): the Viewer OAuth client of the build, `alummahnow://auth/callback`.
public enum ViewerAccountBootstrap {
    /// The scheme the Viewer clients registered in Auth (`0013_native_clients.sql`).
    public static let callbackScheme = "alummahnow"

    /// `-AUNUseFixtures YES` signs in without a browser; `-AUNFixtureSignedIn YES` starts signed in and
    /// `-AUNFixtureDeleteMode` says how deleting the account goes.
    public static func services(defaults: UserDefaults = .standard, bundle: Bundle = .main) -> ViewerAccountServices {
        let environment = AppEnvironment.fromInfoDictionary(bundle.infoDictionary)
        if defaults.bool(forKey: "AUNUseFixtures") {
            let mode = defaults.string(forKey: "AUNFixtureDeleteMode").flatMap(FixtureDeletionService.Mode.init)
            let arabic = defaults.string(forKey: "AUNLanguage") == "ar"
            return .fixtures(
                environment: environment, signedIn: defaults.bool(forKey: "AUNFixtureSignedIn"), deletion: mode ?? .succeed,
                viewer: arabic ? ViewerAccountServices.fixtureViewerArabic : ViewerAccountServices.fixtureViewer)
        }
        let bundleID = bundle.bundleIdentifier ?? "net.alummahnow.viewer"
        do {
            let accounts = try CoreAccountService.live(
                environment: environment, bundleID: bundleID, callbackScheme: callbackScheme)
            return ViewerAccountServices(
                environment: environment, accounts: accounts,
                deletion: NativeDeletionService(
                    apiBaseURL: environment.apiBaseURL, authIssuer: environment.authIssuer, proofs: nil),
                deletionRecords: KeychainDeletionRecords(service: "\(bundleID).deletions"))
        } catch {
            // No client in this build: the app stays a guest (nothing signs in, nothing is deleted).
            AUNLog.network.fault("Viewer sign-in could not start: \(error)")
            return ViewerAccountServices(environment: environment, accounts: FixtureAccountService())
        }
    }
}
