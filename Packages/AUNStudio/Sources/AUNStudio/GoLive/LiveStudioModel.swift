import AUNCoreBridge
import AUNDesign
import Foundation
import Observation

/// One live stream from the form to the recording (18.7, 19.7): sent by this device's camera or by another encoder.
@MainActor @Observable
final class LiveStudioModel {
    enum Source: Equatable { case device, encoder }

    enum Stage: Equatable {
        case setup
        /// The server and key are shown; the encoder's picture has not arrived.
        case encoder
        case onAir
        case ended
    }

    enum Connection: Equatable {
        case good, weak, reconnecting
        case paused(LiveInterruption)
    }

    private static let pollSeconds = 5.0
    private static let recordingPollSeconds = 15.0
    private static let keptMessages = 200

    let channelID: String
    let capture: LiveCapture?
    let broadcaster: LiveBroadcaster?
    /// Live chat is on for this person.
    let hasChatFeature: Bool

    private(set) var source: Source
    var draft = LiveDraft()
    let tags = TagFieldModel()
    let tagSource: TagSource
    private(set) var stream: StudioLiveStream?
    private(set) var ingest: LiveIngest?
    private(set) var state: StudioLiveState?
    /// The key of the text about what went wrong; nil when nothing did.
    private(set) var problem: String?
    private(set) var isTitleMissing = false
    /// A request that decides what comes next is on its way.
    private(set) var isBusy = false
    /// Go live was pressed for the encoder; the server waits for its picture.
    private(set) var isEncoderStarted = false

    private(set) var microphone: LiveDevice?
    private(set) var hasLight = false
    private(set) var isLit = false

    private(set) var messages: [LiveChatMessage] = []
    var reply = ""
    private(set) var chatProblem: String?
    private(set) var isSending = false
    private var seen: Set<String> = []
    /// The first answer left out older messages, so how many there are is not known.
    private var missesMessages = false
    private var mostViewers = 0

    /// This page made the stream, so a picture that was never sent takes it away again.
    private var isOwn = false
    private var wasOnAir = false
    private var isClosed = false
    /// The draft the server has.
    private var sent: LiveDraft?
    private let studio: any LiveStudioServicing
    private let broadcast: any LiveBroadcastServicing
    private let onError: @MainActor (any Error) -> Void
    private let pause: @Sendable (Double) async throws -> Void
    private var following: Task<Void, Never>?

    init(
        channelID: String, source: Source, capture: LiveCapture?, services: StudioServices, hasChatFeature: Bool,
        accountID: String? = nil, onError: @escaping @MainActor (any Error) -> Void = { _ in },
        pause: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.channelID = channelID
        self.capture = capture
        self.source = capture == nil ? .encoder : source
        self.hasChatFeature = hasChatFeature
        self.onError = onError
        self.pause = pause
        tagSource = TagSource(channelID: channelID, accountID: accountID, services: services)
        studio = services.liveStudio
        broadcast = services.liveBroadcast
        broadcaster = capture?.makeBroadcaster(services.liveBroadcast)
    }

    // MARK: Where it is

    var stage: Stage {
        if state?.status == .ended || state?.status == .cancelled { return .ended }
        switch source {
        case .device:
            switch broadcaster?.state {
            case .live, .reconnecting, .interrupted, .ending, .failed(.endNotConfirmed): return .onAir
            case .ended: return .ended
            default: return .setup
            }
        case .encoder:
            if state?.status == .live { return .onAir }
            return ingest == nil ? .setup : .encoder
        }
    }

    /// Go live was pressed and nobody can watch yet.
    var isStarting: Bool { isBusy || (source == .device && broadcaster?.state == .preparing) }
    /// The camera and microphone are on, or are being turned on.
    var isCameraOn: Bool { broadcaster?.isCameraOpen == true }
    var isCameraStarting: Bool {
        guard isCameraOn else { return false }
        return switch broadcaster?.state {
        case .idle, .failed(.source): true
        default: false
        }
    }
    var isEnding: Bool { broadcaster?.state == .ending || (stage == .onAir && isBusy) }

    /// Leaving now would take the stream off air, or leave it running with nobody at it.
    var isOnAir: Bool { stage == .onAir }

    var connection: Connection {
        guard source == .device, let broadcaster else { return state?.isReceiving == false ? .reconnecting : .good }
        switch broadcaster.state {
        case .interrupted(let reason): return .paused(reason)
        case .reconnecting: return .reconnecting
        default: return broadcaster.health.level == .good ? .good : .weak
        }
    }

    /// The problem to show: the last request's, or the camera's and sender's own.
    var shownProblem: String? {
        if let problem { return problem }
        guard source == .device, case .failed(let failure) = broadcaster?.state else { return nil }
        return LiveProblem.key(failure)
    }

    /// The camera or the microphone was refused; only the system's settings can change that.
    var needsSettings: Bool {
        guard source == .device else { return false }
        return switch broadcaster?.state {
        case .failed(.source(.cameraDenied)), .failed(.source(.microphoneDenied)): true
        default: false
        }
    }

