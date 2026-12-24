import AUNCoreBridge
import Foundation
import Observation

/// Signed-in accounts, the active one, and the channel Studio works in.
@MainActor @Observable
public final class StudioSession {
    public enum Phase: Equatable { case loading, signedOut, signedIn }
    public enum ChannelsState: Equatable { case idle, loading, loaded, failed }

    public private(set) var phase: Phase = .loading
    public internal(set) var accounts: [StudioAccount] = []
    public private(set) var account: StudioAccount? { didSet { if account?.id != oldValue?.id { onAccountChange?() } } }
    /// Every channel the account can work in, owned first.
    public internal(set) var allChannels: [StudioChannel] = []
    public private(set) var channelsState: ChannelsState = .idle
    public internal(set) var channel: StudioChannel?
    var firstChannel: FirstChannelModel?
    /// The channels that invited this person (`Team/`).
    let invitations = InvitationsModel()
    private(set) var channelReadError: String?
    public internal(set) var isSigningIn = false
    public private(set) var isAddingPasskey = false
    /// False once Auth said adding a passkey is not offered (`feature_off`): the entry point is hidden.
    public private(set) var canAddPasskey = true
    /// A deletion is running: accounts can't be switched, added or signed out meanwhile.
    public var isDeletingAccount = false
    var accountBusy: Bool { isSigningIn || isDeletingAccount }
    /// The Mac's live stream, kept while other sections are open.
    var live: LiveStudioModel?
    /// The account stays the same: something runs with it that would lose its access. A stream on air is one.
    var accountLocked: Bool { accountBusy || live?.isOnAir == true }
    /// The deletions that started on this device and are not finished, of signed-in and signed-out accounts.
    public internal(set) var openDeletions: [DeletionRecord] = []
    public var notice: StudioNotice?
    /// What the account may do as a creator; nil until read (or when the server cannot say).
    public internal(set) var creator: CreatorAccess?
    /// The account and the Creator Terms (`CreatorTerms.swift`).
    public internal(set) var creatorTerms: CreatorTerms = .unknown
    /// The last Terms version the server gave this account, so a newer one can be called an update.
    var knownTermsVersion: String?
    /// Counts reads and agreements, so only the last one's answer counts.
    var termsTurn = 0
    /// Environment used for web/legal links.
    public var environment: AppEnvironment { services.environment }
    /// A refusal that applies to the whole videos account (`videos_account_pending_deletion`, `videos_banned`).
    /// Studio shows it once, as a banner, instead of one error per action.
    public internal(set) var accountState: Refusal?
    /// Which features the account sees in the current channel (`GET /api/me/features`); nil until the first read.
    /// While nil, or for a key the server leaves out, the feature is hidden (fail closed).
    public private(set) var features: UserFeatures?
    /// Sections a gated API answered 404 `feature_off` for, hidden until the account or channel changes.
    public private(set) var hiddenSections: Set<StudioLink.Section> = []
    /// A link's channel that arrived before the channels were read.
    private var linkedChannelID: String?
    /// Monotonic generation counters that drop stale async completions across account/channel switches.
    var channelsGeneration = 0
    private var selectionGeneration = 0
    private var featuresGeneration = 0
    /// Waits between reads of the features after one fails, so one lost answer does not leave Upload hidden.
    @ObservationIgnored var featuresRetryDelays: [Duration] = [1, 3, 10, 30, 60].map { .seconds($0) }

    public let services: StudioServices
    /// Checks `GET /api/profile` once signed in and prompts to create a profile if `404`.
    public let profileGate: VideosProfileGate
    private let uploadEvents = UploadQueueEvents()
    public let uploads: UploadQueue
    /// What was picked and not sent yet, in this window.
    let composer = UploadComposer()
    @ObservationIgnored var lastDeletionCheck: ContinuousClock.Instant?
    /// Invoked right before the active account's refresh token is revoked on sign-out, with its ID and bearer token.
    /// Never invoked for a non-active account: the device's push registration belongs to the active one.
    public var onBeforeSignOut: ((_ accountID: String, _ bearerToken: String?) async -> Void)?
    /// Called the moment another account is active, or none.
    @ObservationIgnored var onAccountChange: (() -> Void)?
    let authenticator: any WebAuthenticating
    private let passkeyAuthenticator: any PasskeyAuthenticating
    let defaults: UserDefaults
    @ObservationIgnored public private(set) lazy var deletion = AccountDeletion(
        records: services.deletionRecords, service: services.deletion, device: self)
    @ObservationIgnored private var startup: Task<Void, Never>?

