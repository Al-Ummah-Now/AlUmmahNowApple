import AUNCoreBridge
import AUNDesign
import AUNStudioWidgets
import Foundation
import Observation

/// Keeps the numbers of Studio's widgets fresh. The app reads them with its own sign-in, once for all widgets, and leaves
/// them in the folder it shares with the widget extension; the extension never signs in or reads anything itself.
@MainActor @Observable
public final class StudioWidgetUpdater {
    /// What the updater needs from the system; tests and fixture runs bring their own.
    public struct System {
        /// The widgets on this device.
        public var needs: () async -> Set<WidgetNeed>
        /// Has the system draw the widgets again.
        public var reload: () -> Void
        /// Asks to be woken in the background at the given moment or later; nil takes the request back.
        public var wake: (Date?) -> Void

        public init(
            needs: @escaping () async -> Set<WidgetNeed>, reload: @escaping () -> Void, wake: @escaping (Date?) -> Void
        ) {
            self.needs = needs
            self.reload = reload
            self.wake = wake
        }
    }

    static let frequencyKey = "AUNWidgetFrequency"
    /// Whose numbers are saved. Kept with the app's own settings: the shared folder has no account in it.
    static let accountKey = "AUNWidgetAccount"
    /// Between two drawings of numbers that did not change; only their time moves on.
    static let redrawEvery: TimeInterval = 15 * 60
    /// Opening Studio reads new numbers, unless the last ones are younger than this.
    static let freshFor: TimeInterval = 60

    /// The person's choice, for all widgets on this device.
    public var frequency: WidgetFrequency {
        didSet {
            guard frequency != oldValue else { return }
            defaults.set(frequency.rawValue, forKey: Self.frequencyKey)
            saveContext()
            restart()
        }
    }
    public private(set) var isReading = false
    /// The last reading that brought everything.
    public private(set) var lastRead: Date?
    /// The last try failed; the widgets still show the numbers before it.
    public private(set) var hasFailed = false
    /// No widget is placed, so nothing is read.
    public private(set) var hasNoWidgets = false

    @ObservationIgnored private let session: StudioSession
    @ObservationIgnored private let store: WidgetSnapshotStore
    @ObservationIgnored private let system: System
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let source: (_ accountID: String) -> WidgetSource
    @ObservationIgnored private var language: AppLanguage
    @ObservationIgnored private var themeID = FanousThemeID.fallback.rawValue
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var notBefore = Date.distantPast
    @ObservationIgnored private var lastReload = Date.distantPast
    @ObservationIgnored private var reloadIsDue = false
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// The readings one after another while Studio is open. Kept here and not by a view: on the Mac they go on after the
    /// window is closed.
    @ObservationIgnored private var rounds: Task<Void, Never>?
    @ObservationIgnored private var isOpen = false
    #if os(macOS)
        @ObservationIgnored private lazy var screen = ScreenWatch(onChange: { [weak self] in self?.restart() })
    #endif

    /// `store` is nil in a build without the shared folder; there are no widgets then, and nothing about them in Studio.
    public init?(
        session: StudioSession, store: WidgetSnapshotStore?, system: System, defaults: UserDefaults,
        language: AppLanguage = .current(), now: @escaping () -> Date = Date.init,
        source: ((_ accountID: String) -> WidgetSource)? = nil
    ) {
        guard let store else { return nil }
        self.session = session
        self.store = store
        self.system = system
        self.defaults = defaults
        self.language = language
        self.now = now
        let services = session.services
        self.source = source ?? { WidgetSource(studio: services.studio, live: services.liveStudio, accountID: $0) }
        frequency = defaults.string(forKey: Self.frequencyKey).flatMap(WidgetFrequency.init(rawValue:)) ?? .balanced
        session.onAccountChange = { [weak self] in self?.accountChanged() }
    }

    // MARK: What the widgets know about the session

    /// The app's language, site theme, channels or roles may have changed.
    func update(language: AppLanguage, themeID: String) {
        self.language = language
        self.themeID = themeID
        saveContext()
    }

