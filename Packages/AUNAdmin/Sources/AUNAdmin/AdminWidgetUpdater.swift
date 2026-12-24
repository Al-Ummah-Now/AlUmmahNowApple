import AUNAdminWidgets
import AUNCoreBridge
import AUNDesign
import AUNStudio
import AUNWidgetParts
import Foundation
import Observation
import SwiftUI

/// Keeps the numbers of the Admin widgets fresh. The app reads them with its own sign-in, once for all widgets, and leaves
/// them in the folder it shares with the widget extension; the extension never signs in or reads anything itself.
@MainActor @Observable
public final class AdminWidgetUpdater {
    /// What the updater needs from the system; tests and fixture runs bring their own.
    public struct System {
        /// The widgets on this device.
        public var needs: () async -> Set<AdminWidgetNeed>
        /// Has the system draw the widgets again.
        public var reload: () -> Void
        /// Asks to be woken in the background at the given moment or later; nil takes the request back.
        public var wake: (Date?) -> Void

        public init(
            needs: @escaping () async -> Set<AdminWidgetNeed>, reload: @escaping () -> Void, wake: @escaping (Date?) -> Void
        ) {
            self.needs = needs
            self.reload = reload
            self.wake = wake
        }
    }

    static let frequencyKey = "AUNAdminWidgetFrequency"
    /// Whose numbers are saved, as brand and account. Kept with the app's own settings: the shared folder names nobody.
    static let ownerKey = "AUNAdminWidgetOwner"
    /// Opening the app reads new numbers, unless the last ones are younger than this.
    static let freshFor: TimeInterval = 60

    /// The person's choice, for all widgets on this device.
    public var frequency: WidgetFrequency {
        didSet {
            guard frequency != oldValue else { return }
            defaults.set(frequency.rawValue, forKey: Self.frequencyKey)
            saveLook()
            restart()
        }
    }
    public private(set) var isReading = false
    /// The last reading that worked.
    public private(set) var lastRead: Date?
    /// The last try failed; the widgets still show the numbers before it.
    public private(set) var hasFailed = false
    /// No widget is placed, so nothing is read.
    public private(set) var hasNoWidgets = false

    @ObservationIgnored private let brand: () -> String
    @ObservationIgnored private let session: () -> AdminSession
    @ObservationIgnored private let store: AdminWidgetStore
    @ObservationIgnored private let system: System
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var language: AppLanguage
    @ObservationIgnored private var themeID = FanousThemeID.fallback.rawValue
    /// What the widgets showed at the last try.
    @ObservationIgnored private var needs: Set<AdminWidgetNeed> = []
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var notBefore = Date.distantPast
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// Keeps the numbers fresh while the app is open. Kept here and not by a view: on the Mac they go on after the window
    /// is closed.
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var isOpen = false
    #if os(macOS)
        @ObservationIgnored private lazy var screen = ScreenWatch(onChange: { [weak self] in self?.restart() })
    #endif

    /// `brand` and `session` are those open in the app now. `store` is nil in a build without the shared folder; there are no
    /// widgets then, and nothing about them in the app.
    public init?(
        brand: @escaping () -> String, session: @escaping () -> AdminSession, store: AdminWidgetStore?, system: System,
        defaults: UserDefaults, language: AppLanguage = .current(), now: @escaping () -> Date = Date.init
    ) {
        guard let store else { return nil }
        self.brand = brand
        self.session = session
        self.store = store
        self.system = system
        self.defaults = defaults
        self.language = language
        self.now = now
        frequency = defaults.string(forKey: Self.frequencyKey).flatMap(WidgetFrequency.init(rawValue:)) ?? .often
        // Numbers in the old language are read again (`update`), so the one they are in is what counts at the start.
        if let saved = store.read() { (self.language, themeID) = (saved.language, saved.themeID) }
    }

    // MARK: What the widgets know about the session

    /// The app's language, site theme or account may have changed.
    func update(language: AppLanguage, themeID: String) {
        // The server names parts of the site in one language.
        if language != self.language { lastRead = nil }
        (self.language, self.themeID) = (language, themeID)
        switch session().phase {
        case .loading: break
        case .signedOut: empty(.signedOut)
        case .notStaff: empty(.notStaff)
        case .needsPasskey: empty(.passkey)
        case .locked, .checking, .unverified, .ready:
            if let account = session().account { belong(to: account.id) }
            saveLook()
        }
    }

