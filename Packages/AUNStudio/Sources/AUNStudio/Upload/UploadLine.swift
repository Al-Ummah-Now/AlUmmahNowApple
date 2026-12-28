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
    @ObservationIgnored private var clocks: [UUID: UploadTimeLeft] = [:]
    @ObservationIgnored private var otherSince: Double?
    @ObservationIgnored let backgroundTime = UploadBackgroundTime()

    init(timing: UploadTiming) {
        self.timing = timing
        pace = UploadPace(timing: timing)
    }

    func setWait(_ id: UUID, _ wait: UploadWait?) { if waits[id] != wait { waits[id] = wait } }

    /// `sent` of `total` bytes have left this device.
    func moved(_ id: UUID, _ sent: Int64, of total: Int64) {
        let now = ProcessInfo.processInfo.systemUptime
        let left = clocks[id, default: UploadTimeLeft()].saw(sent, of: total, at: now)
        if timeLeft[id] != left { timeLeft[id] = left }
        tellSpeed(at: now)
    }

    /// The upload stood still: the time it stood is not speed.
    func stopped(_ id: UUID) {
        clocks[id] = nil
        if timeLeft[id] != nil { timeLeft[id] = nil }
    }

    func forget(_ id: UUID) {
        stopped(id)
        setWait(id, nil)
        goingOn.remove(id)
        tries[id] = nil
        cuts[id] = nil
        finishByAsked[id] = nil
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