    /// Another account, or none: everything saved goes at once, and a reading on its way is dropped.
    private func accountChanged() {
        let next = session.account?.id
        guard next == nil || next != defaults.string(forKey: Self.accountKey) else { return }
        clear(leaving: next == nil ? .signedOut : .signedIn)
        defaults.set(next, forKey: Self.accountKey)
    }

    private func clear(leaving status: WidgetSnapshot.Status) {
        reading?.cancel()
        reading = nil
        isReading = false
        (lastRead, failures, notBefore, hasFailed) = (nil, 0, .distantPast, false)
        if status == .signedOut { system.wake(nil) }
        do {
            try store.clear(leaving: empty(status))
        } catch {
            AUNLog.studio.error("Clearing the widgets' numbers failed: \(error)")
        }
        reload()
    }

    private func empty(_ status: WidgetSnapshot.Status) -> WidgetSnapshot {
        WidgetSnapshot(
            status: status, language: language, themeID: themeID, frequency: frequency,
            host: session.environment.webBaseURL.host() ?? "")
    }

    /// Writes the language, the theme, the channels and the roles next to the numbers that are already there.
    private func saveContext() {
        switch session.phase {
        case .loading: return
        case .signedOut:
            if store.read() != empty(.signedOut) { clear(leaving: .signedOut) }
        case .signedIn:
            guard session.channelsState == .loaded else { return }
            let saved = store.read()
            let next = context(over: saved)
            // Widgets that follow the open channel have to follow at once.
            if failures == 0, next.currentChannelID != saved?.currentChannelID { notBefore = .distantPast }
            save(next)
        }
    }

    private func context(over saved: WidgetSnapshot?) -> WidgetSnapshot {
        var snapshot = empty(.signedIn)
        snapshot.currentChannelID = session.channel?.id
        snapshot.channels = session.channels.map { channel in
            var next = WidgetChannel(channel)
            guard let known = saved?.channels.first(where: { $0.id == channel.id }) else { return next }
            // A refusal by the server stands until a reading succeeds; the role alone would bring back empty widgets.
            next.canSeeNumbers = next.canSeeNumbers && known.canSeeNumbers
            next.canSeeLive = next.canSeeLive && known.canSeeLive
            (next.days, next.latest, next.top, next.audience, next.live) =
                (known.days, known.latest, known.top, known.audience, known.live)
            return next.keepingWhatIsAllowed()
        }
        return snapshot
    }

    private func save(_ snapshot: WidgetSnapshot) {
        let saved = store.read()
        guard snapshot != saved else { return }
        do {
            try store.write(snapshot)
        } catch {
            AUNLog.studio.error("Saving the widgets' numbers failed: \(error)")
            return
        }
        if snapshot.withoutTimes != saved?.withoutTimes || now().timeIntervalSince(lastReload) >= Self.redrawEvery {
            reload()
        } else {
            reloadIsDue = true
        }
    }

    private func reload() {
        lastReload = now()
        reloadIsDue = false
        system.reload()
    }

    // MARK: Reading

    /// Reads new numbers if they are due. `force` is the person's "Update now": it does not wait after a failure.
    public func refresh(force: Bool = false) async {
        if let reading {
            await reading.value
            guard force else { return }
        }
        guard session.phase == .signedIn, session.channelsState == .loaded, let accountID = session.account?.id,
            force || now() >= notBefore
        else { return }
        let task = Task { await self.read(accountID: accountID, force: force) }
        reading = task
        isReading = true
        await task.value
        if reading == task {
            reading = nil
            isReading = false
        }
    }

