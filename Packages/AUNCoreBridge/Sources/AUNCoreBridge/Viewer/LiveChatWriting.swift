import Foundation

/// What the signed-in viewer may do in one stream's chat (`GET /api/live-streams/:id/state` with the token): whether
/// they may post, the stream's slow mode and subscribers-only rule, whether they moderate it, and its reminder.
public struct LiveViewerState: Hashable, Sendable {
    public struct Reminder: Hashable, Sendable {
        /// The stream takes reminders (it is coming and reminders are on).
        public var enabled: Bool
        public var count: Int
        public var isSet: Bool

        public init(enabled: Bool = false, count: Int = 0, isSet: Bool = false) {
            self.enabled = enabled
            self.count = count
            self.isSet = isSet
        }
    }

    public var canPost: Bool
    /// 0, 5, 10, 30 or 60 seconds between one person's messages; moderators are exempt.
    public var slowModeSeconds: Int
    public var subscribersOnly: Bool
    public var canModerate: Bool
    public var reminder: Reminder

    public init(
        canPost: Bool = false, slowModeSeconds: Int = 0, subscribersOnly: Bool = false, canModerate: Bool = false,
        reminder: Reminder = Reminder()
    ) {
        self.canPost = canPost
        self.slowModeSeconds = slowModeSeconds
        self.subscribersOnly = subscribersOnly
        self.canModerate = canModerate
        self.reminder = reminder
    }

    /// The wait the server keeps between one person's messages: the slow mode, or two seconds (one for moderators).
    public var gapSeconds: Int {
        if canModerate { return 1 }
        return max(2, slowModeSeconds)
    }
}

/// What a moderator (or, for `remove`, the author) does to a message.
public enum LiveChatAction: String, Codable, Sendable, CaseIterable {
    case remove, restore, pin, unpin
    case blockAuthor = "block_author"
}

/// Writing in a live chat and the stream's reminder, as the signed-in viewer. Reading stays on `LiveServicing`.
public protocol LiveChatWriting: Sendable {
    func viewerState(streamID: String) async throws -> LiveViewerState
    /// The message as the server stored it; refusals carry their `live_chat_*` code and `retryAfter`.
    func send(_ text: String, streamID: String) async throws -> LiveChatMessage
    func moderate(_ action: LiveChatAction, messageID: String, streamID: String) async throws
    /// Messages the AI scan held, for the stream's moderators.
    func held(streamID: String) async throws -> [LiveChatMessage]
    /// The reminder after the change.
    func setReminder(_ on: Bool, streamID: String) async throws -> LiveViewerState.Reminder
}

/// Chat text before it is sent: trimmed, not empty, 500 code points at most (the server's own checks).
public enum LiveChatText {
    public static func validated(_ text: String) throws -> String {
        let clean = ViewerText.trimmed(text)
        guard !clean.isEmpty else { throw CoreError.refused(Refusal(code: Refusal.liveChatEmpty)) }
        guard ViewerText.length(clean) <= ViewerText.chatLimit else {
            throw CoreError.refused(Refusal(code: Refusal.liveChatTooLong))
        }
        return clean
    }
}

public struct NativeLiveChatService: LiveChatWriting {
    private let http: ViewerHTTP

    public init(baseURL: URL, auth: any AuthSessionProviding, session: URLSession = .shared) {
        http = ViewerHTTP(baseURL: baseURL, auth: auth, session: session)
    }

    private static func base(_ streamID: String) throws -> String {
        guard SafeInput.isSafePathSegment(streamID) else { throw CoreError.notFound }
        return "/api/live-streams/\(streamID)"
    }

    private struct StateBody: Decodable {
        struct Chat: Decodable {
            var slowModeSeconds: Int?
            var subscribersOnly: Bool?
            var canPost: Bool?
        }
        struct Reminder: Decodable {
            var enabled: Bool?
            var count: Int?
            var set: Bool?
        }
        var chat: Chat?
        var canModerate: Bool?
        var reminder: Reminder?
    }

    public func viewerState(streamID: String) async throws -> LiveViewerState {
        let body: Wrapped<StateBody> = try await http.get(try Self.base(streamID) + "/state")
        let state = body.value
        return LiveViewerState(
            canPost: state.chat?.canPost ?? false, slowModeSeconds: state.chat?.slowModeSeconds ?? 0,
            subscribersOnly: state.chat?.subscribersOnly ?? false, canModerate: state.canModerate ?? false,
            reminder: .init(
                enabled: state.reminder?.enabled ?? false, count: state.reminder?.count ?? 0,
                isSet: state.reminder?.set ?? false))
    }

    private struct SendBody: Encodable { var text: String }
    private struct Sent: Decodable { var message: LiveChatMessage }