    var viewers: Int? { state?.viewers }
    var hasChat: Bool { hasChatFeature && (state?.hasChat ?? draft.allowsChat) }
    var canPost: Bool { state?.canPost == true }
    var isRecordingReady: Bool { state?.recordingURL != nil }

    /// Seconds on air, or the length once it is over.
    func elapsed(at now: Date) -> TimeInterval {
        if stage != .ended, let fixed = capture?.fixedElapsed { return fixed }
        if let started = state?.startedAt ?? stream?.startedAt, source == .encoder || stage == .ended {
            return max(0, (state?.endedAt ?? stream?.endedAt ?? now).timeIntervalSince(started))
        }
        return broadcaster?.elapsed(at: now) ?? 0
    }

    var peakViewers: Int { max(mostViewers, stream?.peakViewers ?? 0) }
    /// nil when it is not known: this page did not see the chat from its first message.
    var messageCount: Int? { hasChatFeature && draft.allowsChat && !missesMessages && !seen.isEmpty ? seen.count : nil }

    // MARK: Before

    /// Asks for the camera and microphone when needed, and shows the preview. Nothing is sent.
    func openCamera() async {
        guard source == .device, stage == .setup, let broadcaster else { return }
        await broadcaster.openCamera()
        await loadControls()
    }

    /// This device's camera stays off until it is asked for (`openCamera`).
    func use(_ source: Source) async {
        guard source != self.source, stage == .setup || stage == .encoder, !isStarting, !isEncoderStarted else { return }
        guard source == .encoder || capture != nil else { return }
        self.source = source
        problem = nil
        if source == .device {
            stopFollowing()
            ingest = nil
        } else {
            await broadcaster?.closeCamera()
            isLit = false
        }
    }

    func titleChanged() {
        if !LiveDraft.isBlank(draft.title) { isTitleMissing = false }
    }

    /// A stream from the list: one that waits takes its settings, one on air is watched over, one that ended is shown.
    func open(_ existing: StudioLiveStream) async {
        stream = existing
        draft = existing.draft
        tags.reset(tags: existing.tags)
        sent = existing.draft
        isOwn = false
        guard existing.status != .scheduled else {
            if source == .encoder { await prepareEncoder() }
            return
        }
        if existing.status == .live {
            await broadcaster?.closeCamera()
            source = .encoder
        }
        state = StudioLiveState(
            status: existing.status, isReceiving: true, startedAt: existing.startedAt, endedAt: existing.endedAt)
        await refresh()
        follow()
    }

    /// The server and key for another encoder. The server gives them to a stream, so the title is needed first.
    func prepareEncoder() async {
        await attempt {
            guard let id = try await self.save() else { return }
            self.ingest = try await self.studio.encoderIngest(streamID: id, channelID: self.channelID)
            if self.ingest == nil { self.state = StudioLiveState(status: .ended) }
        }
        if ingest != nil { follow() }
    }

    func goLive() async {
        guard !isStarting else { return }
        switch source {
        case .device:
            var id: String?
            await attempt { id = try await self.save() }
            guard let id, let broadcaster else { return }
            guard !isClosed else { return await discard() }
            if broadcaster.startedAt != nil { wasOnAir = true }
            await broadcaster.goLive(streamID: id, channelID: channelID)
            guard !isClosed else { return await broadcaster.closeCamera() }
            await loadControls()
            if case .failed(.refused(let error)) = broadcaster.state { onError(error) }
            if broadcaster.isSendingOrWaiting { follow() }
        case .encoder:
            await attempt {
                guard let id = try await self.save() else { return }
                // The server can answer with another place to send to.
                if let fresh = try await self.studio.startLiveStream(id: id, channelID: self.channelID) { self.ingest = fresh }
                self.isEncoderStarted = true
            }
            if isEncoderStarted {
                await refresh()
                follow()
            }
        }
    }

    /// Creates the stream, or sends what changed; nil without a title.
    private func save() async throws -> String? {
        guard !LiveDraft.isBlank(draft.title) else {
            isTitleMissing = true
            return nil
        }
        guard tags.commitToSave() else { return nil }
        draft.tags = tags.tags
        let draft = draft
        if let stream {
            if draft != sent {
                self.stream = try await studio.updateLiveStream(
                    id: stream.id, draft, withChat: hasChatFeature, channelID: channelID)
            }
        } else {
            stream = try await studio.createLiveStream(draft, withChat: hasChatFeature, channelID: channelID)
            isOwn = true
        }
        sent = draft
        return stream?.id
    }

    private func attempt(_ work: () async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        problem = nil
        defer { isBusy = false }
        do {
            try await work()
        } catch is CancellationError {
            return
        } catch {
            problem = LiveProblem.key(error)
            onError(error)
        }
    }

    // MARK: On air

    func setMuted(_ muted: Bool) { broadcaster?.setMuted(muted) }

    func switchCamera() async {
        await broadcaster?.switchCamera()
        await loadControls()
    }

    func select(camera: LiveDevice) async {
        await broadcaster?.select(camera: camera)
        await loadControls()
    }

    func select(microphone: LiveDevice) async {
        await broadcaster?.select(microphone: microphone)
        await loadControls()
    }

