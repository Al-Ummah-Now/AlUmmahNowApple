import Foundation

/// The times an upload keeps to. Tests run them faster.
struct UploadTiming: Sendable {
    /// How long sending one piece takes at most with the app open: a break loses no more than this.
    var piece: Double = 10
    /// The same while the app is away. Larger, because iOS makes every new piece wait and has to wake the app for it.
    var awayPiece: Double = 25
    /// Below this many bytes a second (2 Mbit/s) uploads go one at a time.
    var slowLine: Double = 250_000
    /// A line is only called slow after a piece took this long: a small piece says more about the delay than the speed.
    var slowPiece: Double = 4
    var firstPause: Double = 1
    var longestPause: Double = 300
    /// The longest one with the app open while no connection comes about. Such a try costs next to nothing and never reaches
    /// the server, and a line that comes back for a minute is not slept through.
    var longestUnreached: Double = 30
    /// An upload that pauses longer than this lets another one start.
    var longPause: Double = 30
    /// The line is called slow, and good again, after this long.
    var tellAfter: Double = 60
    /// A line that stayed up this long is not one that breaks.
    var steady: Double = 300
    /// On a line that breaks a piece takes at most this part of the time between two breaks: about half a piece is lost
    /// with each break.
    var share: Double = 12
    var awayShare: Double = 5

    static let live = UploadTiming()

    func faster(_ scale: Double) -> UploadTiming {
        UploadTiming(
            piece: piece / scale, awayPiece: awayPiece / scale, slowLine: slowLine * scale, slowPiece: slowPiece / scale,
            firstPause: firstPause / scale,
            longestPause: longestPause / scale, longestUnreached: longestUnreached / scale, longPause: longPause / scale,
            tellAfter: tellAfter / scale,
            steady: steady / scale)
    }

    /// 1 s, 2 s, 4 s … up to the longest pause.
    func pause(after tries: Int, unreached: Bool = false) -> Double {
        min(unreached ? longestUnreached : longestPause, firstPause * pow(2, Double(min(tries, 20))))
    }
}

/// How fast the line is, and from that how big the next piece may be.
struct UploadPace: Sendable {
    /// The least a piece has when the server names no other number.
    static let smallest: Int64 = 64 << 10
    /// The most one request may carry, whatever the server recommends.
    static let largest: Int64 = 90 << 20

    var timing = UploadTiming.live
    private(set) var bytesPerSecond: Double?
    /// Nil until the line has shown what it is.
    private(set) var isSlow: Bool?
    private var size = UploadPace.smallest
    /// What one upload gets of the line, in bytes a second.
    private var ownSpeed: Double?
    /// How long the line stays up between two breaks; nil when it does not break.
    private(set) var upTime: Double?
    /// How many pieces in a row were lost while the app is away.
    private var lostAway = 0

    init(timing: UploadTiming = .live) { self.timing = timing }

    /// The answer to a file's last byte can take a minute and more, because the server puts the whole file together first.
    /// Only on a line known to be slow is that silence more likely a dead connection.
    var isKnownSlow: Bool { bytesPerSecond.map { $0 < timing.slowLine } ?? false }

    /// The line broke after it was up for `seconds`.
    mutating func broke(after seconds: Double) {
        let up = min(seconds, timing.steady)
        let known = upTime.map { ($0 + up) / 2 } ?? up
        upTime = known < timing.steady ? known : nil
    }

    /// The line is up for `seconds` now and has not broken: pieces grow again.
    mutating func isUp(for seconds: Double) {
        guard let known = upTime, seconds > known else { return }
        upTime = seconds < timing.steady ? seconds : nil
    }

    /// What an earlier run of the app knew of the line to this server.
    mutating func remember(upTime: Double?) { self.upTime = upTime.flatMap { $0 > 0 && $0 < timing.steady ? $0 : nil } }

    /// Steps of two, so that pieces after each other are often the same size and stay few.
    static func step(below bytes: Double) -> Int64 {
        var size = smallest
        while Double(size * 2) <= bytes, size < largest { size *= 2 }
        return size
    }

    /// A piece arrived. `sharing`: how many uploads used the line meanwhile.
    mutating func arrived(_ bytes: Int64, in seconds: Double, sharing: Int = 1) {
        guard bytes > 0, seconds > 0 else { return }
        let own = Double(bytes) / seconds
        let line = own * Double(max(1, sharing))
        bytesPerSecond = bytesPerSecond.map { ($0 + line) / 2 } ?? line
        // A piece much smaller than the last says little about a bigger one, so the size moves four times at most.
        size = min(max(Self.step(below: own * timing.piece), max(Self.smallest, size / 4)), size * 4)
        ownSpeed = ownSpeed.map { ($0 + own) / 2 } ?? own
        if line >= timing.slowLine * 1.5 {
            isSlow = false
        } else if line < timing.slowLine, seconds >= timing.slowPiece {
            isSlow = true
        }
    }

