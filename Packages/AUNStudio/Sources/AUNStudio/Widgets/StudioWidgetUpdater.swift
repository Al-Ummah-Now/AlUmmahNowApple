import AUNCoreBridge
import AUNDesign
import AUNStudioWidgets
import AUNWidgetParts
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
    /// Since when every placed channel has its numbers: the oldest of their last readings.
    public private(set) var lastRead: Date?
    /// A channel's last try failed; its widgets still show the numbers before it.
    public private(set) var hasFailed = false
    /// No widget is placed, so nothing is read.
    public private(set) var hasNoWidgets = false
    /// The person can pick a channel for each widget.
    var hasSeveralChannels: Bool { session.channels.count > 1 }

    @ObservationIgnored private let session: StudioSession
    @ObservationIgnored private let store: WidgetSnapshotStore
    @ObservationIgnored private let system: System
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let source: (_ accountID: String) -> WidgetSource
    @ObservationIgnored private var language: AppLanguage
    @ObservationIgnored private var themeID = FanousThemeID.fallback.rawValue
    /// By channel.
    @ObservationIgnored private var rounds: [String: Round] = [:]
    @ObservationIgnored private var askedPictures: Set<URL> = []
    @ObservationIgnored private var lastReload = Date.distantPast
    /// What was saved looks different from what is drawn.
    @ObservationIgnored private var reloadIsNeeded = false
    /// Only the time of the numbers moved on.
    @ObservationIgnored private var reloadIsDue = false
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// Keeps the numbers fresh while Studio is open. Kept here and not by a view: on the Mac they go on after the
    /// window is closed.
    @ObservationIgnored private var watch: Task<Void, Never>?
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
        (lastRead, rounds, hasFailed) = (nil, [:], false)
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
            save(context(over: store.read()))
            redrawIfNeeded()
        }
    }

    private func context(over saved: WidgetSnapshot?) -> WidgetSnapshot {
        var snapshot = empty(.signedIn)
        snapshot.currentChannelID = session.channel?.id
        snapshot.channels = session.channels.map { channel in
            var next = blank(channel)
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
            reloadIsNeeded = true
        } else {
            reloadIsDue = true
        }
    }

    /// Once for everything that was saved in one go: each redrawing is one of all widgets.
    private func redrawIfNeeded() {
        if reloadIsNeeded { reload() }
    }

    private func reload() {
        lastReload = now()
        (reloadIsNeeded, reloadIsDue) = (false, false)
        system.reload()
    }

    // MARK: Reading

    /// Which channels a reading is for; those that failed always wait for their next try, except in `all`.
    private enum Reach {
        /// "Update now": every placed channel.
        case all
        /// Studio was opened or woken: all but those read a moment ago.
        case opened
        /// Only those whose time has come by the person's choice.
        case due
    }

    /// Reads new numbers if they are due. `force` is the person's "Update now": it does not wait after a failure.
    public func refresh(force: Bool = false) async { await refresh(force ? .all : .opened) }

    private func refresh(_ reach: Reach) async {
        if let reading {
            await reading.value
            guard reach == .all else { return }
        }
        guard session.phase == .signedIn, session.channelsState == .loaded, let accountID = session.account?.id else { return }
        let task = Task { await self.read(accountID: accountID, reach) }
        reading = task
        isReading = true
        await task.value
        if reading == task {
            reading = nil
            isReading = false
        }
    }

    /// One channel after the other, the open one first, each once for all its widgets. A channel no widget shows is not
    /// asked for, and one that fails holds up no other.
    private func read(accountID: String, _ reach: Reach) async {
        let placed = await system.needs()
        guard isCurrent(accountID) else { return }
        hasNoWidgets = placed.isEmpty
        let needs = Dictionary(grouping: placed, by: { $0.channelID ?? session.channel?.id })
        let open = session.channel?.id
        let channels = session.channels.filter { needs[$0.id] != nil }.sorted { $0.id == open && $1.id != open }
        rounds = rounds.filter { round in channels.contains { $0.id == round.key } }
        defer { redrawIfNeeded() }
        let reader = WidgetReader(source: source(accountID), store: store)
        let started = now()
        for role in channels {
            let wanted = Set((needs[role.id] ?? []).map { WidgetNeed(kind: $0.kind, channelID: role.id, period: $0.period) })
            guard isDue(role.id, wanted, reach) else { continue }
            var failure: (any Error)?
            do {
                let result = try await reader.read(known(role), for: wanted, everything: reach == .all, now: started)
                guard isCurrent(accountID) else { return }
                failure = result.failure
                put(result.channel)
            } catch {
                guard isCurrent(accountID) else { return }
                if (error as? CoreError) == .signInRequired { return clear(leaving: .signedOut) }
                failure = error
            }
            if let failure, (failure as? CoreError) != .cancelled {
                AUNLog.studio.error("Reading the widgets' numbers failed: \(failure)")
            }
            finish(role.id, wanted, failure, at: started)
        }
        hasFailed = rounds.values.contains { $0.failures > 0 }
        lastRead = rounds.values.contains { $0.readAt == nil } ? nil : rounds.values.compactMap(\.readAt).min()
        redrawIfNeeded()
        await readPictures(reader, accountID)
    }

    private func isCurrent(_ accountID: String) -> Bool { !Task.isCancelled && session.account?.id == accountID }

    /// The channel with the numbers saved for it, but the role's own rights: this reading finds out whether a refusal still
    /// stands.
    private func known(_ role: StudioChannel) -> WidgetChannel {
        var channel = blank(role)
        if let saved = store.read()?.channels.first(where: { $0.id == channel.id }) {
            (channel.days, channel.latest, channel.top, channel.audience, channel.live) =
                (saved.days, saved.latest, saved.top, saved.audience, saved.live)
        }
        return channel
    }

    /// A channel of the session with its saved picture and no numbers.
    private func blank(_ role: StudioChannel) -> WidgetChannel {
        var channel = WidgetChannel(role)
        channel.picture = role.avatarURL.flatMap(store.savedArt)
        return channel
    }

    /// The channel as it was read, among the channels as they are now.
    private func put(_ channel: WidgetChannel) {
        var snapshot = context(over: store.read())
        guard let index = snapshot.channels.firstIndex(where: { $0.id == channel.id }) else { return }
        snapshot.channels[index] = channel
        save(snapshot)
    }

    /// The channels' pictures, for the widgets and for the list in their edit sheet: only once there are widgets, and each
    /// address once while Studio runs.
    private func readPictures(_ reader: WidgetReader, _ accountID: String) async {
        guard !hasNoWidgets, session.channels.count > 1 else { return }
        let missing = session.channels.compactMap(\.avatarURL).filter { !askedPictures.contains($0) && store.savedArt($0) == nil }
        guard !missing.isEmpty else { return }
        for url in missing {
            askedPictures.insert(url)
            await reader.savePicture(url)
            guard isCurrent(accountID) else { return }
        }
        save(context(over: store.read()))
    }

    // MARK: When

    /// How the readings of one channel went.
    private struct Round {
        /// What its widgets showed at the last try.
        var needs: Set<WidgetNeed> = []
        /// The last reading that brought everything.
        var readAt: Date?
        var failures = 0
        var notBefore = Date.distantPast
    }

    private func isDue(_ id: String, _ wanted: Set<WidgetNeed>, _ reach: Reach) -> Bool {
        guard reach != .all, let round = rounds[id] else { return true }
        if round.failures > 0 { return now() >= round.notBefore }
        // A widget placed since then has nothing to show yet.
        guard wanted.isSubset(of: round.needs), let readAt = round.readAt else { return true }
        let pause = reach == .opened ? Self.freshFor : frequency.openInterval ?? .infinity
        return now().timeIntervalSince(readAt) >= pause
    }

    /// After a failure this channel waits one minute, then two, four… up to an hour. The others keep their own times.
    private func finish(_ id: String, _ needs: Set<WidgetNeed>, _ failure: (any Error)?, at time: Date) {
        var round = rounds[id] ?? Round()
        round.needs = needs
        if failure == nil {
            (round.readAt, round.failures, round.notBefore) = (time, 0, .distantPast)
        } else {
            round.failures += 1
            round.notBefore = now().addingTimeInterval(Self.pause(afterFailures: round.failures))
        }
        rounds[id] = round
    }

    static func pause(afterFailures failures: Int) -> TimeInterval { min(3600, 60 * pow(2, Double(min(failures, 7) - 1))) }

    /// How long to wait for the next channel's turn while Studio is open; nil when the person wants none.
    func wait() -> TimeInterval? {
        guard let interval = frequency.openInterval else { return nil }
        let times = rounds.values.map { $0.failures > 0 ? $0.notBefore : ($0.readAt ?? now()).addingTimeInterval(interval) }
        return max(1, (times.min() ?? now().addingTimeInterval(interval)).timeIntervalSince(now()))
    }

    // MARK: Open, closed, woken

    /// Studio came to the screen or left it (iPhone, iPad), or its first window opened (Mac). Also called when the account
    /// or the channel changed, which starts a new round.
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
            await refresh(.due)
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
        let earliest = rounds.values.map(\.notBefore).min() ?? .distantPast
        system.wake(max(earliest, now().addingTimeInterval(interval)))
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
