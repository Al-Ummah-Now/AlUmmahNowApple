import Foundation

/// What a creator fills in before a stream (`POST` and `PATCH /api/live-streams`).
public struct LiveDraft: Hashable, Sendable {
    /// The waits the server takes between one viewer's messages, in seconds; 0 is off.
    public static let slowModes = [0, 5, 10, 30, 60]

    public var title: String
    public var description: String
    public var isPrivate: Bool
    public var allowsChat: Bool
    public var slowModeSeconds: Int
    public var scheduledStart: Date?
    public var tags: [String]

    public init(
        title: String = "", description: String = "", isPrivate: Bool = false, allowsChat: Bool = true,
        slowModeSeconds: Int = 0, scheduledStart: Date? = nil, tags: [String] = []
    ) {
        self.title = title
        self.description = description
        self.isPrivate = isPrivate
        self.allowsChat = allowsChat
        self.slowModeSeconds = slowModeSeconds
        self.scheduledStart = scheduledStart
        self.tags = tags
    }

    /// The request body. The chat fields go out only where live chat is on for this person, as on the website.
    struct Body: Encodable, Equatable {
        var title: String
        var description: String
        var isPrivate: Bool
        var allowChat: Bool?
        var slowModeSeconds: Int?
        var scheduledStartTime: Date?
        var tags: [String]
    }

    func body(withChat: Bool) -> Body {
        Body(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            description: description.trimmingCharacters(in: .whitespacesAndNewlines), isPrivate: isPrivate,
            allowChat: withChat ? allowsChat : nil, slowModeSeconds: withChat ? slowModeSeconds : nil,
            scheduledStartTime: scheduledStart, tags: tags)
    }
}

/// A channel's stream as its creator sees it. The record also holds the stream key; it is not kept.
public struct StudioLiveStream: Identifiable, Hashable, Sendable, Decodable {
    public var id: String
    public var title: String
    public var description: String
    public var status: LiveStatus
    public var kind: LiveKind
    public var isPrivate: Bool
    public var allowsChat: Bool
    public var slowModeSeconds: Int
    public var thumbnailURL: URL?
    public var scheduledStart: Date?
    public var startedAt: Date?
    public var endedAt: Date?
    public var createdAt: Date?
    public var peakViewers: Int
    public var tags: [String]

    enum CodingKeys: String, CodingKey {
        case id, title, description, status, kind, isPrivate, allowChat, slowModeSeconds, peakViewers, tags
        case thumbnailURL = "thumbnailUrl"
        case scheduledStart = "scheduledStartTime"
        case startedAt = "actualStartTime"
        case endedAt = "actualEndTime"
        case createdAt = "dateCreated"
    }

    public init(
        id: String, title: String, description: String = "", status: LiveStatus = .scheduled, kind: LiveKind = .live,
        isPrivate: Bool = false, allowsChat: Bool = true, slowModeSeconds: Int = 0, thumbnailURL: URL? = nil,
        scheduledStart: Date? = nil, startedAt: Date? = nil, endedAt: Date? = nil, createdAt: Date? = nil,
        peakViewers: Int = 0, tags: [String] = []
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.status = status
        self.kind = kind
        self.isPrivate = isPrivate
        self.allowsChat = allowsChat
        self.slowModeSeconds = slowModeSeconds
        self.thumbnailURL = thumbnailURL
        self.scheduledStart = scheduledStart
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.createdAt = createdAt
        self.peakViewers = peakViewers
        self.tags = tags
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        status = try c.decode(LiveStatus.self, forKey: .status)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        description = (try? c.decodeIfPresent(String.self, forKey: .description)) ?? ""
        kind = (try? c.decodeIfPresent(LiveKind.self, forKey: .kind)) ?? .live
        isPrivate = (try? c.decodeIfPresent(Bool.self, forKey: .isPrivate)) ?? false
        allowsChat = (try? c.decodeIfPresent(Bool.self, forKey: .allowChat)) ?? true
        slowModeSeconds = (try? c.decodeIfPresent(Int.self, forKey: .slowModeSeconds)) ?? 0
        thumbnailURL = try? c.decodeIfPresent(URL.self, forKey: .thumbnailURL)
        scheduledStart = try? c.decodeIfPresent(Date.self, forKey: .scheduledStart)
        startedAt = try? c.decodeIfPresent(Date.self, forKey: .startedAt)
        endedAt = try? c.decodeIfPresent(Date.self, forKey: .endedAt)
        createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
        peakViewers = (try? c.decodeIfPresent(Int.self, forKey: .peakViewers)) ?? 0
        tags = TagRules.cleaned((try? c.decodeIfPresent([String].self, forKey: .tags)) ?? [])
    }