    public init(
        services: StudioServices, uploads: UploadQueue, authenticator: any WebAuthenticating,
        passkeyAuthenticator: any PasskeyAuthenticating = SystemPasskeyAuthenticator(),
        defaults: UserDefaults = .standard
    ) {
        self.services = services
        profileGate = VideosProfileGate(service: services.videosProfile)
        self.uploads = uploads
        self.authenticator = authenticator
        self.passkeyAuthenticator = passkeyAuthenticator
        self.defaults = defaults
        uploadEvents.onAccountState = { [weak self] accountID, refusal in
            if self?.account?.id == accountID { self?.accountState = refusal }
        }
        uploadEvents.onFeatureOff = { [weak self] accountID in
            guard self?.account?.id == accountID else { return }
            Task {
                guard self?.account?.id == accountID else { return }
                await self?.refreshFeatures()
            }
        }
        uploadEvents.onTermsRequired = { [weak self] accountID in self?.requireCreatorTerms(for: accountID) }
        uploads.events = uploadEvents
    }

    /// Every accessible channel returned by `/api/channels/access`, including non-upload roles such as moderators.
    public var channels: [StudioChannel] { allChannels }

    public func start() async {
        if let startup { return await startup.value }
        let task = Task { await self.restoreSession() }
        startup = task
        await task.value
    }

    private func restoreSession() async {
        // Before anyone is shown: what an earlier run of the app left of a deletion.
        await settleDeletions()
        await refreshAccounts()
        if let active = await nextActiveAccount() {
            selectAccount(active)
            await loadChannels()
            if firstChannel == nil { await profileGate.check(account: account) }
        } else {
            resetSignedOut()
        }
    }

    public func signIn(addingAccount: Bool = false) async {
        guard !accountBusy, !(addingAccount && accountLocked) else { return }
        isSigningIn = true
        defer { isSigningIn = false }
        do {
            let request = try await services.accounts.beginSignIn(addingAccount ? .addAccount : .standard)
            let redirect = try await authenticator.authenticate(request)
            let signedIn = try await services.accounts.completeSignIn(redirect: redirect)
            accountIsLive(signedIn.id)
            await adopt(signedIn)
        } catch {
            AUNLog.studio.error("Sign-in failed: \(error)")
            notice = StudioNotice.from(error)
        }
    }

    var passkeys: PasskeyFlow {
        PasskeyFlow(
            accounts: services.accounts, service: services.passkeys, authenticator: passkeyAuthenticator,
            web: authenticator, issuer: services.environment.authIssuer)
    }

    /// Signs in with a passkey from this device, a password manager, a phone or a security key (no browser).
    public func signInWithPasskey(addingAccount: Bool = false) async -> PasskeyDialog? {
        guard !accountBusy, !(addingAccount && accountLocked) else { return nil }
        isSigningIn = true
        defer { isSigningIn = false }
        do {
            let signedIn = try await passkeys.signIn(addingAccount ? .addAccount : .standard)
            accountIsLive(signedIn.id)
            await adopt(signedIn)
            return nil
        } catch {
            AUNLog.studio.error("Passkey sign-in failed: \(error)")
            return PasskeyDialog.signInFailure(error, addingAccount: addingAccount)
        }
    }

    /// Adds a passkey to the active account. A sign-in older than the server allows asks to sign in again first.
    public func addPasskey() async -> PasskeyDialog? {
        guard account != nil, !accountBusy else { return nil }
        isAddingPasskey = true
        isSigningIn = true
        defer { isAddingPasskey = false; isSigningIn = false }
        do {
            _ = try await passkeys.register()
            return .added
        } catch {
            AUNLog.studio.error("Adding a passkey failed: \(error)")
            return noteRegisterFailure(error)
        }
    }

