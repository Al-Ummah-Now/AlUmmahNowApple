import AUNCoreBridge
import Foundation
import Observation

/// The signed-in viewer of the iPhone, iPad and Mac apps: one account, as on the website. Sign-in is the same Auth PKCE
/// flow as Studio (the system web authentication session, the Viewer OAuth client); signing out revokes the refresh
/// token; deleting the account is `AccountDeletion`, the same state machine as Studio and the web.
@MainActor @Observable
public final class ViewerSession {
    public enum Phase: Equatable, Sendable { case loading, signedOut, signedIn }

    private let phaseState = StoredFirst(Phase.loading)
    public private(set) var phase: Phase {
        get { phaseState.value }
        set { phaseState.value = newValue }
    }
    /// The device's account could not be read: the app acts as for a guest, but nobody signed out.
    public private(set) var isUnread = false
    public private(set) var account: StudioAccount?
    public private(set) var isSigningIn = false
    public var isDeletingAccount = false
    /// Deletions that started on this device and are not finished.
    public private(set) var openDeletions: [DeletionRecord] = []
    /// A message for the person, by L10n key.
    public var notice: String?
    /// Changes with every sign-in and sign-out, so screens read their signed-in state again.
    public private(set) var generation: Int {
        get { generationState.value }
        set { generationState.value = newValue }
    }
    private let generationState = StoredFirst(0)

    public let services: ViewerAccountServices
    /// The bearer token for every viewer service (`CoreBridge.auth`).
    public let auth: AccountAuthSession
    /// Checks `GET /api/profile` once signed in and prompts to create a profile if `404`.
    public let profileGate: VideosProfileGate
    /// Before the account's refresh token is revoked (sign-out, deletion): the push registration leaves with it.
    public var onBeforeSignOut: ((_ bearerToken: String?) async -> Void)?
    private let authenticator: any WebAuthenticating
    private let endedSignIn: EndedSignIn
    @ObservationIgnored public private(set) lazy var deletion = AccountDeletion(
        records: services.deletionRecords, service: services.deletion, device: self)

    public init(services: ViewerAccountServices, authenticator: any WebAuthenticating, endedSignIn: EndedSignIn = EndedSignIn()) {
        self.endedSignIn = endedSignIn
        self.services = services
        self.authenticator = authenticator
        auth = AccountAuthSession(accounts: services.accounts, endedSignIn: endedSignIn)
        profileGate = VideosProfileGate(service: services.videosProfile)
    }

    public private(set) var channels: [StudioChannel] = []
    public var actingChannel: StudioChannel? { channels.first { $0.id == account?.activeChannelID } }
    public var personalName: String? {
        guard let name = account?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
            !name.isEmpty, !name.contains("@")
        else { return nil }
        return name
    }
    public var identityKey: String? { actingChannel?.id ?? account.map { "user:\($0.id)" } }

    public func refreshChannels() async {
        guard let id = account?.id else { return }
        do {
            let available = try await services.managedChannels(id).filter { !$0.isSuspended }
            guard account?.id == id else { return }
            channels = available
            if account?.activeChannelID != nil && actingChannel == nil { await actAs(nil) }
        } catch {
            AUNLog.network.error("Loading viewer channels failed")
        }
    }

    public func actAs(_ channel: StudioChannel?) async {
        guard let id = account?.id, channel == nil || channels.contains(where: { $0.id == channel?.id }) else { return }
        do {
            try await services.accounts.setActiveChannel(channel?.id)
            guard account?.id == id else { return }
            account?.activeChannelID = channel?.id
            generation += 1
        } catch {
            notice = "viewer.account.identityFailed"
        }
    }

    public private(set) var profilePhotoURL: URL?

    public func refreshProfilePhoto() async {
        guard let id = account?.id else { return }
        do {
            let url = try await services.profilePhoto(id)
            if account?.id == id { profilePhotoURL = url }
        } catch {
            AUNLog.network.error("Reading the viewer profile photo failed")
        }
    }

