import Foundation

/// The picture and sound every live stream from this device has (AlUmmahNow `docs/live-broadcast/APP-GO-LIVE.md`).
/// The size is chosen when the stream starts and does not change while it is on air.
public struct LiveFormat: Hashable, Sendable {
    /// The folder of the one rendition this device sends; the server makes no others.
    static let rendition = "720"
    static let framesPerSecond = 30
    static let segmentSeconds = 2.0
    static let audioSampleRate = 48_000
    static let audioBitrate = 128_000
    static let maxBitrate = LiveBitrate.steps[0]

    /// True for 720x1280, a device held upright.
    public var isUpright: Bool

    public init(isUpright: Bool) { self.isUpright = isUpright }

    public var width: Int { isUpright ? 720 : 1280 }
    public var height: Int { isUpright ? 1280 : 720 }

    /// `master.m3u8`: H.264 Main at level 3.1 and AAC-LC.
    var mainPlaylist: String {
        // The encoder keeps under 1.2 times its average; the rest is sound and packaging.
        let peak = Self.maxBitrate * 6 / 5 + Self.audioBitrate + 150_000
        let average = Self.maxBitrate + Self.audioBitrate
        return """
            #EXTM3U
            #EXT-X-VERSION:7
            #EXT-X-INDEPENDENT-SEGMENTS
            #EXT-X-STREAM-INF:BANDWIDTH=\(peak),AVERAGE-BANDWIDTH=\(average),CODECS="avc1.4D401F,mp4a.40.2",\
            RESOLUTION=\(width)x\(height),FRAME-RATE=\(Self.framesPerSecond).000
            \(Self.rendition)/index.m3u8

            """
    }
}

/// `720/index.m3u8`: the last six segments the server has stored.
struct LivePlaylist: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        var number: Int
        var duration: Double
        var date: Date
        /// The file name of the encoder start this segment belongs to.
        var initName: String
        var isDiscontinuous = false
    }

    static let window = 6

    private(set) var entries: [Entry] = []
    /// Counts listed segments, not file numbers: a dropped segment leaves a hole in the file numbers, and players need
    /// this to go up by exactly one for each segment that leaves the list.
    private(set) var mediaSequence = 0
    private(set) var discontinuitySequence = 0
    private var last: Int?

    /// `continues`: this device sent to the same session before (the app was closed on air), so the first segment does
    /// not follow what players already have.
    init(continues: Bool = false) { last = continues ? -1 : nil }

    /// Lists a stored segment. A hole in the numbers (dropped segments, a new encoder start) is a discontinuity; the
    /// server marks the recording by the same rule.
    mutating func add(number: Int, duration: Double, date: Date, initName: String) {
        var entry = Entry(number: number, duration: duration, date: date, initName: initName)
        if let last { entry.isDiscontinuous = number != last + 1 }
        if entries.isEmpty { mediaSequence = number }
        last = number
        entries.append(entry)
        while entries.count > Self.window {
            if entries.removeFirst().isDiscontinuous { discontinuitySequence += 1 }
            mediaSequence += 1
        }
    }

    var text: String {
        var lines = [
            "#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:\(Int(LiveFormat.segmentSeconds))",
            "#EXT-X-MEDIA-SEQUENCE:\(mediaSequence)", "#EXT-X-DISCONTINUITY-SEQUENCE:\(discontinuitySequence)",
            "#EXT-X-INDEPENDENT-SEGMENTS",
        ]
        var initName: String?
        for entry in entries {
            if entry.isDiscontinuous { lines.append("#EXT-X-DISCONTINUITY") }
            if entry.initName != initName {
                lines.append("#EXT-X-MAP:URI=\"\(entry.initName)\"")
                initName = entry.initName
            }
            lines.append("#EXT-X-PROGRAM-DATE-TIME:\(Self.timestamp(entry.date))")
            lines.append("#EXTINF:\(Self.seconds(entry.duration)),")
            lines.append(LiveFiles.segment(entry.number))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func timestamp(_ date: Date) -> String {
        date.ISO8601Format(
            .iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .omitted))
    }

    /// Three decimals with a point, whatever the device's language. Never zero: the server lists no such segment.
    private static func seconds(_ value: Double) -> String {
        let millis = max(1, Int((value * 1000).rounded()))
        let fraction = String(millis % 1000)
        return "\(millis / 1000).\(String(repeating: "0", count: 3 - fraction.count))\(fraction)"
    }
}

/// File names the server accepts.
enum LiveFiles {
    static let main = "master.m3u8"
    static let playlist = "index.m3u8"
    /// `init_<n>.mp4` has at most three digits.
    static let maxInitNumber = 999

    static func segment(_ number: Int) -> String { "seg_\(number).m4s" }
    static func initialization(_ number: Int) -> String { number == 0 ? "init.mp4" : "init_\(number).mp4" }
}
