import Foundation

/// One segment from the encoder, waiting to be sent.
struct LiveSegment: Equatable, Sendable {
    var number: Int
    /// The encoder start it belongs to; its initialization file goes first.
    var run: Int
    var data: Data
    var duration: Double
    var date: Date
    /// What the encoder aimed for, in bits per second.
    var bitrate: Int
}

/// Unsent segments, at most 30 s of video in memory. When it is full the oldest go.
struct LiveSegmentQueue: Sendable {
    static let limit = 30.0

    private(set) var segments: [LiveSegment] = []
    private(set) var dropped = 0
    /// The first segment is on its way: it stays, and the next oldest goes instead.
    var isSending = false

    var first: LiveSegment? { segments.first }
    var seconds: Double { segments.reduce(0) { $0 + $1.duration } }

    mutating func append(_ segment: LiveSegment) {
        segments.append(segment)
        let oldest = isSending ? 1 : 0
        // A hundredth of slack: fifteen segments that are each a hair over 2 s still fit.
        while seconds > Self.limit + 0.01, segments.count > oldest + 1 {
            segments.remove(at: oldest)
            dropped += 1
        }
    }

    mutating func removeFirst() {
        isSending = false
        if !segments.isEmpty { segments.removeFirst() }
    }
}

/// The last numbers used in a session, kept so that an app that was closed on air never overwrites a file.
public struct LiveNumbers: Codable, Equatable, Sendable {
    public var segment: Int
    public var initialization: Int

    public init(segment: Int, initialization: Int) {
        self.segment = segment
        self.initialization = initialization
    }
}

public protocol LiveNumberStoring: Sendable {
    func numbers(session: String) -> LiveNumbers?
    func save(_ numbers: LiveNumbers, session: String)
}

/// Keeps the latest session only: a device sends one stream at a time.
public struct DefaultsLiveNumbers: LiveNumberStoring {
    private struct Saved: Codable {
        var session: String
        var numbers: LiveNumbers
    }
    private static let key = "AUNLiveNumbers"

    public init() {}

    public func numbers(session: String) -> LiveNumbers? {
        guard let data = UserDefaults.standard.data(forKey: Self.key),
            let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.session == session
        else { return nil }
        return saved.numbers
    }

    public func save(_ numbers: LiveNumbers, session: String) {
        guard let data = try? JSONEncoder().encode(Saved(session: session, numbers: numbers)) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
    }
}

/// Segment numbers: the first is the Unix time in seconds, or the one after the last this session used. An encoder
/// start skips one, because the server puts a discontinuity in the recording where numbers have a hole.
struct LiveSegmentNumbers: Sendable {
    private var last: Int?
    private var run: Int?

    mutating func next(run: Int, now: Date, stored: Int?) -> Int {
        let number: Int
        if let last {
            number = last + (run == self.run ? 1 : 2)
        } else {
            number = max(Int(now.timeIntervalSince1970), (stored ?? 0) + 2)
        }
        last = number
        self.run = run
        return number
    }
}