    /// Runs the follow-up a passkey dialog offered.
    public func perform(_ action: PasskeyDialog.Action) async -> PasskeyDialog? {
        switch action {
        case .signInAnotherWay(let adding):
            await signIn(addingAccount: adding)
            return nil
        case .signInAgain: return await reauthenticateAndAddPasskey()
        // Opened by the dialog itself, in the browser.
        case .openSetupPage: return nil
        }
    }

    private func noteRegisterFailure(_ error: any Error) -> PasskeyDialog? {
        if (error as? PasskeyError) == .featureOff { canAddPasskey = false }
        return PasskeyDialog.registerFailure(error)
    }

    private func reauthenticateAndAddPasskey() async -> PasskeyDialog? {
        guard let current = account, !accountBusy else { return nil }
        isAddingPasskey = true
        isSigningIn = true
        defer { isAddingPasskey = false; isSigningIn = false }
        // As in `stepUp(for:)`: uploads stand still while the browser sign-in may make another account active, so
        // none of theirs asks for a token meanwhile.
        do {
            try await uploads.hold(current.id)
        } catch {
            AUNLog.studio.error("Uploads not held, so no sign-in before adding a passkey: \(error)")
            return PasskeyDialog.registerFailure(PasskeyError.failed("hold"))
        }
        defer { if openDeletion(of: current.id)?.stage != .deleteSent { uploads.release(current.id) } }
        do {
            switch try await passkeys.reauthenticateAndRegister(accountID: current.id) {
            case .added:
                accountIsLive(current.id)
                await refreshAccounts()
                return .added
            case .otherAccount(let other):
                accountIsLive(other.id)
                await adopt(other)
                return .otherAccount(current.label)
            }
        } catch {
            AUNLog.studio.error("Adding a passkey after signing in again failed: \(error)")
            return noteRegisterFailure(error)
        }
    }

    public func switchAccount(to id: String) async {
        guard !accountLocked, id != account?.id else { return }
        isSigningIn = true
        defer { isSigningIn = false }
        do {
            await adopt(try await services.accounts.switchAccount(to: id))
        } catch {
            notice = StudioNotice.from(error)
        }
    }

    /// Signs one account out of this device and revokes its refresh token. Other accounts stay signed in.
    public func signOut(_ id: String) async {
        guard !accountLocked else { return }
        isSigningIn = true
        defer { isSigningIn = false }
        uploads.discardJobs(of: id)
        composer.discard(of: id)
        // The device's push registration belongs to the active account: only signing that one out unregisters it
        // (and clears delivered notifications). A background account leaving must not touch the active one's push.
        if account?.id == id, let onBeforeSignOut {
            let bearer = try? await services.accounts.accessToken()
            await onBeforeSignOut(id, bearer)
        }
        do {
            try await services.accounts.signOut(id)
        } catch {
            AUNLog.studio.error("Sign-out failed: \(error)")
        }
        await showRemaining(without: id)
    }

    /// After an account left this device: the next one, or signed out.
    func showRemaining(without id: String) async {
        accounts = accounts.filter { $0.id != id }
        await refreshAccounts()
        if let next = await nextActiveAccount() {
            if next.id == account?.id { composer.switchAccount(to: next.id) } else { await adopt(next) }
        } else {
            resetSignedOut()
        }
    }

    func resetSignedOut() {
        profileGate.reset()
        firstChannel = nil
        channelsGeneration += 1
        selectionGeneration += 1
        featuresGeneration += 1
        account = nil
        composer.switchAccount(to: nil)
        creator = nil
        forgetTerms()
        features = nil
        hiddenSections = []
        accountState = nil
        allChannels = []
        channel = nil
        channelsState = .idle
        phase = .signedOut
    }

    /// Opens a Studio address from a universal link (`/studio/<channel>/<section>`): its channel when the account can
    /// work in it, and its section. Links for other accounts' channels keep the current channel.
    func openChannel(for link: StudioLink) async {
        guard let id = link.channelID else { return }
        if let match = channels.first(where: { $0.id == id }) {
            if match.id != channel?.id { await select(match) }
        } else if channelsState != .loaded {
            linkedChannelID = id
        }
    }