    public var isSignedIn: Bool { phase == .signedIn }

    /// Settles what an earlier run left of a deletion, then shows the account this device holds.
    public func start() async {
        await settleDeletions()
        account = await activeAccount()
        await refreshChannels()
        phase = account == nil ? .signedOut : .signedIn
        generation += 1
        await profileGate.check(account: account)
    }

    public func signIn() async {
        guard !isSigningIn, !isDeletingAccount else { return }
        isSigningIn = true
        defer { isSigningIn = false }
        notice = nil
        do {
            let request = try await services.accounts.beginSignIn(.standard)
            let redirect = try await authenticator.authenticate(request)
            let signedIn = try await services.accounts.completeSignIn(redirect: redirect)
            accountIsLive(signedIn.id)
            // One account, as on the web: anyone else this device still held leaves.
            for other in (try? await services.accounts.accounts()) ?? [] where other.id != signedIn.id {
                try? await services.accounts.signOut(other.id)
            }
            account = signedIn
            await refreshChannels()
            isUnread = false
            phase = .signedIn
            generation += 1
            await profileGate.check(account: signedIn)
        } catch {
            if (error as? CoreError) == .cancelled { return }
            AUNLog.network.error("Viewer sign-in failed: \(error)")
            notice = "viewer.account.signInFailed"
        }
    }

    /// Updates the in-memory account name immediately after creating the Videos profile.
    public func didCreateVideosProfile(accountID: String, displayName: String) {
        guard account?.id == accountID else { return }
        account?.displayName = displayName
    }

    /// Signs out of this device and revokes the refresh token. Never blocked by the network.
    public func signOut() async {
        guard let id = account?.id, !isDeletingAccount else { return }
        if let onBeforeSignOut { await onBeforeSignOut(try? await services.accounts.accessToken()) }
        do {
            try await services.accounts.signOut(id)
        } catch {
            AUNLog.network.error("Viewer sign-out failed: \(error)")
        }
        showSignedOut()
    }

    private func showSignedOut() {
        profileGate.reset()
        profilePhotoURL = nil
        channels = []
        account = nil
        isUnread = false
        phase = .signedOut
        generation += 1
    }

    /// The refresh token was refused (deleted elsewhere, revoked by staff): the app shows signed out.
    public func sessionEnded() async {
        guard let id = account?.id else { return }
        endedSignIn.isSet = true
        try? await services.accounts.signOut(id)
        showSignedOut()
        notice = "viewer.account.sessionEnded"
    }

    private func activeAccount() async -> StudioAccount? {
        isUnread = false
        do {
            guard let active = try await services.accounts.activeAccount() else { return nil }
            let deleted = Set(((try? services.deletionRecords.all()) ?? []).filter { $0.stage == .deleted }.map(\.accountID))
            return deleted.contains(active.id) ? nil : active
        } catch {
            AUNLog.network.error("Reading the viewer account failed: \(error)")
            isUnread = true
            return nil
        }
    }

    // MARK: Deletion records

    @discardableResult
    func settleDeletions() async -> [String] {
        var gone: [String] = []
        do {
            for settled in try await deletion.settle() {
                switch settled {
                case .deleted(let record):
                    gone.append(record.accountID)
                    notice = Self.deletedNotice(contentErased: record.stage >= .contentErased)
                case .cleaned(let record): gone.append(record.accountID)
                case .open, .unknown: break
                }
            }
        } catch {
            AUNLog.network.error("Deletion records unreadable: \(error)")
        }
        refreshDeletions()
        return gone
    }

    /// Asks what became of a deletion whose answer was lost.
    public func checkDeletions() async {
        guard !isDeletingAccount, !isSigningIn else { return }
        notice = nil
        let gone = await settleDeletions()
        if let id = account?.id, gone.contains(id) { showSignedOut() }
        if notice == nil, openDeletions.contains(where: { $0.stage == .deleteSent }) {
            notice = "studio.deleteAccount.stillUnknown"
        }
    }