    func toggleLight() async { isLit = await capture?.controls.setLight(!isLit) ?? false }

    /// The microphone, and the light: another camera may have none, and changing cameras switches it off.
    private func loadControls() async {
        guard let controls = capture?.controls else { return }
        microphone = await controls.currentMicrophone()
        hasLight = await controls.hasLight()
        if !hasLight { isLit = false }
    }

    func end() async {
        if source == .device, let broadcaster {
            await broadcaster.end()
            isLit = false
            guard stage == .ended else { return }
            await broadcaster.closeCamera()
            await refresh()
            follow()
        } else if let stream {
            await attempt { try await self.broadcast.endLiveStream(streamID: stream.id, channelID: self.channelID) }
            guard problem == nil else {
                problem = "studio.live.error.end"
                return
            }
            state = StudioLiveState(status: .ended, startedAt: state?.startedAt, endedAt: Date())
            await refresh()
            follow()
        }
    }

    /// The page closes. The camera stops; a stream made for it that never went on air is taken away again, and one whose
    /// sending failed is ended, so that nothing waits on the channel for a picture that will not come.
    func close() async {
        isClosed = true
        stopFollowing()
        guard source == .device, let broadcaster else { return }
        if broadcaster.startedAt != nil { wasOnAir = true }
        let wasStarting = broadcaster.state == .preparing
        if wasStarting { await broadcaster.end() }
        isLit = false
        await broadcaster.closeCamera()
        // Ended before its first picture: there is nothing to keep of it.
        let isUnseen = wasStarting && broadcaster.startedAt == nil
        // A stream still being made is taken away when its answer comes.
        if stage == .setup || isUnseen, !isBusy { await discard() }
    }

    /// The camera goes off while its page is out of sight. On air it stays on.
    func closeCamera() async {
        guard !isOnAir else { return }
        isLit = false
        await broadcaster?.closeCamera()
    }

    private func discard() async {
        guard let stream else { return }
        self.stream = nil
        do {
            if wasOnAir {
                try await broadcast.endLiveStream(streamID: stream.id, channelID: channelID)
            } else if isOwn {
                try await studio.deleteLiveStream(id: stream.id, channelID: channelID)
            }
        } catch {
            AUNLog.studio.error("Live: the unused stream was not closed: \(LiveProblem.key(error), privacy: .public)")
        }
    }

    // MARK: Following the server

    private func follow() {
        guard following == nil else { return }
        following = Task { [weak self, pause] in
            while !Task.isCancelled {
                guard let wait = self?.nextWait else { return }
                do { try await pause(wait) } catch { return }
                await self?.refresh()
            }
        }
    }

    private func stopFollowing() {
        following?.cancel()
        following = nil
    }

    /// Seconds to the next read; nil when there is nothing more to learn.
    private var nextWait: Double? {
        if stage == .ended { return isRecordingReady ? nil : Self.recordingPollSeconds }
        return max(2, state?.pollAfter ?? Self.pollSeconds)
    }

    /// Reads how the stream is doing. A read that fails changes nothing: the next one is seconds away.
    func refresh() async {
        guard let id = stream?.id else { return }
        do {
            let fresh = try await studio.liveState(streamID: id, channelID: channelID)
            // The camera's own sender knows first when its stream is over.
            if source == .device, stage != .ended, fresh.status == .ended { return }
            // The end was asked for here; an answer from just before it does not put the stream back on air.
            if stage == .ended, fresh.status != .ended, fresh.status != .cancelled { return }
            state = fresh
            mostViewers = max(mostViewers, fresh.viewers ?? 0)
        } catch {
            AUNLog.studio.info("Live: the state was not read")
        }
        if stage == .ended {
            if let list = try? await studio.liveStreams(channelID: channelID), let now = list.first(where: { $0.id == id }) {
                stream = now
            }
        } else if stage == .onAir, hasChat {
            await readChat(id)
        }
    }

    private func readChat(_ id: String) async {
        guard let page = try? await studio.liveChat(streamID: id, channelID: channelID) else { return }
        if seen.isEmpty { missesMessages = page.hasOlder }
        // Between two reads more can arrive than one answer holds.
        if page.hasOlder, !seen.isEmpty, !page.messages.contains(where: { seen.contains($0.id) }) { missesMessages = true }
        seen.formUnion(page.messages.map(\.id))
        messages = Array(page.messages.suffix(Self.keptMessages))
    }

    func sendReply() async {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isSending, let id = stream?.id else { return }
        isSending = true
        chatProblem = nil
        defer { isSending = false }
        do {
            let message = try await studio.sendLiveChat(text, streamID: id, channelID: channelID)
            reply = ""
            if seen.insert(message.id).inserted { messages.append(message) }
        } catch {
            chatProblem = LiveProblem.chat(error)
        }
    }
}

extension LiveDraft {
    static func isBlank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

extension LiveBroadcaster {
    /// The stream was started and is not over.
    var isSendingOrWaiting: Bool {
        switch state {
        case .preparing, .live, .reconnecting, .interrupted, .ending: true
        default: false
        }
    }
}

extension LiveStudioModel: Identifiable {}