    public var draft: LiveDraft {
        LiveDraft(
            title: title, description: description, isPrivate: isPrivate, allowsChat: allowsChat,
            slowModeSeconds: slowModeSeconds, scheduledStart: scheduledStart, tags: tags)
    }
}

/// How a stream is doing now, for the one who runs it (`GET /api/live-streams/:id/state` with the token).
public struct StudioLiveState: Hashable, Sendable, Decodable {
    public var status: LiveStatus
    /// The server is getting the encoder's picture.
    public var isReceiving: Bool
    public var recordingURL: URL?
    public var startedAt: Date?
    public var endedAt: Date?
    public var viewers: Int?
    public var hasChat: Bool
    public var canPost: Bool
    /// Seconds until the server wants this read again; nil when it does not say.
    public var pollAfter: TimeInterval?

    enum CodingKeys: String, CodingKey {
        case status, receiving, startedAt, endedAt, viewers, chat, pollAfterMs
        case recordingURL = "vodUrl"
    }
    private struct Chat: Decodable {
        var enabled: Bool?
        var canPost: Bool?
    }

    public init(
        status: LiveStatus, isReceiving: Bool = false, recordingURL: URL? = nil, startedAt: Date? = nil, endedAt: Date? = nil,
        viewers: Int? = nil, hasChat: Bool = false, canPost: Bool = false, pollAfter: TimeInterval? = nil
    ) {
        self.status = status
        self.isReceiving = isReceiving
        self.recordingURL = recordingURL
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.viewers = viewers
        self.hasChat = hasChat
        self.canPost = canPost
        self.pollAfter = pollAfter
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = try c.decode(LiveStatus.self, forKey: .status)
        isReceiving = (try? c.decodeIfPresent(Bool.self, forKey: .receiving)) ?? false
        recordingURL = try? c.decodeIfPresent(URL.self, forKey: .recordingURL)
        startedAt = try? c.decodeIfPresent(Date.self, forKey: .startedAt)
        endedAt = try? c.decodeIfPresent(Date.self, forKey: .endedAt)
        viewers = try? c.decodeIfPresent(Int.self, forKey: .viewers)
        let chat = try? c.decodeIfPresent(Chat.self, forKey: .chat)
        hasChat = chat?.enabled ?? false
        canPost = chat?.canPost ?? false
        let wait = (try? c.decodeIfPresent(Double.self, forKey: .pollAfterMs)) ?? 0
        pollAfter = wait > 0 && wait.isFinite ? wait / 1000 : nil
    }
}

/// The newest messages of a running stream, oldest first.
public struct StudioLiveChat: Hashable, Sendable, Decodable {
    public var messages: [LiveChatMessage]
    /// There are older ones this answer leaves out.
    public var hasOlder: Bool
    public var pollAfter: TimeInterval?

    enum CodingKeys: String, CodingKey { case messages, hasMore, pollAfterMs }

    public init(messages: [LiveChatMessage], hasOlder: Bool = false, pollAfter: TimeInterval? = nil) {
        self.messages = messages
        self.hasOlder = hasOlder
        self.pollAfter = pollAfter
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        messages = try c.decode([LiveChatMessage].self, forKey: .messages)
        hasOlder = (try? c.decodeIfPresent(Bool.self, forKey: .hasMore)) ?? false
        let wait = (try? c.decodeIfPresent(Double.self, forKey: .pollAfterMs)) ?? 0
        pollAfter = wait > 0 && wait.isFinite ? wait / 1000 : nil
    }
}

/// A channel's live streams, for the people who run them (wiki 18.7, 19.7). Sending the picture is
/// `LiveBroadcastServicing`.
public protocol LiveStudioServicing: Sendable {
    /// The channel's newest streams.
    func liveStreams(channelID: String) async throws -> [StudioLiveStream]
    /// Creates the stream and its place on the live service. `withChat`: live chat is on for this person.
    func createLiveStream(_ draft: LiveDraft, withChat: Bool, channelID: String) async throws -> StudioLiveStream
    func updateLiveStream(
        id: String, _ draft: LiveDraft, withChat: Bool, channelID: String
    ) async throws -> StudioLiveStream
    func deleteLiveStream(id: String, channelID: String) async throws
    /// The server and key for OBS or another encoder; nil when the stream is over.
    func encoderIngest(streamID: String, channelID: String) async throws -> LiveIngest?
    /// Go live with an encoder. The answer can name another server or key than before.
    func startLiveStream(id: String, channelID: String) async throws -> LiveIngest?
    func liveState(streamID: String, channelID: String) async throws -> StudioLiveState
    func liveChat(streamID: String, channelID: String) async throws -> StudioLiveChat
    func sendLiveChat(_ text: String, streamID: String, channelID: String) async throws -> LiveChatMessage
}

