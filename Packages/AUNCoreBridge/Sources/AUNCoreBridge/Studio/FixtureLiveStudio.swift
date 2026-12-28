import Foundation

/// The fixture channel's live streams, shared by every copy of one `FixtureStudioService`. Nothing is sent anywhere.
actor FixtureLiveStore {
    /// What UI tests ask for (`-AUNFixtureLive`): this month's hours are used, the encoder is already sending, the
    /// recording is ready, the live service cannot take the app's own picture, or it gives encoders an HTTPS address.
    enum Mode: String { case normal, hoursUsed, encoderSending, recordingReady, encoderOnly, encoderHTTPS }

    static var launchMode: Mode {
        UserDefaults.standard.string(forKey: "AUNFixtureLive").flatMap(Mode.init(rawValue:)) ?? .normal
    }

    /// 42:18.
    static let length: TimeInterval = 2538
    static let viewers = 128
    static let peakViewers = 164

    private let mode: Mode
    private var streams: [StudioLiveStream]
    private var messages: [String: [LiveChatMessage]] = [:]
    private var next = 1

    init(mode: Mode = launchMode, now: Date = Date()) {
        self.mode = mode
        let arabic = FixtureLibrary.prefersArabic()
        let today = FixtureLibrary.today(now)
        streams = [
            StudioLiveStream(
                id: "fixture-live-khutbah", title: arabic ? "خطبة الجمعة" : "Friday khutbah",
                thumbnailURL: FixtureLibrary.thumbnail("khutbah"),
                scheduledStart: today.addingTimeInterval(3 * 86_400 + 13 * 3600),
                createdAt: today),
            StudioLiveStream(
                id: "fixture-live-adhkar", title: arabic ? "أذكار المساء" : "Evening adhkar", status: .ended,
                thumbnailURL: FixtureLibrary.thumbnail("ramadan"), startedAt: today.addingTimeInterval(-6 * 3600),
                endedAt: today.addingTimeInterval(-6 * 3600 + Self.length), createdAt: today.addingTimeInterval(-7 * 3600),
                peakViewers: Self.peakViewers),
        ]
    }

    private static func chat() -> [LiveChatMessage] {
        let arabic = FixtureLibrary.prefersArabic()
        func pick(_ en: String, _ ar: String) -> String { arabic ? ar : en }
        return [
            LiveChatMessage(
                id: "fixture-chat-1", authorName: pick("Maryam Haddad", "مريم حداد"),
                text: pick("Assalamu alaikum from Jeddah", "السلام عليكم من جدة"), offsetMs: 60_000),
            LiveChatMessage(
                id: "fixture-chat-2", authorName: pick("Omar Saleh", "عمر صالح"),
                text: pick("The sound is clear, jazakum Allah khayran", "الصوت واضح، جزاكم الله خيرًا"), offsetMs: 120_000),
            LiveChatMessage(
                id: "fixture-chat-3", authorName: pick("Yusuf Ali", "يوسف علي"),
                text: pick("Which adhkar comes after this one?", "أي الأذكار يأتي بعد هذا؟"), offsetMs: 180_000),
        ]
    }

    func list() -> [StudioLiveStream] { streams }

    func create(_ draft: LiveDraft) -> StudioLiveStream {
        defer { next += 1 }
        let stream = Self.apply(draft, to: StudioLiveStream(id: "fixture-live-\(next)", title: "", createdAt: Date()))
        streams.insert(stream, at: 0)
        return stream
    }

    func update(_ id: String, _ draft: LiveDraft) throws -> StudioLiveStream {
        try change(id) { $0 = Self.apply(draft, to: $0) }
    }

    func delete(_ id: String) { streams.removeAll { $0.id == id } }

    func ingest(_ id: String, app: Bool) throws -> LiveIngest? {
        guard try stream(id).status != .ended else { return nil }
        if app ? mode != .encoderOnly : mode == .encoderHTTPS {
            return LiveIngest(
                transport: LiveIngest.httpsHLS, url: "https://live.example.test/ingest",
                streamKey: LiveStreamKey("fixture-stream-key"))
        }
        return LiveIngest(
            transport: "rtmp", url: "rtmp://live.example.test/live", streamKey: LiveStreamKey("fixture-stream-key"))
    }

    func start(_ id: String) throws {
        _ = try change(id) {
            $0.status = .live
            $0.startedAt = Date()
        }
        messages[id] = Self.chat()
    }

    func end(_ id: String) throws {
        _ = try change(id) {
            guard $0.status == .live else { return }
            $0.status = .ended
            $0.endedAt = Date()
            $0.startedAt = Date().addingTimeInterval(-Self.length)
            $0.peakViewers = Self.peakViewers
        }
    }

    func state(_ id: String) throws -> StudioLiveState {
        let stream = try stream(id)
        let live = stream.status == .live
        return StudioLiveState(
            status: stream.status, isReceiving: live || mode == .encoderSending,
            recordingURL: stream.status == .ended && mode == .recordingReady
                ? URL(string: "https://fixtures.invalid/recording.m3u8") : nil,
            startedAt: stream.startedAt, endedAt: stream.endedAt, viewers: live ? Self.viewers : nil,
            hasChat: live && stream.allowsChat, canPost: live && stream.allowsChat, pollAfter: 5)
    }

    func chat(_ id: String) -> StudioLiveChat { StudioLiveChat(messages: messages[id] ?? [], pollAfter: 5) }

    func say(_ text: String, in id: String) throws -> LiveChatMessage {
        let clean = try LiveChatText.validated(text)
        let message = LiveChatMessage(
            id: "fixture-chat-mine-\((messages[id] ?? []).count)", authorName: FixtureAccountService.creator.name ?? "",
            authorRole: .owner, text: clean, offsetMs: 240_000)
        messages[id, default: []].append(message)
        return message
    }

    private func stream(_ id: String) throws -> StudioLiveStream {
        guard let stream = streams.first(where: { $0.id == id }) else { throw CoreError.notFound }
        return stream
    }

    private func change(_ id: String, _ edit: (inout StudioLiveStream) -> Void) throws -> StudioLiveStream {
        guard let index = streams.firstIndex(where: { $0.id == id }) else { throw CoreError.notFound }
        edit(&streams[index])
        return streams[index]
    }

    private static func apply(_ draft: LiveDraft, to stream: StudioLiveStream) -> StudioLiveStream {
        var changed = stream
        changed.title = draft.title
        changed.description = draft.description
        changed.isPrivate = draft.isPrivate
        changed.allowsChat = draft.allowsChat
        changed.slowModeSeconds = draft.slowModeSeconds
        changed.scheduledStart = draft.scheduledStart
        changed.tags = draft.tags
        return changed
    }
}