    /// A sign-in of the account just worked, so it exists: a finished deletion of it belongs to the past.
    private func accountIsLive(_ accountID: String) {
        endedSignIn.isSet = false
        guard let record = try? services.deletionRecords.all().first(where: { $0.accountID == accountID }),
            record.stage >= .deleteSent
        else { return }
        if record.stage == .deleted {
            try? services.deletionRecords.remove(accountID)
        } else {
            var open = record
            open.stage = .contentErased
            try? services.deletionRecords.save(open)
        }
        refreshDeletions()
    }

    static func deletedNotice(contentErased: Bool) -> String {
        contentErased ? "viewer.account.deleted" : "studio.deleteAccount.doneElsewhere"
    }
}

extension ViewerSession: AccountDeletionHost {
    /// A viewer account owns no channel in this app's eyes; the dialog says nothing about channels.
    public var ownedChannelCount: Int? { 0 }

    public func openDeletion(of accountID: String?) -> DeletionRecord? {
        openDeletions.first { $0.accountID == accountID }
    }

    public func refreshDeletions() {
        do {
            openDeletions = try services.deletionRecords.all().filter { $0.stage.started && $0.stage != .deleted }
        } catch {
            AUNLog.network.error("Deletion records unreadable: \(error)")
        }
    }

    public func accountDeleted(_ accountID: String, leftover: Set<DeletionLeftover>, contentErased: Bool) async {
        profileGate.forget(accountID: accountID)
        refreshDeletions()
        if account?.id == accountID { showSignedOut() }
        notice = Self.deletedNotice(contentErased: contentErased)
    }

    public func stepUp(for accountID: String) async -> AccountStepUp {
        isSigningIn = true
        defer { isSigningIn = false }
        let started = ContinuousClock.now
        do {
            let request = try await services.accounts.beginSignIn(.stepUp(maxAge: AccountDeletion.firstMaxAge))
            guard let state = OAuthState.of(request.url) else { return .failed }
            let redirect = try await authenticator.authenticate(request)
            guard OAuthState.of(redirect) == state, ContinuousClock.now - started < .seconds(300) else { return .failed }
            let signedIn = try await services.accounts.completeSignIn(redirect: redirect)
            accountIsLive(signedIn.id)
            if signedIn.id == accountID { return .same }
            // Someone else signed in: the viewer holds one account, so they become it.
            for other in (try? await services.accounts.accounts()) ?? [] where other.id != signedIn.id {
                try? await services.accounts.signOut(other.id)
            }
            account = signedIn
            await refreshChannels()
            isUnread = false
            phase = .signedIn
            generation += 1
            await profileGate.check(account: signedIn)
            return .other(restored: false)
        } catch {
            AUNLog.network.error("Sign-in for a deletion failed: \(error)")
            return (error as? CoreError) == .cancelled ? .cancelled : .failed
        }
    }

    public func tell(_ key: String) { notice = key }
}

extension ViewerSession: DeletionDevice {
    public func session(of accountID: String) async throws -> DeletionSession {
        guard let active = try await services.accounts.activeAccount() else { return .none }
        guard active.id == accountID, account?.id == accountID else { return .otherAccount }
        guard !active.needsReauth, let token = try await services.accounts.accessToken() else { return .none }
        return .token(token)
    }

    // The viewer uploads nothing.
    public func holdUploads(of accountID: String) async throws {}
    public func releaseUploads(of accountID: String) {}
    public func purgeUploads(of accountID: String) throws {}

    public func endSession(of accountID: String) async throws {
        guard try await services.accounts.accounts().contains(where: { $0.id == accountID }) else { return }
        if account?.id == accountID, let onBeforeSignOut {
            await onBeforeSignOut(try? await services.accounts.accessToken())
        }
        try await services.accounts.signOut(accountID)
    }

    public func forgetChoices(of accountID: String) {}
}