    public func select(_ channel: StudioChannel) async {
        guard !accountBusy, let accountID = account?.id else { return }
        let changed = channel.id != self.channel?.id
        self.channel = channel
        selectionGeneration += 1
        let selection = selectionGeneration
        if changed {
            hiddenSections = []
            async let channelFeatures: Void = refreshFeatures()
            async let analyticsProbe: Void = probeAnalytics(generation: selection)
            _ = await (channelFeatures, analyticsProbe)
            guard selectionGeneration == selection, account?.id == accountID, self.channel?.id == channel.id else {
                return
            }
        }
        defaults.set(channel.id, forKey: Self.channelKey(accountID))
        do {
            try await services.accounts.setActiveChannel(channel.id)
        } catch {
            AUNLog.studio.error("Saving the active channel failed: \(error)")
        }
    }

    /// Reads `GET /api/me/features` for the current channel, at the same moments as `refreshCreatorAccess`. A failed
    /// read keeps the last answer and is tried again in the background; with none, every gated entry stays hidden.
    public func refreshFeatures() async { await readFeatures(attempt: 0) }

    private func readFeatures(attempt: Int) async {
        guard let accountID = account?.id else { return }
        let channelID = channel?.id
        featuresGeneration += 1
        let generation = featuresGeneration
        do {
            var fetched = try await services.studio.features(channelID: channelID, accountID: accountID)
            if let duplicateService = services.duplicates?(accountID) {
                do {
                    if let enabled = try await duplicateService.studioEnabled(channelID: channelID) {
                        fetched = fetched.with(.studioDuplicates, enabled)
                    }
                } catch {
                    fetched = fetched.with(.studioDuplicates, false)
                }
            }
            if let suggestService = services.playlistSuggestions?(accountID) {
                do {
                    if let enabled = try await suggestService.enabled(channelID: channelID) {
                        fetched = fetched.with(.playlistSuggestions, enabled)
                    }
                } catch {
                    fetched = fetched.with(.playlistSuggestions, false)
                }
            }
            guard generation == featuresGeneration, account?.id == accountID, channel?.id == channelID else { return }
            features = fetched
        } catch {
            AUNLog.studio.error("Reading features failed: \(error)")
            retryFeatures(after: error, attempt: attempt, generation: generation)
        }
    }