    /// A piece was cut and nothing of it was kept.
    mutating func lost(away: Bool) {
        if away { lostAway += 1 } else { size = max(Self.smallest, size / 2) }
    }

    /// The server got something from the app that is away, or the app is back.
    mutating func gotThroughAway() { lostAway = 0 }

    /// Wi-Fi to mobile data or back: what is known of the other line does not count.
    mutating func lineChanged() {
        bytesPerSecond = nil
        ownSpeed = nil
        isSlow = nil
        size = min(size, 1 << 20)
    }

    /// With the app open a piece takes ten seconds of sending at most, and on a line that breaks a twelfth of the time
    /// between two breaks. `away`: iOS sends it while the app sleeps, so it is larger, and all the server recommends once
    /// that is known to keep a cut piece; each one that is lost makes the next a quarter, down to the least.
    func piece(recommended: Int, least: Int? = nil, away: Bool, serverKeeps: Bool) -> Int64 {
        let most = min(max(1, Int64(recommended)), Self.largest)
        let least = min(most, max(1, Int64(least ?? Int(Self.smallest))))
        let wanted: Int64
        if !away {
            wanted = min(size, part(of: timing.piece, timing.share) ?? size)
        } else if serverKeeps {
            wanted = most
        } else {
            wanted = part(of: timing.awayPiece, timing.awayShare) ?? size * 4
        }
        return max(least, min(most, away ? wanted >> min(40, 2 * Int64(lostAway)) : wanted))
    }

    /// What goes in `seconds`, or in that share of the time between two breaks when it is less.
    private func part(of seconds: Double, _ share: Double) -> Int64? {
        guard let ownSpeed else { return upTime == nil ? nil : Self.smallest }
        return Self.step(below: ownSpeed * min(seconds, (upTime ?? .infinity) / share))
    }
}

/// How long the rest takes, steady enough to read: it counts down, and is set anew only once it was clearly wrong for a
/// while.
struct UploadTimeLeft: Sendable {
    /// What is shown: "about 12 minutes".
    enum Shown: Hashable, Sendable {
        case underAMinute, minutes(Int), hours(Int), days(Int)

        init(seconds: Double) {
            switch seconds {
            case ..<60: self = .underAMinute
            case ..<3570: self = .minutes(max(1, Int((seconds / 60).rounded())))
            case ..<84_600: self = .hours(max(1, Int((seconds / 3600).rounded())))
            default: self = .days(max(1, Int((seconds / 86_400).rounded())))
            }
        }
    }

    /// Seconds of sending before anything is said.
    static let before = 20.0
    private static let between = 5.0
    private static let pause = 120.0
    /// How long another value has to hold.
    static let hold = 15.0
    private var began: Double?
    private var last: (time: Double, bytes: Int64)?
    private var rate: Double?
    private var estimate: (seconds: Double, at: Double)?
    private var wrongSince: Double?

    /// What to show once `bytes` of `total` have gone at `time`, or nil while it cannot be told.
    mutating func saw(_ bytes: Int64, of total: Int64, at time: Double) -> Shown? {
        guard let last, let began else {
            self.last = (time, bytes)
            began = time
            return nil
        }
        let passed = time - last.time
        // Bytes that were lost and go again are not progress: the next measure ends where the last one did, or later.
        guard passed >= Self.between, bytes > last.bytes else { return shown(at: time) }
        self.last = (time, bytes)
        guard passed < Self.pause else {
            // It stood still, without internet or paused: that is not the speed.
            if let estimate { self.estimate = (estimate.seconds, estimate.at + passed) }
            return shown(at: time)
        }
        let now = Double(bytes - last.bytes) / passed
        rate = rate.map { $0 + (now - $0) * (1 - exp(-passed / 60)) } ?? now
        guard time - began >= Self.before, let rate, rate > 0 else { return shown(at: time) }
        let left = Double(total - bytes) / rate
        guard let estimate else {
            self.estimate = (left, time)
            return shown(at: time)
        }
        let expected = max(0, estimate.seconds - (time - estimate.at))
        if abs(left - expected) <= max(30, expected / 5) {
            wrongSince = nil
        } else if let wrongSince, time - wrongSince >= Self.hold {
            self.estimate = (left, time)
            self.wrongSince = nil
        } else {
            wrongSince = wrongSince ?? time
        }
        return shown(at: time)
    }

    private func shown(at time: Double) -> Shown? {
        estimate.map { Shown(seconds: max(0, $0.seconds - (time - $0.at))) }
    }
}