extension NativeStudioService: LiveStudioServicing {
    private struct Answer<T: Decodable>: Decodable { let result: T }
    private struct StreamBody: Decodable { let stream: StudioLiveStream }
    private struct MessageBody: Decodable { let message: LiveChatMessage }
    private struct Text: Encodable { let text: String }
    /// One stream this app cannot read (a newer status) never takes the list with it.
    private struct ListBody: Decodable {
        struct Lenient: Decodable {
            let stream: StudioLiveStream?
            init(from decoder: any Decoder) throws { stream = try? StudioLiveStream(from: decoder) }
        }
        let data: [Lenient]
    }
    private struct IngestBody: Decodable {
        struct Settings: Decodable {
            let `protocol`: String?
            let url: String?
            let streamKey: String?
        }
        let ingest: Settings?

        var value: LiveIngest? {
            ingest.map {
                LiveIngest(transport: $0.protocol ?? "", url: $0.url ?? "", streamKey: LiveStreamKey($0.streamKey ?? ""))
            }
        }
    }

    private static func livePath(_ id: String, _ tail: String = "") throws -> String {
        "/api/live-streams/\(try checkedSegment(id))\(tail)"
    }

    public func liveStreams(channelID: String) async throws -> [StudioLiveStream] {
        try await client.send(
            .get, "/api/live-streams",
            query: [URLQueryItem(name: "channelId", value: channelID), URLQueryItem(name: "limit", value: "30")],
            channelID: channelID, as: Answer<ListBody>.self
        ).result.data.compactMap(\.stream)
    }

    public func createLiveStream(_ draft: LiveDraft, withChat: Bool, channelID: String) async throws -> StudioLiveStream {
        try await client.send(
            .post, "/api/live-streams", channelID: channelID, body: draft.body(withChat: withChat),
            as: Answer<StreamBody>.self
        ).result.stream
    }

    public func updateLiveStream(
        id: String, _ draft: LiveDraft, withChat: Bool, channelID: String
    ) async throws -> StudioLiveStream {
        try await client.send(
            .patch, try Self.livePath(id), channelID: channelID, body: draft.body(withChat: withChat),
            as: Answer<StreamBody>.self
        ).result.stream
    }

    public func deleteLiveStream(id: String, channelID: String) async throws {
        try await client.sendRaw(.delete, try Self.livePath(id), channelID: channelID)
    }

    public func encoderIngest(streamID: String, channelID: String) async throws -> LiveIngest? {
        try await client.send(
            .get, try Self.livePath(streamID, "/ingest"), channelID: channelID, as: Answer<IngestBody>.self
        ).result.value
    }

    public func startLiveStream(id: String, channelID: String) async throws -> LiveIngest? {
        try await client.send(
            .post, try Self.livePath(id, "/start"), channelID: channelID, as: Answer<IngestBody>.self
        ).result.value
    }

    public func liveState(streamID: String, channelID: String) async throws -> StudioLiveState {
        try await client.send(
            .get, try Self.livePath(streamID, "/state"), channelID: channelID, as: Answer<StudioLiveState>.self
        ).result
    }

    public func liveChat(streamID: String, channelID: String) async throws -> StudioLiveChat {
        try await client.send(
            .get, try Self.livePath(streamID, "/chat"), channelID: channelID, as: Answer<StudioLiveChat>.self
        ).result
    }

    public func sendLiveChat(_ text: String, streamID: String, channelID: String) async throws -> LiveChatMessage {
        try await client.send(
            .post, try Self.livePath(streamID, "/chat"), channelID: channelID,
            body: Text(text: try LiveChatText.validated(text)), as: Answer<MessageBody>.self
        ).result.message
    }
}

extension UnavailableStudioRoutes: LiveStudioServicing {
    func liveStreams(channelID: String) async throws -> [StudioLiveStream] { throw CoreError.notFound }
    func createLiveStream(_ draft: LiveDraft, withChat: Bool, channelID: String) async throws -> StudioLiveStream {
        throw CoreError.notFound
    }
    func updateLiveStream(
        id: String, _ draft: LiveDraft, withChat: Bool, channelID: String
    ) async throws -> StudioLiveStream { throw CoreError.notFound }
    func deleteLiveStream(id: String, channelID: String) async throws { throw CoreError.notFound }
    func encoderIngest(streamID: String, channelID: String) async throws -> LiveIngest? { throw CoreError.notFound }
    func startLiveStream(id: String, channelID: String) async throws -> LiveIngest? { throw CoreError.notFound }
    func liveState(streamID: String, channelID: String) async throws -> StudioLiveState { throw CoreError.notFound }
    func liveChat(streamID: String, channelID: String) async throws -> StudioLiveChat { throw CoreError.notFound }
    func sendLiveChat(_ text: String, streamID: String, channelID: String) async throws -> LiveChatMessage {
        throw CoreError.notFound
    }
}