    /// Any newer read, account or channel moves `featuresGeneration` on, which ends the retries of this one.
    private func retryFeatures(after error: any Error, attempt: Int, generation: Int) {
        guard generation == featuresGeneration, attempt < featuresRetryDelays.count,
            (error as? CoreError) != .signInRequired, (error as? CoreError)?.refusal == nil
        else { return }
        let delay = featuresRetryDelays[attempt]
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, generation == self.featuresGeneration else { return }
            await self.readFeatures(attempt: attempt + 1)
        }
    }

    func playlistSuggestionsFeatureOff() async {
        features = features?.with(.playlistSuggestions, false)
        await refreshFeatures()
    }

    /// Suggested playlists for the current channel: the switch is on and the role can manage playlists (D15).
    public var showsPlaylistSuggestions: Bool {
        channel?.can("playlist.manage") == true && shows(.playlistSuggestions) && services.playlistSuggestions != nil
    }

    func duplicatesFeatureOff() async {
        features = features?.with(.studioDuplicates, false)
        await refreshFeatures()
    }

    /// Whether a gated feature is on for the account in the current channel.
    public func shows(_ feature: UserFeature) -> Bool { features?.isOn(feature) ?? false }

    /// The Upload tab (iPhone, iPad) and section (Mac): only when the channel allows upload and the `upload` feature is on.
    public var showsUpload: Bool { channel?.canUpload == true && shows(.upload) }
    /// Live streams: a role that manages them, on a channel that is not suspended, with the `live` feature on.
    public var showsLive: Bool {
        guard let channel else { return false }
        return !channel.isSuspended && channel.can("live.manage") && shows(.live)
    }
    /// The Create tab on iPhone and iPad.
    public var showsCreate: Bool { showsUpload || showsLive }
    /// The Content tab/section: requires `video.view_private` (or `canUpload` for legacy fixtures) when a channel is active.
    public var showsContent: Bool { channel.map { $0.can("video.view_private") || $0.canUpload } ?? true }
    /// Recently deleted: only for roles that can delete videos.
    public var showsDeleted: Bool { channel?.can("video.delete") == true }
    /// The Dashboard, unless every one of its sections is hidden; Studio then opens on Content.
    public var showsDashboard: Bool {
        guard !hiddenSections.contains(.home) else { return false }
        guard let channel else { return true }
        return channel.can("video.view_private") || channel.canUpload || channel.can("comment.moderate")
    }
    /// The Analytics tab and section: only when the role can view analytics and its API has not hidden it.
    public var showsAnalytics: Bool { channel?.can("analytics.view") == true && !hiddenSections.contains(.analytics) }

    /// Analytics has no key in `/api/me/features`: ask its API once per channel (a one-day range) so an Analytics tab
    /// that is off never shows, not only after someone opens it. Other failures leave the tab to its own screen.
    func probeAnalytics(generation: Int? = nil) async {
        guard let accountID = account?.id, let current = channel, current.can("analytics.view") else { return }
        let id = current.id
        let expectedSelection = generation ?? selectionGeneration
        let end = Date()
        do {
            _ = try await services.studio.channelStats(
                channelID: id, period: DateInterval(start: end.addingTimeInterval(-86_400), end: end), accountID: accountID)
        } catch let error as CoreError where error == .featureOff || error == .forbidden {
            guard account?.id == accountID, channel?.id == id, selectionGeneration == expectedSelection else { return }
            hiddenSections.insert(.analytics)
        } catch {
            AUNLog.studio.error("Checking Analytics failed: \(error)")
        }
    }

    /// A section's API answered 404 `feature_off`: hide the section and read the features again.
    public func featureOff(_ section: StudioLink.Section) {
        hiddenSections.insert(section)
        Task { await refreshFeatures() }
    }

    /// Records an account-wide refusal from any call; a feature that turned out to be off makes Studio read its features
    /// again. Other errors are left to the screen that made the call.
    func note(_ error: any Error, forAccount accountID: String? = nil) {
        guard let owner = accountID ?? account?.id else { return }
        if let refusal = StudioFailure.accountState(error) { uploads.block(owner, refusal: refusal) }
        guard account?.id == owner else { return }
        if let refusal = StudioFailure.accountState(error) { accountState = refusal }
        if (error as? CoreError)?.refusal?.code == Refusal.termsRequired { requireCreatorTerms(for: accountID) }
        if (error as? CoreError)?.hidesEntryPoint == true {
            Task {
                guard account?.id == owner else { return }
                await refreshFeatures()
            }
        }
    }

    public func loadChannels() async {
        guard let accountID = account?.id else { return }
        channelsGeneration += 1
        let generation = channelsGeneration
        selectionGeneration += 1
        let selection = selectionGeneration
        channelsState = .loading
        channelReadError = nil
        firstChannel = nil
        do {
            let fetched = try await services.studio.channels(accountID: accountID)
            guard generation == channelsGeneration, account?.id == accountID else { return }
            allChannels = fetched
            var chosen = preferredChannel()
            if let id = linkedChannelID {
                linkedChannelID = nil
                if let match = channels.first(where: { $0.id == id }) { chosen = match }
            }
            channel = chosen
            hiddenSections = []
            if fetched.isEmpty { firstChannel = FirstChannelModel() }
            async let creatorAccess: Void = loadCreator()
            async let channelFeatures: Void = refreshFeatures()
            async let analyticsProbe: Void = probeAnalytics(generation: selection)
            _ = await (creatorAccess, channelFeatures, analyticsProbe)
            guard generation == channelsGeneration, account?.id == accountID else { return }
            channelsState = .loaded
        } catch {
            guard generation == channelsGeneration, account?.id == accountID else { return }
            AUNLog.studio.error("Loading channels failed: \(error)")
            channelReadError = StudioNotice.from(error)?.key
            channelsState = .failed
            if (error as? CoreError) == .signInRequired { notice = StudioNotice("studio.error.signIn") }
        }
    }
}

