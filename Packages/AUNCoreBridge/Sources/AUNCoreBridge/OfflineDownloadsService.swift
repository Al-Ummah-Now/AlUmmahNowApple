import Foundation

/// Plain progressive MP4 download answer from `POST /api/v1/videos/:id/downloads` (E14-D1 / E14-D5).
public struct OfflineDownloadMedia: Codable, Hashable, Sendable {
    public var videoId: String
    public var r2Rev: String
    public var url: URL
    public var contentType: String
    public var bytes: Int64?
    public var rung: String

    public init(
        videoId: String, r2Rev: String, url: URL, contentType: String = "video/mp4", bytes: Int64? = nil, rung: String
    ) {
        self.videoId = videoId
        self.r2Rev = r2Rev
        self.url = url
        self.contentType = contentType
        self.bytes = bytes
        self.rung = rung
    }
}

/// Server answer for one item in `POST /api/v1/downloads/sync` (hygiene cleanup for deleted/private/disabled videos).
public struct AvailabilitySyncDecision: Codable, Hashable, Sendable {
    public var videoId: String
    public var available: Bool
    public var reason: String?

    public init(videoId: String, available: Bool, reason: String? = nil) {
        self.videoId = videoId
        self.available = available
        self.reason = reason
    }
}

/// One monotonic revocation entry from `GET /api/v1/downloads/revocations?since=<seq>` (E14-D8).
public struct DownloadRevocationEntry: Codable, Hashable, Sendable {
    public var seq: UInt64
    public var videoId: String

    public init(seq: UInt64, videoId: String) {
        self.seq = seq
        self.videoId = videoId
    }
}

/// Cursor-paginated revocations page from `GET /api/v1/downloads/revocations?since=<seq>`.
public struct DownloadRevocationsPage: Codable, Hashable, Sendable {
    public var entries: [DownloadRevocationEntry]
    public var cursor: UInt64
    public var hasMore: Bool

    public init(entries: [DownloadRevocationEntry], cursor: UInt64, hasMore: Bool) {
        self.entries = entries
        self.cursor = cursor
        self.hasMore = hasMore
    }
}

/// One audio track returned by `GET /api/v1/videos/:id/audio` (E14-S3b / E14-D5).
public struct ListenAudioTrack: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var language: String
    public var label: String
    public var kind: String
    public var isDefault: Bool

    public init(id: String, language: String, label: String, kind: String, isDefault: Bool) {
        self.id = id
        self.language = language
        self.label = label
        self.kind = kind
        self.isDefault = isDefault
    }
}

/// Audio-first HLS playback answer from `GET /api/v1/videos/:id/audio[?trackId=<id>]`.
/// Short-lived signed URLs must never be persisted to disk.
public struct ListenAudioStream: Codable, Hashable, Sendable {
    public var videoId: String
    public var url: URL
    public var contentType: String
    public var trackId: String?
    public var tracks: [ListenAudioTrack]

    public init(
        videoId: String, url: URL, contentType: String = "application/vnd.apple.mpegurl",
        trackId: String? = nil, tracks: [ListenAudioTrack] = []
    ) {
        self.videoId = videoId
        self.url = url
        self.contentType = contentType
        self.trackId = trackId
        self.tracks = tracks
    }
}

/// Authenticated API client for Listen mode and plain-file offline downloads (E14-S3a, E14-S3b, E14-D8).
public protocol OfflineDownloadsServicing: Sendable {
    func viewerFeatures() async throws -> UserFeatures
    func createDownload(videoId: String) async throws -> OfflineDownloadMedia
    func syncAvailability(videoIds: [String]) async throws -> [AvailabilitySyncDecision]
    func fetchRevocations(since: UInt64) async throws -> DownloadRevocationsPage
    func fetchAudioStream(videoId: String, trackId: String?) async throws -> ListenAudioStream
}

extension OfflineDownloadsServicing {
    public func fetchAudioStream(videoId: String) async throws -> ListenAudioStream {
        try await fetchAudioStream(videoId: videoId, trackId: nil)
    }
}

/// Native URLSession client for `/api/v1/videos/:id/downloads`, `/api/v1/downloads/sync`,
/// `/api/v1/downloads/revocations`, and `/api/v1/videos/:id/audio`.
public struct NativeOfflineDownloadsService: OfflineDownloadsServicing {
    private let baseURL: URL
    private let auth: any AuthSessionProviding
    private let session: URLSession

    public init(baseURL: URL, auth: any AuthSessionProviding, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.auth = auth
        self.session = session
    }

    private struct DownloadCreateEnvelope: Decodable {
        struct Media: Decodable {
            var url: String
            var contentType: String
            var bytes: Int64?
            var rung: String
        }
        var videoId: String
        var r2Rev: String
        var media: Media
    }

    private struct SyncEnvelope: Decodable {
        var results: [AvailabilitySyncDecision]
    }

    private struct RevocationsEnvelope: Decodable {
        var entries: [DownloadRevocationEntry]?
        var items: [DownloadRevocationEntry]?
        var revocations: [DownloadRevocationEntry]?
        var nextCursor: UInt64?
        var cursor: UInt64?
        var hasMore: Bool?
    }

    private struct AudioEnvelope: Decodable {
        var videoId: String
        var url: String
        var contentType: String
        var trackId: String?
        var tracks: [ListenAudioTrack]
    }

    private struct ResultWrapper<T: Decodable>: Decodable {
        var result: T
    }

