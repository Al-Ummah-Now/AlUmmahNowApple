import AUNCoreBridge
import Foundation

/// Sign-in for the viewer apps (iPhone, iPad, Mac): the Viewer OAuth client of the build, on the brand's URL scheme.
public enum ViewerAccountBootstrap {
    /// The scheme the Viewer clients registered in Auth (`0013_native_clients.sql`).
    public static let callbackScheme = AppBrand.current.urlSchemes.viewer

    /// `-AUNUseFixtures YES` signs in without a browser; `-AUNFixtureSignedIn YES` starts signed in and
    /// `-AUNFixtureDeleteMode` says how deleting the account goes.
    public static func services(defaults: UserDefaults = .standard, bundle: Bundle = .main) -> ViewerAccountServices {
        let environment = AppEnvironment.fromInfoDictionary(bundle.infoDictionary)
        if defaults.bool(forKey: "AUNUseFixtures") {
            let mode = defaults.string(forKey: "AUNFixtureDeleteMode").flatMap(FixtureDeletionService.Mode.init)
            let arabic = AppLanguage.current(defaults: defaults) == .ar
            return .fixtures(
                environment: environment, signedIn: defaults.bool(forKey: "AUNFixtureSignedIn"), deletion: mode ?? .succeed,
                viewer: arabic ? ViewerAccountServices.fixtureViewerArabic : ViewerAccountServices.fixtureViewer)
        }
        let bundleID = bundle.bundleIdentifier ?? AppBrand.current.apps.viewer
        do {
            let accounts = try CoreAccountService.live(
                environment: environment, bundleID: bundleID, callbackScheme: callbackScheme)
            let photo = ViewerProfilePhoto(environment: environment, accounts: accounts)
            let studio = NativeStudioService(baseURL: environment.apiBaseURL, accounts: accounts)
            let videosProfile: any VideosProfileServicing =
                defaults.bool(forKey: "AUNFixtureSignedIn")
                ? FixtureVideosProfileService()
                : NativeVideosProfileService(environment: environment, accounts: accounts)
            return ViewerAccountServices(
                environment: environment, accounts: accounts,
                deletion: NativeDeletionService(
                    apiBaseURL: environment.apiBaseURL, authIssuer: environment.authIssuer, proofs: nil),
                deletionRecords: KeychainDeletionRecords(service: "\(bundleID).deletions"),
                profilePhoto: { try await photo.load(accountID: $0) },
                managedChannels: { try await studio.channels(accountID: $0) },
                videosProfile: videosProfile)
        } catch {
            // No client in this build: the app stays a guest (nothing signs in, nothing is deleted).
            AUNLog.network.fault("Viewer sign-in could not start: \(error)")
            return ViewerAccountServices(environment: environment, accounts: FixtureAccountService())
        }
    }
}
