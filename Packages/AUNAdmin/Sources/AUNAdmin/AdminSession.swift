import AUNCoreBridge
import AUNStudio
import Foundation
import Observation

/// Sign-in, the staff check, the device lock and step-up (wiki AUN-ADMIN-NATIVE, Auth).
@MainActor @Observable
public final class AdminSession {
    public enum Phase: Equatable {
        case loading, signedOut, locked, checking, notStaff, ready
        /// The staff check could not run (offline or a server error): retry.
        case unverified
        /// Staff, but the site now asks for a passkey sign-in.
        case needsPasskey
    }

    let launchID = UUID()

    private let phaseState = StoredFirst(Phase.loading)
    public private(set) var phase: Phase {
        get { phaseState.value }
        set {
            let oldValue = phaseState.value
            phaseState.value = newValue
            if newValue != oldValue { LaunchClock.mark("session \(launchID) phase \(oldValue) -> \(newValue)") }
        }
    }
    public private(set) var account: StudioAccount?
    public private(set) var profile: StaffProfile?
    /// The review queue, loaded with the staff check so the screen after it opens with its rows. Loading it from the
    /// shell instead cost a full main-thread round trip behind the shell's first layout, seconds on a busy CI runner.
    public private(set) var queue: QueueModel?
    public private(set) var isSigningIn = false
    public private(set) var isAddingPasskey = false
    /// False once Auth said adding a passkey is not offered (`feature_off`): the entry point is hidden.
    public private(set) var canAddPasskey = true
    /// An in-app message about a passkey sign-in or "Add a passkey".
    public var passkeyDialog: PasskeyDialog?
    /// An L10n key to show on the current screen.
    public var notice: String?
    /// The last sign-in or step-up; high-risk actions need one within 15 minutes.
    public private(set) var signedInAt: Date?

    public let services: AdminServices
    public let installID: String
    public let network: NetworkMonitor
    let lock: any DeviceUnlocking
    let policy = LockPolicy()
    private let authenticator: any WebAuthenticating
    private let passkeyAuthenticator: any PasskeyAuthenticating
    private let now: () -> Date
    private var backgroundedAt: Date?

    public init(
        services: AdminServices, authenticator: any WebAuthenticating,
        passkeyAuthenticator: any PasskeyAuthenticating = SystemPasskeyAuthenticator(), lock: any DeviceUnlocking,
        installID: String, network: NetworkMonitor, now: @escaping () -> Date = Date.init
    ) {
        self.services = services
        self.network = network
        self.authenticator = authenticator
        self.passkeyAuthenticator = passkeyAuthenticator
        self.lock = lock
        self.installID = installID
        self.now = now
        LaunchClock.mark("session \(launchID) created")
    }

    public var isSenior: Bool { profile?.isSeniorReviewer ?? false }
    /// No decisions offline (AD8).
    public var isOffline: Bool { !network.isOnline }

    public func start() async {
        LaunchClock.mark("session \(launchID) start")
        do {
            account = try await services.accounts.activeAccount()
            LaunchClock.mark("account read")
        } catch {
            AUNLog.admin.error("Reading the account failed: \(error)")
        }
        // Always locked on open: the device unlock comes before anything is shown.
        phase = account == nil ? .signedOut : .locked
    }

    // MARK: Lock

    public func unlock(reason: String) async {
        guard phase == .locked else { return }
        guard await lock.unlock(reason: reason) else {
            notice = "admin.lock.failed"
            return
        }
        notice = nil
        if profile == nil { await checkStaff() } else { phase = .ready }
    }

    public func enteredBackground() { backgroundedAt = now() }

    public func becameActive() {
        defer { backgroundedAt = nil }
        guard [.ready, .notStaff, .unverified, .needsPasskey].contains(phase) else { return }
        if policy.needsUnlock(backgroundedAt: backgroundedAt, now: now()) { phase = .locked }
    }

    // MARK: Sign-in

    public func signIn() async {
        guard !isSigningIn else { return }
        guard lock.hasPasscode() else {
            notice = "admin.signIn.noPasscode"
            return
        }
        isSigningIn = true
        defer { isSigningIn = false }
        do {
            let request = try await services.accounts.beginSignIn(.standard)
            let redirect = try await authenticator.authenticate(request)
            try await adopt(try await services.accounts.completeSignIn(redirect: redirect))
            notice = nil
            await checkStaff()
        } catch {
            if (error as? CoreError) != .cancelled { notice = "admin.signIn.failed" }
            AUNLog.admin.error("Sign-in failed: \(error)")
        }
    }

    /// The account just signed in. When it is someone else's (the passkey page asks while an account is still there), the one
    /// before leaves this device with its alerts, or nothing changes: two staff sign-ins never stay side by side.
    private func adopt(_ signed: StudioAccount) async throws {
        if let before = account, before.id != signed.id {
            do {
                _ = try await services.accounts.switchAccount(to: before.id)
                // A sign-in that has ended can say nothing more; the new account takes this device over when it registers.
                do { try await services.push.unregister(installID: installID) } catch CoreError.signInRequired {}
                try await services.accounts.signOut(before.id)
            } catch {
                try? await services.accounts.signOut(signed.id)
                throw error
            }
            (account, profile, queue, phase) = (nil, nil, nil, .signedOut)
            _ = try await services.accounts.switchAccount(to: signed.id)
        }
        account = signed
        signedInAt = now()
    }