    public func send(_ text: String, streamID: String) async throws -> LiveChatMessage {
        let clean = try LiveChatText.validated(text)
        let body: Wrapped<Sent> = try await http.send(
            "POST", try Self.base(streamID) + "/chat", body: SendBody(text: clean))
        return body.value.message
    }

    private struct ModerateBody: Encodable { var action: LiveChatAction }

    public func moderate(_ action: LiveChatAction, messageID: String, streamID: String) async throws {
        guard SafeInput.isSafePathSegment(messageID) else { throw CoreError.notFound }
        try await http.perform(
            "POST", try Self.base(streamID) + "/chat/\(messageID)/moderate", body: ModerateBody(action: action))
    }

    private struct HeldBody: Decodable { var messages: [Lenient<LiveChatMessage>] }

    public func held(streamID: String) async throws -> [LiveChatMessage] {
        let body: Wrapped<HeldBody> = try await http.get(try Self.base(streamID) + "/chat/held", signedIn: true)
        return body.value.messages.compactMap(\.value)
    }

    private struct ReminderBody: Decodable {
        var set: Bool?
        var count: Int?
    }

    public func setReminder(_ on: Bool, streamID: String) async throws -> LiveViewerState.Reminder {
        let body: Wrapped<ReminderBody> = try await http.send(on ? "POST" : "DELETE", try Self.base(streamID) + "/reminders")
        return .init(enabled: true, count: body.value.count ?? 0, isSet: body.value.set ?? on)
    }
}

/// A chat that takes what the viewer writes, for UI tests, screenshots and previews. `slowMode` seconds between two
/// messages, as the server keeps them; `moderator` makes the viewer one of the stream's team.
public actor FixtureLiveChatService: LiveChatWriting {
    private let viewer: CommentAuthor
    private let slowMode: Int
    private let moderator: Bool
    private let subscribersOnly: Bool
    private var lastSent: Date?
    private var lastText: String?
    private var reminders: [String: Bool] = [:]
    private var held: [LiveChatMessage]
    private var next = 1
    public private(set) var actions: [(LiveChatAction, String)] = []

    public init(
        viewer: CommentAuthor, slowMode: Int = 0, moderator: Bool = false, subscribersOnly: Bool = false,
        held: [LiveChatMessage] = []
    ) {
        self.viewer = viewer
        self.slowMode = slowMode
        self.moderator = moderator
        self.subscribersOnly = subscribersOnly
        self.held = held
    }

    public func viewerState(streamID: String) -> LiveViewerState {
        LiveViewerState(
            canPost: true, slowModeSeconds: slowMode, subscribersOnly: subscribersOnly, canModerate: moderator,
            reminder: .init(
                enabled: streamID != FixtureLiveService.liveID && streamID != FixtureLiveService.recordingID,
                count: 42 + (reminders[streamID] == true ? 1 : 0), isSet: reminders[streamID] == true))
    }

    public func send(_ text: String, streamID: String) throws -> LiveChatMessage {
        let clean = try LiveChatText.validated(text)
        let now = Date()
        let gap = moderator ? 1 : max(2, slowMode)
        if let lastSent, now.timeIntervalSince(lastSent) < Double(gap) {
            let wait = Int((Double(gap) - now.timeIntervalSince(lastSent)).rounded(.up))
            throw CoreError.refused(
                Refusal(code: slowMode > 0 ? Refusal.liveChatSlowMode : Refusal.rateLimited, retryAfter: wait))
        }
        if clean.range(of: #"https?://|www\."#, options: [.regularExpression, .caseInsensitive]) != nil, !moderator {
            throw CoreError.refused(Refusal(code: Refusal.liveChatLink))
        }
        if lastText == clean, let lastSent, now.timeIntervalSince(lastSent) < 30 {
            throw CoreError.refused(Refusal(code: Refusal.liveChatDuplicate, retryAfter: 30))
        }
        lastSent = now
        lastText = clean
        defer { next += 1 }
        return LiveChatMessage(
            id: "mine-\(next)", userID: viewer.userID, authorName: viewer.displayName,
            authorRole: moderator ? .moderator : nil, text: clean, offsetMs: 0)
    }

    public func moderate(_ action: LiveChatAction, messageID: String, streamID: String) throws {
        if action == .blockAuthor, messageID.hasPrefix("mine-") {
            throw CoreError.refused(Refusal(code: Refusal.liveChatCannotBlock))
        }
        actions.append((action, messageID))
        if action == .restore || action == .remove { held.removeAll { $0.id == messageID } }
    }

    public func held(streamID: String) -> [LiveChatMessage] { held }

    public func setReminder(_ on: Bool, streamID: String) -> LiveViewerState.Reminder {
        reminders[streamID] = on
        return .init(enabled: true, count: 42 + (on ? 1 : 0), isSet: on)
    }
}
