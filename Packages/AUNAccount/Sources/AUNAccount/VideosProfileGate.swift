import AUNCoreBridge
import Foundation
import Observation

/// Checks once per signed-in account (for the session) whether the user has a Videos profile (`GET /api/profile`),
/// and drives the single-field "Create your profile" flow (`POST /api/profiles`) only when the API answers `404`.
///
/// Fail-safe: `403` (`videos_banned` / `videos_account_pending_deletion`), `401`, transient network/5xx errors,
/// unauthenticated guests and accounts needing re-authentication never show the prompt.
@MainActor @Observable
public final class VideosProfileGate {
    /// Non-nil only when `GET /api/profile` answered `404` for the active account.
    public private(set) var pendingAccount: StudioAccount?
    /// Account restrictions come from the same profile read as the prompt.
    public private(set) var refusal: Refusal?
    /// Bound to the single Display name input; cleared after successful creation.
    public var displayName = "" {
        didSet {
            if errorKey == Self.requiredErrorKey, !trimmedDisplayName.isEmpty {
                errorKey = nil
            }
        }
    }
    public private(set) var isSubmitting = false
    /// L10n key for a validation or submission failure, if any.
    public private(set) var errorKey: String?

    public static let requiredErrorKey = "profile.create.validation.displayNameRequired"

    private let service: any VideosProfileServicing
    private let timezoneProvider: @Sendable () -> String
    private var verifiedAccountIDs: Set<String> = []
    private var checkGeneration = 0

    public init(
        service: any VideosProfileServicing,
        timezoneProvider: @escaping @Sendable () -> String = { TimeZone.current.identifier }
    ) {
        self.service = service
        self.timezoneProvider = timezoneProvider
    }

    public var trimmedDisplayName: String {
        displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var canSubmit: Bool {
        !trimmedDisplayName.isEmpty && !isSubmitting
    }

    public func isVerified(_ accountID: String) -> Bool {
        verifiedAccountIDs.contains(accountID)
    }

    /// Pre-fills from Auth display name when non-empty and not an email address.
    public static func prefillDisplayName(from account: StudioAccount) -> String {
        guard let raw = account.displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
            !raw.isEmpty,
            !raw.contains("@")
        else { return "" }
        if let email = account.email?.trimmingCharacters(in: .whitespacesAndNewlines),
            !email.isEmpty,
            raw.caseInsensitiveCompare(email) == .orderedSame
        {
            return ""
        }
        return raw
    }

    /// Checks whether `account` has a Videos profile. Skips guests, accounts needing re-auth, and accounts already
    /// verified in this session.
    public func check(account: StudioAccount?, refresh: Bool = false) async {
        checkGeneration += 1
        let generation = checkGeneration

        guard let account, !account.needsReauth else {
            clearPrompt()
            return
        }
        if !refresh && verifiedAccountIDs.contains(account.id) {
            clearPrompt()
            return
        }
        if pendingAccount?.id == account.id {
            return
        }
        clearPrompt()

        let status = await service.status(accountID: account.id)
        guard generation == checkGeneration else { return }

        refusal = nil
        switch status {
        case .exists:
            verifiedAccountIDs.insert(account.id)
            clearPrompt()
        case .missing:
            verifiedAccountIDs.remove(account.id)
            displayName = Self.prefillDisplayName(from: account)
            errorKey = nil
            pendingAccount = account
        case .refused(let reason):
            refusal = reason
            clearPrompt()
        case .unavailable:
            // Fail-safe: never prompt on 403 (videos_banned / videos_account_pending_deletion), 401, or transient errors.
            clearPrompt()
        }
    }

    /// Validates the Display name and submits `POST /api/profiles`. Returns `true` when created and dismissed.
    @discardableResult
    public func submit(onCreated: ((_ accountID: String, _ displayName: String) async -> Void)? = nil) async -> Bool {
        guard let account = pendingAccount, !isSubmitting else { return false }
        let trimmed = trimmedDisplayName
        guard !trimmed.isEmpty else {
            errorKey = Self.requiredErrorKey
            return false
        }

        isSubmitting = true
        errorKey = nil
        let generation = checkGeneration
        defer { isSubmitting = false }

        do {
            try await service.create(accountID: account.id, displayName: trimmed, timezone: timezoneProvider())
            guard generation == checkGeneration, pendingAccount?.id == account.id else { return false }
            verifiedAccountIDs.insert(account.id)
            clearPrompt()
            await onCreated?(account.id, trimmed)
            return true
        } catch let error as CoreError {
            guard generation == checkGeneration, pendingAccount?.id == account.id else { return false }
            switch error {
            case .refused(let refusal) where refusal.isAccountState:
                // Account became banned or pending deletion: fail-safe dismiss.
                clearPrompt()
            case .signInRequired, .cancelled:
                clearPrompt()
            case .offline:
                errorKey = "profile.create.error.offline"
            case .invalid:
                errorKey = Self.requiredErrorKey
            default:
                errorKey = "profile.create.error.failed"
            }
            return false
        } catch {
            guard generation == checkGeneration, pendingAccount?.id == account.id else { return false }
            AUNLog.network.error("Creating the Videos profile failed: \(error)")
            errorKey = "profile.create.error.failed"
            return false
        }
    }

    /// Clears any active prompt and invalidates in-flight checks (called on sign-out).
    public func reset() {
        refusal = nil
        checkGeneration += 1
        clearPrompt()
    }

    /// Forgets the session verification cache for a deleted account so a future sign-in checks again.
    public func forget(accountID: String) {
        verifiedAccountIDs.remove(accountID)
        if pendingAccount?.id == accountID {
            checkGeneration += 1
            clearPrompt()
        }
    }

    private func clearPrompt() {
        pendingAccount = nil
        displayName = ""
        errorKey = nil
    }
}
