import Foundation

/// Outcome of checking whether the signed-in account has a Videos profile (`GET /api/profile`).
public enum VideosProfileStatus: Equatable, Sendable {
    /// The Videos profile exists (`200`).
    case exists
    /// No Videos profile yet (`404`): prompt the person to create one.
    case missing
    /// Account-wide videos refusal (`403` `videos_banned` or `videos_account_pending_deletion`).
    case refused(Refusal)
    /// Unauthenticated (`401`), forbidden (`403` without a known refusal), offline, or transient error: fail-safe.
    case unavailable
}

/// Checks and creates the signed-in account's Videos profile (`GET /api/profile`, `POST /api/profiles`).
public protocol VideosProfileServicing: Sendable {
    func status(accountID: String) async -> VideosProfileStatus
    func create(accountID: String, displayName: String, timezone: String) async throws
}

/// Calls `GET /api/profile` and `POST /api/profiles` against `api-videos` with the account's bearer token.
public struct NativeVideosProfileService: VideosProfileServicing {
    private let client: StudioHTTPClient

    public init(
        environment: AppEnvironment, accounts: any AccountServicing, session: URLSession = .shared,
        proofs: (any NativeProofProviding)? = nil
    ) {
        client = StudioHTTPClient(baseURL: environment.apiBaseURL, accounts: accounts, session: session, proofs: proofs)
    }

    public func status(accountID: String) async -> VideosProfileStatus {
        do {
            _ = try await client.sendRaw(.get, "/api/profile", accountID: accountID)
            return .exists
        } catch let error as CoreError {
            switch error {
            case .notFound:
                return .missing
            case .refused(let refusal):
                return .refused(refusal)
            case .signInRequired, .cancelled, .featureOff, .forbidden, .offline, .http, .decoding, .upload, .invalid, .conflict:
                return .unavailable
            }
        } catch {
            AUNLog.network.error("Checking the Videos profile failed: \(error)")
            return .unavailable
        }
    }

    public func create(accountID: String, displayName: String, timezone: String) async throws {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CoreError.invalid("displayName") }
        let body = CreateProfileBody(displayName: trimmed, timezone: timezone)
        _ = try await client.sendRaw(.post, "/api/profiles", body: body, accountID: accountID)
    }

    private struct CreateProfileBody: Encodable {
        let displayName: String
        let timezone: String
    }
}

/// In-memory Videos profile service for UI test fixtures, previews and unit tests.
/// Defaults to `.exists` so UI test fixture runs (`-AUNUseFixtures` / `-AUNFixtureSignedIn`) never interrupt with a prompt.
public actor FixtureVideosProfileService: VideosProfileServicing {
    public struct CreatedProfile: Equatable, Sendable {
        public let accountID: String
        public let displayName: String
        public let timezone: String

        public init(accountID: String, displayName: String, timezone: String) {
            self.accountID = accountID
            self.displayName = displayName
            self.timezone = timezone
        }
    }

    private var statuses: [String: VideosProfileStatus]
    private var defaultStatus: VideosProfileStatus
    private var createError: (any Error)?
    public private(set) var statusChecks: [String] = []
    public private(set) var createdProfiles: [CreatedProfile] = []

    /// Without a status every account has its profile; `-AUNFixtureNoProfile YES` shows the page that creates one.
    public init(
        initialStatus: VideosProfileStatus? = nil,
        statuses: [String: VideosProfileStatus] = [:],
        createError: (any Error)? = nil
    ) {
        self.defaultStatus = initialStatus ?? (UserDefaults.standard.bool(forKey: "AUNFixtureNoProfile") ? .missing : .exists)
        self.statuses = statuses
        self.createError = createError
    }

    public func status(accountID: String) async -> VideosProfileStatus {
        statusChecks.append(accountID)
        return statuses[accountID] ?? defaultStatus
    }

    public func create(accountID: String, displayName: String, timezone: String) async throws {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CoreError.invalid("displayName") }
        if let createError { throw createError }
        createdProfiles.append(CreatedProfile(accountID: accountID, displayName: trimmed, timezone: timezone))
        statuses[accountID] = .exists
    }

    public func setStatus(_ status: VideosProfileStatus, for accountID: String) {
        statuses[accountID] = status
    }

    public func setCreateError(_ error: (any Error)?) {
        createError = error
    }
}