extension FixtureStudioService: LiveBroadcastServicing, LiveStudioServicing {
    public func liveIngest(streamID: String, channelID: String?) async throws -> LiveIngest? {
        let ingest = try await live.ingest(streamID, app: true)
        // The app's own picture is what puts a stream on air; the fixture has no server to notice it.
        if ingest?.folder != nil { try await live.start(streamID) }
        return ingest
    }
    public func endLiveStream(streamID: String, channelID: String?) async throws { try await live.end(streamID) }

    public func liveStreams(channelID: String) async throws -> [StudioLiveStream] { await live.list() }
    public func createLiveStream(_ draft: LiveDraft, withChat: Bool, channelID: String) async throws -> StudioLiveStream {
        try refuseWrites()
        return await live.create(draft)
    }
    public func updateLiveStream(
        id: String, _ draft: LiveDraft, withChat: Bool, channelID: String
    ) async throws -> StudioLiveStream { try await live.update(id, draft) }
    public func deleteLiveStream(id: String, channelID: String) async throws { await live.delete(id) }
    public func encoderIngest(streamID: String, channelID: String) async throws -> LiveIngest? {
        try await live.ingest(streamID, app: false)
    }
    public func startLiveStream(id: String, channelID: String) async throws -> LiveIngest? {
        try await live.start(id)
        return try await live.ingest(id, app: false)
    }
    public func liveState(streamID: String, channelID: String) async throws -> StudioLiveState {
        try await live.state(streamID)
    }
    public func liveChat(streamID: String, channelID: String) async throws -> StudioLiveChat { await live.chat(streamID) }
    public func sendLiveChat(_ text: String, streamID: String, channelID: String) async throws -> LiveChatMessage {
        try await live.say(text, in: streamID)
    }
}