extension StudioSession {
    /// A successful POST or a fresh list after a lost reply. Use the regular channel selection and persistence path.
    func openFirst(_ found: [StudioChannel], preferred: StudioChannel, from model: FirstChannelModel) async {
        guard firstChannel === model, !accountBusy else { return }
        channelsGeneration += 1
        allChannels = found
        firstChannel = nil
        await select(preferred)
    }

    /// Check the current credential before the form hands its staged files to the queue.
    func submitUpload(for id: String, enqueue: () -> Void) async -> Bool {
        guard account?.id == id, !accountBusy else { return false }
        let current = try? await services.accounts.accounts()
        guard account?.id == id, !accountBusy else { return false }
        if let current { updateAccounts(current) }
        guard let current, current.contains(where: { $0.id == id && !$0.needsReauth }),
            uploads.signedInAccounts.contains(id)
        else {
            notice = StudioNotice("studio.error.signIn")
            return false
        }
        enqueue()
        return true
    }

    func resumeUpload(_ job: UploadJob) async -> Bool {
        await submitUpload(for: job.accountID) {
            guard let current = uploads.job(job.id), current.state == .failed || current.state == .paused,
                !uploads.isBlocked(job.accountID)
            else { return }
            uploads.resume(job.id)
        }
    }

    func updateAccounts(_ current: [StudioAccount]) {
        let gone = deletedAccounts
        accounts = current.filter { !gone.contains($0.id) }
        if let id = account?.id, let updated = accounts.first(where: { $0.id == id }) { account = updated }
        uploads.setSignedInAccounts(Set(accounts.filter { !$0.needsReauth }.map(\.id)))
    }

    func adopt(_ next: StudioAccount) async {
        await refreshAccounts()
        var refreshed = accounts
        if let index = refreshed.firstIndex(where: { $0.id == next.id }) {
            refreshed[index] = next
        } else {
            refreshed.append(next)
        }
        updateAccounts(refreshed)
        guard let available = accounts.first(where: { $0.id == next.id }) else { return }
        if account?.id == available.id { account = available } else { selectAccount(available) }
        if notice?.key == "studio.error.signIn" { notice = nil }
        await loadChannels()
        if firstChannel == nil { await profileGate.check(account: account) }
    }

    /// Updates the in-memory account name and refreshes creator access after creating a Videos profile.
    public func didCreateVideosProfile(accountID: String, displayName: String) async {
        if let index = accounts.firstIndex(where: { $0.id == accountID }) {
            accounts[index].displayName = displayName
        }
        if account?.id == accountID {
            account?.displayName = displayName
            if let firstChannel {
                await firstChannel.refresh(self, quiet: true)
            } else {
                await refreshCreatorAccess()
            }
        }
    }

    private func selectAccount(_ next: StudioAccount) {
        profileGate.reset()
        firstChannel = nil
        channelsGeneration += 1
        selectionGeneration += 1
        featuresGeneration += 1
        account = next
        uploads.clearPendingPurge(for: next.id)
        composer.switchAccount(to: next.id)
        phase = .signedIn
        allChannels = []
        channel = nil
        creator = nil
        forgetTerms()
        features = nil
        hiddenSections = []
        if uploads.termsBlocked.contains(next.id) { creatorTerms = .required(.init(version: nil)) }
        accountState = uploads.accountBlocks[next.id]
    }

    /// The current channel, the last one picked on this device, the account's active one, the main one, an uploadable one, the first.
    func preferredChannel() -> StudioChannel? {
        let eligible = channels
        let remembered = account.flatMap { defaults.string(forKey: Self.channelKey($0.id)) }
        for id in [channel?.id, remembered, account?.activeChannelID].compactMap({ $0 }) {
            if let match = eligible.first(where: { $0.id == id }) { return match }
        }
        return eligible.first(where: \.isMain) ?? eligible.first(where: \.canUpload) ?? eligible.first
    }

    static func channelKey(_ accountID: String) -> String { "AUNStudioChannel.\(accountID)" }
}
