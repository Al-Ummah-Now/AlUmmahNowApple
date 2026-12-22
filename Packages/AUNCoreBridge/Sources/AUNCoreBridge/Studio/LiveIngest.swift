import Foundation

/// The key a stream is sent with. Every way of turning it into text gives `[stream key]`, so it cannot reach a log, a
/// screen or an error report by accident; only `reveal()` returns it, for the request itself.
public struct LiveStreamKey: Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public static let placeholder = "[stream key]"
    private let value: String

    public init(_ value: String) { self.value = value }

    public func reveal() -> String { value }

    /// `text` with the key taken out, also where it was percent-encoded.
    public func removed(from text: String) -> String {
        guard !value.isEmpty else { return text }
        let encoded = value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
        return text.replacingOccurrences(of: value, with: Self.placeholder)
            .replacingOccurrences(of: encoded, with: Self.placeholder)
    }

    public var description: String { Self.placeholder }
    public var debugDescription: String { Self.placeholder }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

/// Where a stream's encoder sends to (shared-types `LiveIngest`). The server's `ffmpegExample` holds the key too, so it
/// is not kept.
public struct LiveIngest: Hashable, Sendable {
    /// The only protocol the app itself can send (AlUmmahNow `docs/live-broadcast/APP-GO-LIVE.md`).
    public static let httpsHLS = "https-hls"

    public var transport: String
    public var url: String
    public var streamKey: LiveStreamKey

    public init(transport: String, url: String, streamKey: LiveStreamKey) {
        self.transport = transport
        self.url = url
        self.streamKey = streamKey
    }

    /// The folder this app sends the stream's files to, or nil when it cannot send to this server: another protocol, or
    /// an address that would send the key unencrypted. Plain HTTP is for a server on this computer only.
    public var folder: URL? {
        let key = streamKey.reveal()
        guard transport == Self.httpsHLS, NativeStudioService.segment(key) == key,
            let base = URL(string: url), let host = base.host(), base.query() == nil, base.user() == nil,
            base.scheme == "https" || (base.scheme == "http" && ["localhost", "127.0.0.1"].contains(host))
        else { return nil }
        return base.appending(path: key, directoryHint: .isDirectory)
    }
}

/// The server's side of going live from this device.
public protocol LiveBroadcastServicing: Sendable {
    /// The settings to send with, asked for with `protocol=https-hls`; nil when the stream is over. Check
    /// `LiveIngest.folder`: the answer can still be another protocol.
    func liveIngest(streamID: String, channelID: String?) async throws -> LiveIngest?
    /// Ends the stream; its recording follows.
    func endLiveStream(streamID: String, channelID: String?) async throws
}

extension NativeStudioService: LiveBroadcastServicing {
    private struct IngestAnswer: Decodable {
        struct Result: Decodable { let ingest: Settings? }
        struct Settings: Decodable {
            let `protocol`: String?
            let url: String?
            let streamKey: String?
        }
        let result: Result
    }

    public func liveIngest(streamID: String, channelID: String?) async throws -> LiveIngest? {
        let answer = try await client.send(
            .get, "/api/live-streams/\(Self.segment(streamID))/ingest",
            query: [URLQueryItem(name: "protocol", value: LiveIngest.httpsHLS)], channelID: channelID, as: IngestAnswer.self)
        return answer.result.ingest.map {
            LiveIngest(transport: $0.protocol ?? "", url: $0.url ?? "", streamKey: LiveStreamKey($0.streamKey ?? ""))
        }
    }

    public func endLiveStream(streamID: String, channelID: String?) async throws {
        try await client.sendRaw(.post, "/api/live-streams/\(Self.segment(streamID))/end", channelID: channelID)
    }
}

extension UnavailableStudioRoutes: LiveBroadcastServicing {
    func liveIngest(streamID: String, channelID: String?) async throws -> LiveIngest? { throw CoreError.notFound }
    func endLiveStream(streamID: String, channelID: String?) async throws { throw CoreError.notFound }
}