    private func read(accountID: String, force: Bool) async {
        let needs = await system.needs()
        guard isCurrent(accountID) else { return }
        hasNoWidgets = needs.isEmpty
        guard !needs.isEmpty else { return schedule(after: nil) }
        let started = now()
        let reader = WidgetReader(source: source(accountID), store: store)
        let current = session.channel?.id
        var failure: (any Error)?
        do {
            for (channelID, wanted) in Dictionary(grouping: needs, by: { $0.channelID ?? current }) {
                guard let channelID, let role = session.channels.first(where: { $0.id == channelID }) else { continue }
                let result = try await reader.read(known(role), for: Set(wanted), everything: force, now: started)
                guard isCurrent(accountID) else { return }
                if failure == nil { failure = result.failure }
                put(result.channel)
            }
        } catch {
            guard isCurrent(accountID) else { return }
            if (error as? CoreError) == .signInRequired { return clear(leaving: .signedOut) }
            failure = error
        }
        if let failure, (failure as? CoreError) != .cancelled {
            AUNLog.studio.error("Reading the widgets' numbers failed: \(failure)")
        }
        schedule(after: failure)
    }

    private func isCurrent(_ accountID: String) -> Bool { !Task.isCancelled && session.account?.id == accountID }

    /// The channel with the numbers saved for it, but the role's own rights: this reading finds out whether a refusal still
    /// stands.
    private func known(_ role: StudioChannel) -> WidgetChannel {
        var channel = WidgetChannel(role)
        if let saved = store.read()?.channels.first(where: { $0.id == channel.id }) {
            (channel.days, channel.latest, channel.top, channel.audience, channel.live) =
                (saved.days, saved.latest, saved.top, saved.audience, saved.live)
        }
        return channel
    }

    /// The channel as it was read, among the channels as they are now.
    private func put(_ channel: WidgetChannel) {
        var snapshot = context(over: store.read())
        guard let index = snapshot.channels.firstIndex(where: { $0.id == channel.id }) else { return }
        snapshot.channels[index] = channel
        save(snapshot)
    }

    /// When the next reading is due. After a failure one minute, then two, four… up to an hour, and never sooner than the
    /// person's own choice.
    private func schedule(after failure: (any Error)?) {
        hasFailed = failure != nil
        if failure == nil {
            failures = 0
            if !hasNoWidgets { lastRead = now() }
            notBefore = now().addingTimeInterval(Self.freshFor)
        } else {
            failures += 1
            notBefore = now().addingTimeInterval(Self.pause(afterFailures: failures))
        }
    }

    static func pause(afterFailures failures: Int) -> TimeInterval { min(3600, 60 * pow(2, Double(min(failures, 7) - 1))) }

    /// How long to wait for the next reading while Studio is open; nil when the person wants none.
    func wait() -> TimeInterval? {
        guard let interval = frequency.openInterval else { return nil }
        let due = max(notBefore, (lastRead ?? now()).addingTimeInterval(interval))
        return max(1, due.timeIntervalSince(now()))
    }

    // MARK: Open, closed, woken

    /// Studio came to the screen or left it (iPhone, iPad), or its first window opened (Mac). Also called when the account
    /// or the channel changed, which starts a new round.
    func follow(isOpen: Bool) {
        self.isOpen = isOpen
        restart()
    }

    private func restart() {
        rounds?.cancel()
        rounds = nil
        guard isOpen else { return }
        #if os(macOS)
            guard screen.isInUse else { return }
        #endif
        rounds = Task { [weak self] in await self?.keepFresh() }
    }

    /// Reads at once, then as often as the person chose, until it is cancelled.
    func keepFresh() async {
        while !Task.isCancelled {
            await refresh()
            guard let wait = wait() else { return }
            do { try await Task.sleep(for: .seconds(wait)) } catch { return }
        }
    }

    /// Studio leaves the screen: the widgets get the last time, and the system is asked for a moment in the background.
    func left() {
        if reloadIsDue { reload() }
        planWake()
    }

    private func planWake() {
        guard session.phase == .signedIn, !hasNoWidgets, let interval = frequency.backgroundInterval else {
            return system.wake(nil)
        }
        system.wake(max(notBefore, now().addingTimeInterval(interval)))
    }

    /// The system woke Studio in the background: ask for the next time first, in case this one is cut short.
    public func woken() async {
        planWake()
        await session.start()
        guard frequency.backgroundInterval != nil else { return }
        await refresh()
        planWake()
    }
}