    /// Another account's or brand's numbers go at once, before anybody asks for new ones.
    private func belong(to account: String, isReading: Bool = false) {
        let owner = "\(brand())/\(account)"
        guard owner != defaults.string(forKey: Self.ownerKey) else { return }
        // A reading that finds this out itself goes on, for the new account.
        if !isReading { stopReading() }
        clear(leaving: .signedIn)
        defaults.set(owner, forKey: Self.ownerKey)
    }

    private func empty(_ status: AdminWidgetSnapshot.Status) {
        defaults.removeObject(forKey: Self.ownerKey)
        stopReading()
        guard let saved = store.read(), saved.isAlike(blank(status)), saved.readings.isEmpty else {
            return clear(leaving: status)
        }
    }

    private func stopReading() {
        reading?.cancel()
        reading = nil
        isReading = false
    }

    private func clear(leaving status: AdminWidgetSnapshot.Status) {
        (lastRead, needs, failures, notBefore, hasFailed) = (nil, [], 0, .distantPast, false)
        if status != .signedIn { system.wake(nil) }
        do {
            try store.folder.clear(leaving: blank(status))
        } catch {
            AUNLog.admin.error("Clearing the widgets' numbers failed: \(error)")
        }
        system.reload()
    }

    private func blank(_ status: AdminWidgetSnapshot.Status) -> AdminWidgetSnapshot {
        AdminWidgetSnapshot(status: status, language: language, themeID: themeID, frequency: frequency)
    }

    /// Writes the language, the theme and the choice next to what is already there.
    private func saveLook() {
        guard let saved = store.read() else { return }
        var next = blank(saved.status)
        (next.readings, next.hasFailed) = (saved.readings, saved.hasFailed)
        if !next.isAlike(saved) { save(next) }
    }

    private func save(_ snapshot: AdminWidgetSnapshot) {
        do {
            try store.folder.write(snapshot)
            system.reload()
        } catch {
            AUNLog.admin.error("Saving the widgets' numbers failed: \(error)")
        }
    }

    // MARK: Reading

    /// Reads new numbers if they are due. `force` is the person's "Update now": it does not wait after a failure.
    public func refresh(force: Bool = false) async { await refresh(force: force, freshFor: Self.freshFor) }

    private func refresh(force: Bool, freshFor: TimeInterval) async {
        // Afterwards there is mostly nothing left to do, unless the language or the widgets changed meanwhile.
        if let reading { await reading.value }
        let task = Task { await self.read(force: force, freshFor: freshFor) }
        reading = task
        isReading = true
        await task.value
        if reading == task {
            reading = nil
            isReading = false
        }
    }

    private func read(force: Bool, freshFor: TimeInterval) async {
        let session = session()
        let account: StudioAccount?
        do {
            // Not `session.start()`, which locks the app: iOS may have woken it with no window at all.
            account = try await session.services.accounts.activeAccount()
        } catch {
            // The keychain is closed until the first unlock after a restart; that is no sign-out.
            return AUNLog.admin.error("Reading the account for the widgets failed: \(error)")
        }
        guard !Task.isCancelled, session === self.session() else { return }
        guard let account else { return empty(.signedOut) }
        belong(to: account.id, isReading: true)
        let owner = defaults.string(forKey: Self.ownerKey)
        let placed = await system.needs()
        // A widget placed since the last reading has nothing to show yet.
        guard isCurrent(owner) else { return }
        hasNoWidgets = placed.isEmpty
        guard !placed.isEmpty, force || isDue(placed, freshFor) else { return }
        needs = placed
        let asked = placed.reduce(into: [Int: Set<AdminFigurePart>]()) { $0[$1.period, default: []].formUnion($1.parts) }
        let language = language
        do {
            let figures = try await session.services.figures.widgets(asked, language)
            guard isCurrent(owner), language == self.language else { return }
            (lastRead, failures, notBefore, hasFailed) = (now(), 0, .distantPast, false)
            var next = blank(.signedIn)
            next.readings = figures.reduce(into: [:]) { all, answer in
                all[answer.key] = .init(parts: asked[answer.key] ?? [], figures: answer.value)
            }
            save(next)
        } catch {
            guard isCurrent(owner) else { return }
            failed(error)
        }
    }

    /// Still the account and the brand the reading was started for.
    private func isCurrent(_ owner: String?) -> Bool {
        !Task.isCancelled && owner != nil && owner == defaults.string(forKey: Self.ownerKey)
            && owner?.hasPrefix("\(brand())/") == true
    }