    public func viewerFeatures() async throws -> UserFeatures {
        let token = try? await auth.accessToken()
        let data = try await send(method: "GET", path: "/api/me/features", bearerToken: token)
        return try decode(UserFeatures.self, from: data)
    }

    public func createDownload(videoId: String) async throws -> OfflineDownloadMedia {
        guard SafeInput.isSafePathSegment(videoId) else { throw CoreError.notFound }
        let token = try await requireToken()
        let body = try JSONSerialization.data(withJSONObject: [:])
        let data = try await send(
            method: "POST", path: "/api/v1/videos/\(videoId)/downloads", body: body, bearerToken: token)
        let raw = try decodeUnwrapped(DownloadCreateEnvelope.self, from: data)
        guard let url = URL(string: raw.media.url) else { throw CoreError.decoding }
        return OfflineDownloadMedia(
            videoId: raw.videoId, r2Rev: raw.r2Rev, url: url, contentType: raw.media.contentType,
            bytes: raw.media.bytes, rung: raw.media.rung)
    }

    public func syncAvailability(videoIds: [String]) async throws -> [AvailabilitySyncDecision] {
        guard !videoIds.isEmpty else { return [] }
        let token = try await requireToken()
        var allResults: [AvailabilitySyncDecision] = []
        var offset = 0
        while offset < videoIds.count {
            let end = min(offset + 50, videoIds.count)
            let chunk = Array(videoIds[offset..<end])
            let body = try JSONSerialization.data(withJSONObject: ["videoIds": chunk])
            let data = try await send(method: "POST", path: "/api/v1/downloads/sync", body: body, bearerToken: token)
            let env = try decodeUnwrapped(SyncEnvelope.self, from: data)
            allResults.append(contentsOf: env.results)
            offset = end
        }
        return allResults
    }

    public func fetchRevocations(since: UInt64) async throws -> DownloadRevocationsPage {
        let token = try await requireToken()
        let data = try await send(
            method: "GET",
            path: "/api/v1/downloads/revocations",
            query: [URLQueryItem(name: "since", value: String(since))],
            bearerToken: token)
        let env = try decodeUnwrapped(RevocationsEnvelope.self, from: data)
        let entries = env.entries ?? env.items ?? env.revocations ?? []
        let maxSeq = entries.map(\.seq).max() ?? since
        let nextCursor = max(since, env.nextCursor ?? env.cursor ?? maxSeq)
        let hasMore = env.hasMore ?? (entries.count >= 100)
        return DownloadRevocationsPage(entries: entries, cursor: nextCursor, hasMore: hasMore)
    }

    public func fetchAudioStream(videoId: String, trackId: String? = nil) async throws -> ListenAudioStream {
        guard SafeInput.isSafePathSegment(videoId) else { throw CoreError.notFound }
        let token = try await requireToken()
        var query: [URLQueryItem] = []
        if let trackId, !trackId.isEmpty {
            query.append(URLQueryItem(name: "trackId", value: trackId))
        }
        let data = try await send(
            method: "GET", path: "/api/v1/videos/\(videoId)/audio", query: query, bearerToken: token)
        let env = try decodeUnwrapped(AudioEnvelope.self, from: data)
        guard let url = URL(string: env.url) else { throw CoreError.decoding }
        return ListenAudioStream(
            videoId: env.videoId, url: url, contentType: env.contentType, trackId: env.trackId, tracks: env.tracks)
    }

    private func requireToken() async throws -> String {
        guard let token = try await auth.accessToken(), !token.isEmpty else {
            throw CoreError.signInRequired
        }
        return token
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            UnreadableAnswers.note(type, error)
            throw CoreError.decoding
        }
    }

    private func decodeUnwrapped<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        if let wrapped = try? JSONDecoder().decode(ResultWrapper<T>.self, from: data) {
            return wrapped.result
        }
        return try decode(type, from: data)
    }

    private func send(
        method: String, path: String, query: [URLQueryItem] = [], body: Data? = nil, bearerToken: String? = nil
    ) async throws -> Data {
        guard var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false) else {
            throw CoreError.notFound
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw CoreError.notFound }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setAUNClient()
        if let bearerToken, !bearerToken.isEmpty {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut].contains(error.code) {
            throw CoreError.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            if let refusal = Refusal.parse(data) { throw CoreError.refused(refusal) }
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                (obj["code"] as? String) == Refusal.featureOff || (obj["error"] as? String) == Refusal.featureOff
            {
                throw CoreError.featureOff
            }
            switch status {
            case 401: throw CoreError.signInRequired
            case 403: throw CoreError.forbidden
            case 404: throw CoreError.notFound
            default: throw CoreError.http(status: status)
            }
        }
        return data
    }
}

/// Hermetic no-op service for fixtures and UI previews.
public struct NoopOfflineDownloadsService: OfflineDownloadsServicing {
    public init() {}
    public func viewerFeatures() async throws -> UserFeatures { .none }
    public func createDownload(videoId: String) async throws -> OfflineDownloadMedia { throw CoreError.featureOff }
    public func syncAvailability(videoIds: [String]) async throws -> [AvailabilitySyncDecision] { [] }
    public func fetchRevocations(since: UInt64) async throws -> DownloadRevocationsPage {
        DownloadRevocationsPage(entries: [], cursor: since, hasMore: false)
    }
    public func fetchAudioStream(videoId: String, trackId: String?) async throws -> ListenAudioStream {
        throw CoreError.featureOff
    }
}
