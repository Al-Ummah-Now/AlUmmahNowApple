import Foundation

/// What the viewer apps sign in and delete an account with. `aun-auth` implements `accounts` (AUNCoreKit).
public struct ViewerAccountServices: Sendable {
    public var environment: AppEnvironment
    public var accounts: any AccountServicing
    public var profilePhoto: @Sendable (String) async throws -> URL?
    public var managedChannels: @Sendable (String) async throws -> [StudioChannel]
    public var videosProfile: any VideosProfileServicing
    public var deletion: any DeletionServicing
    public var deletionRecords: any DeletionRecordStoring

    public init(
        environment: AppEnvironment, accounts: any AccountServicing,
        deletion: any DeletionServicing = UnavailableDeletionService(),
        deletionRecords: any DeletionRecordStoring = MemoryDeletionRecords(),
        profilePhoto: @escaping @Sendable (String) async throws -> URL? = { _ in nil },
        managedChannels: @escaping @Sendable (String) async throws -> [StudioChannel] = { _ in [] },
        videosProfile: any VideosProfileServicing = FixtureVideosProfileService()
    ) {
        self.profilePhoto = profilePhoto
        self.managedChannels = managedChannels
        self.videosProfile = videosProfile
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
            deletion: FixtureDeletionService(mode: deletion), deletionRecords: MemoryDeletionRecords(),
            profilePhoto: { _ in Bundle.module.url(forResource: "profile-moon", withExtension: "png", subdirectory: "thumbs") },
            managedChannels: { _ in
                // The two channels a creator usually runs; the Studio fixture's moderation desk is not one of them.
                FixtureStudioService.channels.prefix(2).map {
                    var channel = $0
                    if channel.id == "fixture-channel" {
                        channel.avatarURL = Bundle.module.url(
                            forResource: "channel-logo", withExtension: "png", subdirectory: "thumbs")
                    }
                    return channel
                }
            })
    }
}

/// The last sign-in on this device ended by itself (revoked, expired), and nobody signed in or out since. The app shows
/// signed out then, but the person is not one without an account.
public final class EndedSignIn: @unchecked Sendable {
    static let key = "AUNSignInEnded"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var isSet: Bool {
        get { defaults.bool(forKey: Self.key) }
        set { if newValue { defaults.set(true, forKey: Self.key) } else { defaults.removeObject(forKey: Self.key) } }
    }
}

/// `AuthSessionProviding` on the signed-in account: every viewer service asks it for the bearer token. Signed out, or
/// with a refresh token the server refused, it answers nil and the services act as for a guest.
public struct AccountAuthSession: AuthSessionProviding {
    private let accounts: any AccountServicing
    private let endedSignIn: EndedSignIn?

    public init(accounts: any AccountServicing, endedSignIn: EndedSignIn? = nil) {
        self.accounts = accounts
        self.endedSignIn = endedSignIn
    }

    public func accessToken() async throws -> String? {
        do {
            return try await accounts.accessToken()
        } catch let error as CoreError where error == .signInRequired {
            return nil
        }
    }

    public func viewerCredentials() async throws -> ViewerCredentials {
        guard let account = try await accounts.activeAccount() else {
            return ViewerCredentials(token: nil, channelID: nil)
        }
        return try await ViewerCredentials(token: accounts.accessToken(for: account.id), channelID: account.activeChannelID)
    }

    /// An account whose sign-in ended answers `accessToken` like a guest, so the account itself is asked for.
    public func standing() async -> ViewerStanding {
        do {
            guard try await accounts.activeAccount() != nil else { return endedSignIn?.isSet == true ? .noToken : .guest }
            guard let token = try await accounts.accessToken(), !token.isEmpty else { return .noToken }
            return .signedIn(token: token)
        } catch {
            return .noToken
        }
    }

    public func currentUserID() async throws -> String? {
        guard try await accessToken() != nil else { return nil }
        return try await accounts.activeAccount()?.id
    }
}