    private func failed(_ error: any Error) {
        AUNLog.admin.error("Reading the widgets' numbers failed: \(error)")
        switch error {
        case CoreError.cancelled: return
        case CoreError.signInRequired: return empty(.signedOut)
        case ReviewError.notStaff: return empty(.notStaff)
        case ReviewError.passkeyRequired: return empty(.passkey)
        default: break
        }
        failures += 1
        notBefore = now().addingTimeInterval(WidgetFrequency.pause(afterFailures: failures))
        hasFailed = true
        guard var saved = store.read(), !saved.hasFailed else { return }
        saved.hasFailed = true
        save(saved)
    }

    // MARK: When

    private func isDue(_ placed: Set<AdminWidgetNeed>, _ freshFor: TimeInterval) -> Bool {
        if failures > 0 { return now() >= notBefore }
        guard placed.isSubset(of: needs), let lastRead else { return true }
        return now().timeIntervalSince(lastRead) >= freshFor
    }

    /// How long to wait for the next reading while the app is open; nil when the person wants none.
    func wait() -> TimeInterval? {
        guard let interval = frequency.openInterval else { return nil }
        let next = failures > 0 ? notBefore : (lastRead ?? now()).addingTimeInterval(interval)
        return max(1, next.timeIntervalSince(now()))
    }

    /// The app came to the screen or left it (iPhone, iPad), or its first window opened (Mac). Also called when the account
    /// changed, which starts a new round.
    func follow(isOpen: Bool) {
        self.isOpen = isOpen
        restart()
    }

    private func restart() {
        watch?.cancel()
        watch = nil
        guard isOpen else { return }
        #if os(macOS)
            guard screen.isInUse else { return }
        #endif
        watch = Task { [weak self] in await self?.keepFresh() }
    }

    /// Reads at once, then as often as the person chose, until it is cancelled.
    func keepFresh() async {
        await refresh()
        while !Task.isCancelled {
            guard let wait = wait() else { return }
            do { try await Task.sleep(for: .seconds(wait)) } catch { return }
            await refresh(force: false, freshFor: frequency.openInterval ?? .infinity)
        }
    }

    /// The app leaves the screen: the system is asked for a moment in the background.
    func left() { planWake() }

    private func planWake() {
        guard defaults.string(forKey: Self.ownerKey) != nil, !hasNoWidgets, let interval = frequency.backgroundInterval else {
            return system.wake(nil)
        }
        system.wake(max(notBefore, now().addingTimeInterval(interval)))
    }

    /// The system woke the app in the background: ask for the next time first, in case this one is cut short.
    public func woken() async {
        planWake()
        guard frequency.backgroundInterval != nil else { return }
        await refresh()
        planWake()
    }
}

extension View {
    /// Tells the widgets about the session, and keeps their numbers fresh while the app is open.
    func updatesAdminWidgets(_ session: AdminSession) -> some View { modifier(AdminWidgetHost(session: session)) }
}

private struct AdminWidgetHost: ViewModifier {
    @Environment(AdminWidgetUpdater.self) private var updater: AdminWidgetUpdater?
    @Environment(\.l10n) private var l10n
    @Environment(\.fanous) private var theme
    @Environment(\.scenePhase) private var scenePhase
    let session: AdminSession

    /// Everything the widgets show that is not a number.
    private struct Context: Equatable {
        var phase: AdminSession.Phase
        var account: String?
        var language: AppLanguage
        var theme: FanousThemeID
    }

    /// When a new round of readings starts. The device lock is for the app: the widgets show their numbers anyway.
    private struct Round: Equatable {
        var isOpen: Bool
        var account: String?
        var language: AppLanguage
    }

    private var context: Context {
        Context(phase: session.phase, account: session.account?.id, language: l10n.language, theme: theme.id)
    }

    /// On iPhone and iPad: on the screen. On the Mac: running, whatever is in front of it.
    private var isOpen: Bool {
        guard [.locked, .checking, .unverified, .ready].contains(session.phase) else { return false }
        #if os(macOS)
            return true
        #else
            return scenePhase == .active
        #endif
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: context, initial: true) { _, now in
                updater?.update(language: now.language, themeID: now.theme.rawValue)
            }
            .onChange(of: Round(isOpen: isOpen, account: session.account?.id, language: l10n.language), initial: true) { _, now in
                updater?.follow(isOpen: now.isOpen)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { updater?.left() }
            }
    }
}
