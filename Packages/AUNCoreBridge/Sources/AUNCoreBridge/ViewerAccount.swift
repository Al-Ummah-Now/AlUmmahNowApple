import Foundation

/// What the viewer apps sign in and delete an account with. `aun-auth` implements `accounts` (AUNCoreKit).
public struct ViewerAccountServices: Sendable {
    public var environment: AppEnvironment
    public var accounts: any AccountServicing
    public var deletion: any DeletionServicing
    public var deletionRecords: any DeletionRecordStoring

    public init(
        environment: AppEnvironment, accounts: any AccountServicing,
        deletion: any DeletionServicing = UnavailableDeletionService(),
        deletionRecords: any DeletionRecordStoring = MemoryDeletionRecords()
    ) {
        self.environment = environment
        self.accounts = accounts
        self.deletion = deletion
        self.deletionRecords = deletionRecords
    }

    /// The viewer that fixture runs sign in as.
    public static let fixtureViewer = StudioAccount(
        id: "fixture-viewer", email: "maryam.siddiqui@example.org", displayName: "Maryam Siddiqui")

    /// The same fixture viewer as an Arabic-speaking account names herself, for the Arabic UI tests and review frames.
    public static let fixtureViewerArabic = StudioAccount(
        id: "fixture-viewer", email: "maryam.siddiqui@example.org", displayName: "مريم صدّيقي")

    /// Hermetic accounts for UI tests, snapshots and previews: signed in as `fixtureViewer` when `signedIn`.
    public static func fixtures(
        environment: AppEnvironment = .qa, signedIn: Bool = false, deletion: FixtureDeletionService.Mode = .succeed,
        viewer: StudioAccount = fixtureViewer
    ) -> ViewerAccountServices {
        ViewerAccountServices(
            environment: environment,
            accounts: FixtureAccountService(signedIn: signedIn ? [viewer] : [], firstAccount: viewer),
            deletion: FixtureDeletionService(mode: deletion), deletionRecords: MemoryDeletionRecords())
    }
}

/// `AuthSessionProviding` on the signed-in account: every viewer service asks it for the bearer token. Signed out, or
/// with a refresh token the server refused, it answers nil and the services act as for a guest.
public struct AccountAuthSession: AuthSessionProviding {
    private let accounts: any AccountServicing

    public init(accounts: any AccountServicing) { self.accounts = accounts }

    public func accessToken() async throws -> String? {
        do {
            return try await accounts.accessToken()
        } catch let error as CoreError where error == .signInRequired {
            return nil
        }
    }

    public func currentUserID() async throws -> String? {
        guard try await accessToken() != nil else { return nil }
        return try await accounts.activeAccount()?.id
    }
}
