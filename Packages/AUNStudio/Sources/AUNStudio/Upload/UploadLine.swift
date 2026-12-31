import Foundation
import Observation

/// What the queue knows about the line to the server, and how each upload stands with it.
@MainActor @Observable
final class UploadLine {
    // MARK: Shown

    /// Uploads that stand still and go on by themselves.
    private(set) var waits: [UUID: UploadWait] = [:]
    private(set) var timeLeft: [UUID: UploadTimeLeft.Shown] = [:]
    /// The line has been slow for a while.
    private(set) var isSlow = false
    /// Uploads that go on from an earlier run of the app and have not got further yet.
    var goingOn: Set<UUID> = []
    /// Uploads whose file is gone and for which another file was chosen, which was not taken.
    var wrongFile: Set<UUID> = []

    // MARK: Behind it

    @ObservationIgnored let timing: UploadTiming
    @ObservationIgnored var pace: UploadPace
    @ObservationIgnored var isOffline = false
    /// The app is not on the screen.
    @ObservationIgnored var isAway = false
    /// How often each upload tried in vain since the server last got something.
    @ObservationIgnored var tries: [UUID: Int] = [:]
    @ObservationIgnored var naps: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored var longRests: Set<UUID> = []
    @ObservationIgnored var sending: [UUID: UploadPiece] = [:]
    @ObservationIgnored var swapping: Set<UUID> = []
    @ObservationIgnored var cuts: [UUID: UploadCut] = [:]
    /// When each upload's last day was asked for.
    @ObservationIgnored var finishByAsked: [UUID: Date] = [:]
    /// Where the server last refused a piece with 409.
    @ObservationIgnored var refusedAt: [UUID: Int64] = [:]
    /// Seconds that only go up. Tests bring their own.
    @ObservationIgnored var clock: () -> Double = { ProcessInfo.processInfo.systemUptime }
    @ObservationIgnored private var clocks: [UUID: UploadTimeLeft] = [:]
    @ObservationIgnored private var otherSince: Double?
    @ObservationIgnored let backgroundTime = UploadBackgroundTime()
    @ObservationIgnored private let memory: UploadLineMemory
    @ObservationIgnored private var server: String?
    /// Since when the line is up, and when the server last answered.
    @ObservationIgnored private var up: (since: Double, last: Double)?

    init(timing: UploadTiming, defaults: UserDefaults = .standard) {
        self.timing = timing
        memory = UploadLineMemory(defaults: defaults)
        pace = UploadPace(timing: timing)
    }

    // MARK: How long the line stays up

    func goes(to server: String?) {
        guard let server, server != self.server else { return }
        self.server = server
        pace.remember(upTime: memory.upTime(to: server))
    }

    /// The server answered.
    func answered(at now: Double = ProcessInfo.processInfo.systemUptime) {
        // While the app sleeps nobody sees the breaks that iOS mends.
        guard !isAway else { return }
        let since = up?.since ?? now
        up = (since, now)
        pace.isUp(for: now - since)
        save()
    }

    /// The connection broke. `quiet`: it just stopped, so it was up until the last answer.
    func broke(quiet: Bool, at now: Double = ProcessInfo.processInfo.systemUptime) {
        guard let up, !isAway else { return }
        self.up = nil
        // A connection that broke at once says that the line is still down, not how long it stays up.
        let seconds = (quiet ? up.last : now) - up.since
        guard seconds > 0 else { return }
        pace.broke(after: seconds)
        save()
    }

    /// The app left the screen or came back: the time it sleeps is not known to be up.
    func forgetSince() {
        up = nil
        pace.gotThroughAway()
    }

    private func save() { if let server { memory.keep(pace.upTime, to: server) } }

    func setWait(_ id: UUID, _ wait: UploadWait?) { if waits[id] != wait { waits[id] = wait } }

    /// `sent` of `total` bytes have left this device.
    func moved(_ id: UUID, _ sent: Int64, of total: Int64) {
        tell(id) { $0.sent(sent, of: total, at: $1) }
        tellSpeed(at: ProcessInfo.processInfo.systemUptime)
    }

    /// The server has `bytes` of `total`. `isAnswer`: it said so when a piece arrived, not when it was asked where to go on.
    func saved(_ id: UUID, _ bytes: Int64, of total: Int64, isAnswer: Bool) {
        tell(id) { isAnswer ? $0.arrived(bytes, of: total, at: $1) : $0.resumed(bytes, at: $1) }
    }

    private func tell(_ id: UUID, _ change: (inout UploadTimeLeft, Double) -> Void) {
        let now = clock()
        var left = clocks[id] ?? UploadTimeLeft()
        change(&left, now)
        let shown = left.shown(at: now)
        clocks[id] = left
        if timeLeft[id] != shown { timeLeft[id] = shown }
    }

    /// Stopped by the user or for good. What was measured does not count for a later start.
    func stopped(_ id: UUID) {
        clocks[id] = nil
        if timeLeft[id] != nil { timeLeft[id] = nil }
    }

    func forget(_ id: UUID) {
        stopped(id)
        setWait(id, nil)
        goingOn.remove(id)
        wrongFile.remove(id)
        tries[id] = nil
        cuts[id] = nil
        finishByAsked[id] = nil
        refusedAt[id] = nil
    }

    /// A piece arrived. The minute after which slow is said began with the piece that showed it.
    func arrived(_ bytes: Int64, in seconds: Double, sharing: Int) {
        pace.arrived(bytes, in: seconds, sharing: sharing)
        let now = ProcessInfo.processInfo.systemUptime
        if otherSince == nil, let slow = pace.isSlow, slow != isSlow { otherSince = now - seconds }
        tellSpeed(at: now)
    }

    /// Slow is said after about a minute of it, and no more after about a minute of a good line.
    func tellSpeed(at now: Double) {
        guard let slow = pace.isSlow, slow != isSlow else {
            otherSince = nil
            return
        }
        let since = otherSince ?? now
        otherSince = since
        guard now - since >= timing.tellAfter else { return }
        isSlow = slow
        otherSince = nil
    }

    #if DEBUG
        /// Review frames show states without a line.
        func show(_ id: UUID, wait: UploadWait? = nil, left: UploadTimeLeft.Shown? = nil) {
            waits[id] = wait
            timeLeft[id] = left
        }
        func showSlow() { isSlow = true }
    #endif
}

/// How long the line to each server stays up between breaks, kept for the next start of the app.
struct UploadLineMemory {
    private static let key = "AUNStudioUploadLineUpTime"
    let defaults: UserDefaults

    func upTime(to server: String) -> Double? { (defaults.dictionary(forKey: Self.key) as? [String: Double])?[server] }

    func keep(_ upTime: Double?, to server: String) {
        guard self.upTime(to: server) != upTime else { return }
        var all = defaults.dictionary(forKey: Self.key) as? [String: Double] ?? [:]
        all[server] = upTime
        defaults.set(all, forKey: Self.key)
    }
}