    // MARK: Passkeys

    var passkeys: PasskeyFlow {
        PasskeyFlow(
            accounts: services.accounts, service: services.passkeys, authenticator: passkeyAuthenticator,
            web: authenticator, issuer: services.authIssuer)
    }

    /// Signs in with a passkey from this device, a password manager, a phone or a security key (no browser).
    public func signInWithPasskey() async {
        guard !isSigningIn else { return }
        guard lock.hasPasscode() else {
            notice = "admin.signIn.noPasscode"
            return
        }
        isSigningIn = true
        defer { isSigningIn = false }
        do {
            try await adopt(try await passkeys.signIn(.standard))
            notice = nil
            await checkStaff()
        } catch {
            AUNLog.admin.error("Passkey sign-in failed: \(error)")
            passkeyDialog = PasskeyDialog.signInFailure(error)
        }
    }

    /// Adds a passkey to the reviewer's account. A sign-in older than 15 minutes is renewed first (the same step-up
    /// as high-risk actions), then the passkey is added once more.
    public func addPasskey() async {
        guard account != nil, !isAddingPasskey else { return }
        isAddingPasskey = true
        defer { isAddingPasskey = false }
        do {
            _ = try await passkeys.register()
            passkeyDialog = .added
        } catch {
            AUNLog.admin.error("Adding a passkey failed: \(error)")
            if (error as? PasskeyError) == .featureOff { canAddPasskey = false }
            passkeyDialog = PasskeyDialog.registerFailure(error)
        }
    }

    /// Runs the follow-up a passkey dialog offered.
    public func perform(_ action: PasskeyDialog.Action) async {
        passkeyDialog = nil
        switch action {
        case .signInAnotherWay: await signIn()
        case .signInAgain:
            guard await requireRecentSignIn(force: true) else { return }
            await addPasskey()
            if passkeyDialog?.action == .signInAgain { passkeyDialog = PasskeyDialog.registerFailure(PasskeyError.failed(nil)) }
        // Opened by the dialog itself, in the browser.
        case .openSetupPage: break
        }
    }

    /// The server's answer to "is this person staff, and which role": `GET /api/me`, on every launch.
    /// It runs in its own task: "checking" takes the lock page off the screen, which cancels the task the unlock came from.
    public func checkStaff() async {
        await Task { await askWhoThisIs() }.value
    }

    private func askWhoThisIs() async {
        phase = .checking
        do {
            profile = try await services.review.profile()
            let queue = QueueModel(service: services.review, senior: isSenior)
            await queue.load()
            self.queue = queue
            phase = .ready
        } catch ReviewError.notStaff {
            profile = nil
            phase = .notStaff
        } catch ReviewError.passkeyRequired {
            passkeyIsNeeded()
        } catch CoreError.signInRequired {
            await signInEnded()
        } catch {
            AUNLog.admin.error("Staff check failed: \(error)")
            phase = .unverified
        }
    }

    /// The server no longer accepts the sign-in: back to the first page, which says so.
    func signInEnded() async {
        guard account != nil else { return }
        await signOut()
        notice = "admin.signIn.expired"
    }

    /// The site takes nothing from this account until it has signed in with a passkey.
    func passkeyIsNeeded() {
        guard account != nil else { return }
        profile = nil
        queue = nil
        // An answer may come after the app has locked itself: the lock stays, and unlocking checks the account again.
        if phase == .ready || phase == .checking { phase = .needsPasskey }
    }

    /// Signs out here, removes this device from push and revokes the refresh token.
    public func signOut() async {
        try? await services.push.unregister(installID: installID)
        if let id = account?.id {
            do { try await services.accounts.signOut(id) } catch { AUNLog.admin.error("Sign-out failed: \(error)") }
        }
        account = nil
        profile = nil
        queue = nil
        signedInAt = nil
        phase = .signedOut
    }

    // MARK: Step-up

    public var stepUpIsFresh: Bool { policy.stepUpIsFresh(signedInAt, now: now()) }

    /// A sign-in within 15 minutes for revealing a minor item and approving an escalated one (AD5). Reopens the
    /// sign-in sheet with `prompt=login&max_age=900` when the last one is older; the server checks `auth_time`.
    public func requireRecentSignIn(force: Bool = false) async -> Bool {
        if !force, stepUpIsFresh { return true }
        guard let current = account else { return false }
        do {
            let request = try await services.accounts.beginSignIn(.stepUp(maxAge: Int(policy.stepUpWindow)))
            let redirect = try await authenticator.authenticate(request)
            let signed = try await services.accounts.completeSignIn(redirect: redirect)
            guard signed.id == current.id else {
                // Someone else signed in on the sheet: keep the reviewer, drop the other account.
                try? await services.accounts.signOut(signed.id)
                _ = try? await services.accounts.switchAccount(to: current.id)
                notice = "admin.stepUp.otherAccount"
                return false
            }
            signedInAt = now()
            return true
        } catch {
            if (error as? CoreError) != .cancelled { notice = "admin.stepUp.failed" }
            return false
        }
    }
}
