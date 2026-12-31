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

/// How long the rest takes, steady enough to read. The rules are those of the shared core (`aun-upload`, `TimeLeft`): the
/// speed is measured from one answer of the server to the next, without the small first pieces and without breaks.
struct UploadTimeLeft: Sendable {
    /// What is shown: "about 12 minutes".
    enum Shown: Hashable, Comparable, Sendable {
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

    private struct Sample: Sendable {
        var time: Double
        var bytes: Int64
    }

    /// The piece on its way: since when bytes of it are seen leaving, when last, and what had gone once the buffers were full.
    private struct Piece: Sendable {
        var began: Double
        var heard: Double
        var filled: Sample?
    }

    /// The first pieces only find out how much the line takes: their time is mostly the wait for a connection and an answer.
    static let probes = 2
    /// Seconds of sending before anything is said.
    static let settle = 4.0
    /// After this many seconds of measuring, a new value only bends the one shown. Before, one that is clearly off counts at
    /// once: a single wait may have made it, and it would stay for many pieces.
    static let steady = 60.0
    /// After a longer break the speed is measured again: it may be another line.
    static let gap = 120.0
    private static let window = 600.0
    /// A piece the system took over while the app was away can take many minutes. It is measured from here on, when its first
    /// bytes have filled the device's own buffers.
    private static let filled = 10.0

    /// What the server had when. Moved on by every break, so that only time of sending lies between them.
    private var samples: [Sample] = []
    private var pieces = 0
    private var piece: Piece?
    /// The samples are from inside the piece on its way.
    private var isInside = false
    private var end: Double?
    private var said: Shown?

    /// The server was asked where to go on, at the start or after a break. Neither the time since its last answer nor the
    /// part of a piece that came through meanwhile is the line's speed.
    mutating func resumed(_ bytes: Int64, at time: Double) {
        piece = nil
        guard let last = samples.last, time - last.time <= Self.gap, bytes >= last.bytes else {
            self = Self()
            samples = [Sample(time: time, bytes: bytes)]
            return
        }
        isInside = false
        let away = time - last.time
        samples = samples.map { Sample(time: $0.time + away, bytes: $0.bytes + bytes - last.bytes) }
        end = end.map { $0 + away }
    }

    /// A piece arrived: the server has `bytes` of `total`.
    mutating func arrived(_ bytes: Int64, of total: Int64, at time: Double) {
        // After a break nobody told of, and when a long piece was measured inside, the next ones are measured from here.
        guard let last = samples.last, time - last.time <= Self.gap, !isInside else { return resumed(bytes, at: time) }
        piece = nil
        if pieces < Self.probes {
            pieces += 1
            samples = []
        }
        measure(Sample(time: time, bytes: bytes), of: total)
    }

    /// `bytes` of `total` have left this device. They may still be in its own buffers, so only a long piece is measured by
    /// them, and only when no piece before it says how fast the line is.
    mutating func sent(_ bytes: Int64, of total: Int64, at time: Double) {
        guard var piece, time - piece.heard < 2 * Self.filled else {
            piece = Piece(began: time, heard: time)
            return
        }
        piece.heard = time
        if piece.filled == nil, time - piece.began >= Self.filled { piece.filled = Sample(time: time, bytes: bytes) }
        self.piece = piece
        guard let filled = piece.filled, time - filled.time >= 2 * Self.filled, bytes > filled.bytes else { return }
        if !isInside {
            guard end == nil || time - (samples.last?.time ?? 0) > Self.gap else { return }
            isInside = true
            pieces = Self.probes
            samples = [filled]
        } else if let last = samples.last, time - last.time < Self.filled || bytes <= last.bytes {
            return
        }
        measure(Sample(time: time, bytes: bytes), of: total)
    }

    private mutating func measure(_ now: Sample, of total: Int64) {
        samples.append(now)
        while samples.count > 3, now.time - samples[1].time >= Self.window { samples.removeFirst() }
        guard pieces >= Self.probes, let first = samples.first else { return }
        let took = now.time - first.time
        guard took >= Self.settle, now.bytes > first.bytes else { return }
        let measured = Double(max(0, total - now.bytes)) * took / Double(now.bytes - first.bytes)
        guard let end, took >= Self.steady || abs(measured - (end - now.time)) <= max(0, end - now.time) / 4 else {
            self.end = now.time + measured
            said = nil
            return
        }
        let shown = max(0, end - now.time)
        self.end = now.time + shown + (measured - shown) / 3
    }

    /// Seconds, or nil while it cannot be told.
    func seconds(at time: Double) -> Double? { end.map { max(0, $0 - time) } }

    /// What to show. It goes up only when it is clearly more, not back and forth between two numbers.
    mutating func shown(at time: Double) -> Shown? {
        guard let seconds = seconds(at: time) else {
            said = nil
            return nil
        }
        let now = Shown(seconds: seconds)
        if let said, now > said, Shown(seconds: seconds * 0.9 - 5) <= said { return said }
        said = now
        return now
    }
}
