import Foundation

/// The times an upload keeps to. Tests run them faster.
struct UploadTiming: Sendable {
    /// How long sending one piece should take: a break loses no more than this.
    var piece: Double = 25
    /// Below this many bytes a second (2 Mbit/s) uploads go one at a time.
    var slowLine: Double = 250_000
    /// A line is only called slow after a piece took this long: a small piece says more about the delay than the speed.
    var slowPiece: Double = 4
    var firstPause: Double = 1
    var longestPause: Double = 300
    /// An upload that pauses longer than this lets another one start.
    var longPause: Double = 30
    /// The line is called slow, and good again, after this long.
    var tellAfter: Double = 60

    static let live = UploadTiming()

    func faster(_ scale: Double) -> UploadTiming {
        UploadTiming(
            piece: piece / scale, slowLine: slowLine * scale, slowPiece: slowPiece / scale, firstPause: firstPause / scale,
            longestPause: longestPause / scale, longPause: longPause / scale, tellAfter: tellAfter / scale)
    }

    /// 1 s, 2 s, 4 s … up to the longest pause.
    func pause(after tries: Int) -> Double { min(longestPause, firstPause * pow(2, Double(min(tries, 20)))) }
}

/// How fast the line is, and from that how big the next piece may be.
struct UploadPace: Sendable {
    static let smallest: Int64 = 256 << 10
    /// The most one request may carry, whatever the server recommends.
    static let largest: Int64 = 90 << 20

    var timing = UploadTiming.live
    private(set) var bytesPerSecond: Double?
    /// Nil until the line has shown what it is.
    private(set) var isSlow: Bool?
    private var size = UploadPace.smallest
    /// How many times a normal piece one is while the app is away and the server may lose a cut piece.
    private var awayFactor: Int64 = 4

    init(timing: UploadTiming = .live) { self.timing = timing }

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
        awayFactor = 4
        if line >= timing.slowLine * 1.5 {
            isSlow = false
        } else if line < timing.slowLine, seconds >= timing.slowPiece {
            isSlow = true
        }
    }

    /// A piece was cut and nothing of it was kept.
    mutating func lost(away: Bool) {
        if away, awayFactor > 1 {
            awayFactor /= 2
        } else {
            size = max(Self.smallest, size / 2)
        }
    }

    /// Wi-Fi to mobile data or back: what is known of the other line does not count.
    mutating func lineChanged() {
        bytesPerSecond = nil
        isSlow = nil
        size = min(size, 1 << 20)
    }

    /// `away`: iOS sends the piece while the app sleeps, and every new piece needs the app woken, later each time. So it
    /// is as big as it can be: all the server recommends once it is known to keep a cut piece, else a few times a
    /// normal one.
    func piece(recommended: Int, away: Bool, serverKeeps: Bool) -> Int64 {
        let most = max(Self.smallest, min(Int64(recommended), Self.largest))
        guard away else { return min(size, most) }
        return serverKeeps ? most : min(size * awayFactor, most)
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
