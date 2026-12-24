import AUNCoreBridge
import Foundation
import Observation

/// How the stream is doing, for the page that shows it.
public struct LiveHealth: Equatable, Sendable {
    public enum Level: Equatable, Sendable { case good, reduced, poor }

    /// Bits per second the encoder aims for.
    public var bitrate = LiveFormat.maxBitrate
    /// Bits per second the last segment was sent with; 0 before the first.
    public var uplink = 0
    /// Seconds of video waiting in memory.
    public var queuedSeconds = 0.0
    /// Two-second segments viewers will never get, because the connection was away for too long.
    public var droppedSegments = 0
    public var droppedFrames = 0

    public var level: Level {
        if queuedSeconds >= LiveSegmentQueue.limit / 3 { return .poor }
        return bitrate < LiveFormat.maxBitrate ? .reduced : .good
    }
}

/// Goes live from this device (18.7, 19.7): the camera, the encoder and the sender together, and the state a page shows.
///
/// `openCamera` first, for the preview; then `goLive`, and `end` when the creator ends it. The app leaving the screen or
/// a call never ends the stream: it waits as `interrupted` and goes on by itself.
@MainActor @Observable
public final class LiveBroadcaster {
    public enum State: Equatable, Sendable {
        case idle
        /// The camera is open and nothing is sent.
        case previewing
        /// Settings, encoder and first segment.
        case preparing
        case live
        /// The server or the network does not answer; video waits in memory.
        case reconnecting
        case interrupted(LiveInterruption)
        /// The last segments are being sent.
        case ending
        /// `byCreator` is false when the stream was ended somewhere else.
        case ended(byCreator: Bool)
        case failed(LiveFailure)
    }

    /// Seconds the last segments get to leave the device after End stream.
    static let drainSeconds = 15.0
    /// Seconds the camera gets to stop. macOS can hold it for good, and no page waits for that.
    static let stopSeconds = 5.0
    private static let endAttempts = 4

    public private(set) var state = State.idle
    public private(set) var health = LiveHealth()
    public private(set) var isMuted = false
    /// When people could first watch.
    public private(set) var startedAt: Date?
    public private(set) var endedAt: Date?
    public private(set) var cameras: [LiveDevice] = []
    public private(set) var microphones: [LiveDevice] = []
    public private(set) var camera: LiveDevice?

    public var canSwitchCamera: Bool { cameras.count > 1 }

    private struct Session {
        var streamID: String
        var channelID: String?
        var encoder: any LiveEncoding
        var sender: LiveSender
        var outputs: AsyncStream<LiveEncoderOutput>.Continuation
        var tasks: [Task<Void, Never>]
        var sending: Task<LiveSender.Outcome, Never>
    }

    typealias MakeEncoder = @Sendable (LiveFormat, @escaping @Sendable (LiveEncoderOutput) -> Void) -> any LiveEncoding

    private let source: any LiveFrameSource
    private let service: any LiveBroadcastServicing
    private let edge: any LiveEdgeSending
    private let numbers: any LiveNumberStoring
    private let report: @Sendable (LiveRequestFailure) -> Void
    private let makeEncoder: MakeEncoder
    private let pause: @Sendable (Double) async throws -> Void

    private let router = LiveMediaRouter()
    private var session: Session?
    private var isStarting = false
    private(set) var isCameraOpen = false
    private var interruption: LiveInterruption?
    private var sender = LiveSenderStatus()
    private var sourceTask: Task<Void, Never>?
    /// The camera's last stop, while it has not finished.
    private var stopping: Task<Void, Never>?
    /// The stream whose end the server has not confirmed.
    private var unconfirmed: (streamID: String, channelID: String?)?

    /// `report` gets every failed request to the live server, with the stream key already removed.
    public convenience init(
        source: any LiveFrameSource, service: any LiveBroadcastServicing,
        report: (@Sendable (LiveRequestFailure) -> Void)? = nil
    ) {
        self.init(
            source: source, service: service, edge: LiveEdgeClient(), numbers: DefaultsLiveNumbers(),
            report: report ?? LiveRequestFailure.log)
    }

    init(
        source: any LiveFrameSource, service: any LiveBroadcastServicing, edge: any LiveEdgeSending,
        numbers: any LiveNumberStoring, report: @escaping @Sendable (LiveRequestFailure) -> Void = LiveRequestFailure.log,
        pause: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        makeEncoder: @escaping MakeEncoder = { LiveEncoder(format: $0, output: $1) }
    ) {
        self.source = source
        self.service = service
        self.edge = edge
        self.numbers = numbers
        self.report = report
        self.pause = pause
        self.makeEncoder = makeEncoder
    }

    /// Seconds on air, interruptions included; 0 before the first segment. It stops at the end.
    public func elapsed(at now: Date = Date()) -> TimeInterval {
        startedAt.map { max(0, (endedAt ?? now).timeIntervalSince($0)) } ?? 0
    }

    // MARK: Camera

    /// Asks for access when needed and starts the preview.
    public func openCamera() async {
        guard !isCameraOpen else { return }
        isCameraOpen = true
        if let stopping, await !Self.finishes(stopping, within: Self.stopSeconds, pause) {
            // Starting would wait behind it. The next try looks again.
            isCameraOpen = false
            state = .failed(.source(.system(0)))
            return
        }
        // The page closed while the camera was still stopping.
        guard isCameraOpen else { return }
        let (states, continuation) = AsyncStream<LiveSourceEvent>.makeStream()
        let router = router
        sourceTask = Task { [weak self] in
            for await event in states { self?.handle(event) }
        }
        do {
            try await source.start { event in
                // Frames go straight to the encoder; only changes of state come to the main actor.
                switch event {
                case .video(let sample): router.encoder?.append(video: sample)
                case .audio(let sample): router.encoder?.append(audio: sample)
                default: continuation.yield(event)
                }
            }
            guard isCameraOpen else {
                // The page closed while access was being asked for: the camera does not stay on behind it.
                await stopSource()
                return
            }
            await loadDevices()
            switch state {
            case .idle, .failed(.source): state = .previewing
            default: break
            }
        } catch {
            isCameraOpen = false
            sourceTask?.cancel()
            state = .failed(.source(error as? LiveSourceFailure ?? .system((error as NSError).code)))
        }
    }

    /// Stops the camera. Does nothing on air: `end` first.
    public func closeCamera() async {
        guard session == nil, !isStarting, isCameraOpen else { return }
        isCameraOpen = false
        sourceTask?.cancel()
        interruption = nil
        await stopSource()
        if state == .previewing { state = .idle }
    }

    /// Stops the camera, and waits for it for `stopSeconds` at most.
    private func stopSource() async {
        let stop = Task { [source] in await source.stop() }
        stopping = stop
        if await Self.finishes(stop, within: Self.stopSeconds, pause) {
            if stopping == stop { stopping = nil }
        } else {
            AUNLog.studio.error("Live: the camera did not stop in time")
        }
    }

    /// Whether `work` ends in time. It is left running when it does not: the system's own calls cannot be cancelled.
    private static func finishes(
        _ work: Task<Void, Never>, within seconds: Double, _ pause: @escaping @Sendable (Double) async throws -> Void
    ) async -> Bool {
        let (answers, answer) = AsyncStream<Bool>.makeStream()
        Task {
            await work.value
            answer.yield(true)
        }
        let limit = Task {
            try await pause(seconds)
            answer.yield(false)
        }
        defer { limit.cancel() }
        // A task of its own: a page that goes away cancels its tasks, and the camera still gets its time.
        return await Task {
            for await isFinished in answers { return isFinished }
            return false
        }.value
    }

    public func setMuted(_ muted: Bool) {
        isMuted = muted
        session?.encoder.setMuted(muted)
    }

    /// The next camera, front to back on a phone. A failure leaves the one in use.
    public func switchCamera() async {
        guard canSwitchCamera else { return }
        let index = cameras.firstIndex { $0.id == camera?.id } ?? -1
        await select(camera: cameras[(index + 1) % cameras.count])
    }

    public func select(camera device: LiveDevice) async {
        do {
            try await source.select(camera: device.id)
        } catch {
            AUNLog.studio.error("Live: the camera was not switched: \((error as NSError).code)")
        }
        await loadDevices()
    }

    public func select(microphone device: LiveDevice) async {
        do {
            try await source.select(microphone: device.id)
        } catch {
            AUNLog.studio.error("Live: the microphone was not switched: \((error as NSError).code)")
        }
    }

    private func loadDevices() async {
        cameras = await source.cameras()
        microphones = await source.microphones()
        camera = await source.currentCamera()
    }

    private func handle(_ event: LiveSourceEvent) {
        switch event {
        case .interrupted(let reason):
            interruption = reason
            session?.encoder.interrupt()
        case .resumed: interruption = nil
        case .failed(let failure):
            fail(.source(failure))
            // Opening it again starts over.
            isCameraOpen = false
            interruption = nil
            sourceTask?.cancel()
            Task { await stopSource() }
            return
        case .video, .audio: return
        }
        updateState()
    }

    // MARK: On air

    /// Sends the camera to the stream. Opens the camera first when it is not open.
    public func goLive(streamID: String, channelID: String? = nil) async {
        guard session == nil, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        if !isCameraOpen {
            await openCamera()
            guard isCameraOpen else { return }
        }
        state = .preparing
        (startedAt, endedAt, unconfirmed) = (nil, nil, nil)
        (health, sender) = (LiveHealth(), LiveSenderStatus())
        do {
            let settings = try await service.liveIngest(streamID: streamID, channelID: channelID)
            // The camera may have failed, or the creator gone back, while the settings were on their way.
            guard state == .preparing else { return }
            guard let ingest = settings else {
                state = .ended(byCreator: false)
                return
            }
            guard ingest.folder != nil else {
                state = .failed(.notFromThisDevice)
                return
            }
            await begin(ingest, streamID: streamID, channelID: channelID)
        } catch {
            guard state == .preparing else { return }
            state = .failed(.refused(error as? CoreError ?? .offline))
        }
    }

    private func begin(_ ingest: LiveIngest, streamID: String, channelID: String?) async {
        let format = LiveFormat(isUpright: await source.lockOrientation())
        guard state == .preparing else { return }
        let (statuses, status) = AsyncStream<LiveSenderStatus>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let service = service
        var dependencies = LiveSender.Dependencies(
            edge: edge, refresh: { try await service.liveIngest(streamID: streamID, channelID: channelID) },
            numbers: numbers)
        dependencies.pause = pause
        dependencies.report = report
        dependencies.status = { status.yield($0) }
        guard let sender = LiveSender(ingest: ingest, format: format, dependencies: dependencies) else {
            state = .failed(.notFromThisDevice)
            return
        }
        // A stream, not a task for each: segments must reach the sender in order.
        let (outputs, output) = AsyncStream<LiveEncoderOutput>.makeStream()
        let encoder = makeEncoder(format) { output.yield($0) }
        encoder.setMuted(isMuted)
        let sending = Task { await sender.run() }
        let feed = Task { [weak self] in
            for await item in outputs {
                switch item {
                case .initialization(let run, let data): await sender.add(initialization: data, run: run)
                case .segment(let run, let data, let duration, let date, let bitrate):
                    await sender.add(data, run: run, duration: duration, date: date, bitrate: bitrate)
                case .failed: self?.fail(.encoder)
                }
            }
            await sender.finish()
        }
        let watch = Task { [weak self] in
            for await value in statuses { self?.update(value) }
        }
        let outcome = Task { [weak self] in
            let result = await sending.value
            self?.sendingStopped(result)
        }
        session = Session(
            streamID: streamID, channelID: channelID, encoder: encoder, sender: sender, outputs: output,
            tasks: [feed, watch, outcome], sending: sending)
        router.encoder = encoder
        updateState()
    }

    private func update(_ status: LiveSenderStatus) {
        guard let session else { return }
        if status.bitrate != sender.bitrate { session.encoder.setBitrate(status.bitrate) }
        sender = status
        health = LiveHealth(
            bitrate: status.bitrate, uplink: status.uplink, queuedSeconds: status.queuedSeconds,
            droppedSegments: status.droppedSegments, droppedFrames: session.encoder.droppedFrames)
        if status.isOnAir, startedAt == nil { startedAt = Date() }
        updateState()
    }

    private func updateState() {
        guard session != nil, state != .ending else { return }
        if let interruption {
            state = .interrupted(interruption)
        } else if sender.isReconnecting {
            state = .reconnecting
        } else {
            state = sender.isOnAir ? .live : .preparing
        }
    }

    /// The sender returned without being asked to finish, or after `end`, which reads the outcome itself.
    private func sendingStopped(_ outcome: LiveSender.Outcome) {
        guard session != nil, state != .ending else { return }
        switch outcome {
        case .endedElsewhere: stop(.ended(byCreator: false))
        case .failed(let failure): stop(.failed(failure))
        case .finished, .cancelled: break
        }
    }

    private func fail(_ failure: LiveFailure) {
        guard state != .ending else { return }
        if session == nil { state = .failed(failure) } else { stop(.failed(failure)) }
    }

    /// Off air at once; what waits in memory is not sent. The camera stays open.
    private func stop(_ final: State) {
        guard let session else { return }
        self.session = nil
        router.encoder = nil
        session.sending.cancel()
        session.outputs.finish()
        session.tasks.forEach { $0.cancel() }
        let encoder = session.encoder
        Task { await encoder.finish() }
        endedAt = Date()
        state = final
    }

    /// Ends the stream: sends what is left, for at most 15 s, then tells the server. When the server does not confirm,
    /// the state is `failed(.endNotConfirmed)`, and calling this again tries that part again.
    public func end() async {
        if let unconfirmed {
            await confirmEnd(unconfirmed.streamID, unconfirmed.channelID)
            return
        }
        if session == nil, isStarting, state == .preparing {
            // Nothing was sent yet.
            state = isCameraOpen ? .previewing : .idle
            return
        }
        guard let session, state != .ending else { return }
        state = .ending
        router.encoder = nil
        await session.encoder.finish()
        session.outputs.finish()
        let pause = pause
        let deadline = Task {
            try await pause(Self.drainSeconds)
            session.sending.cancel()
        }
        let outcome = await session.sending.value
        deadline.cancel()
        self.session = nil
        session.tasks.forEach { $0.cancel() }
        endedAt = Date()
        if outcome == .endedElsewhere {
            state = .ended(byCreator: false)
        } else {
            await confirmEnd(session.streamID, session.channelID)
        }
    }

    private func confirmEnd(_ streamID: String, _ channelID: String?) async {
        state = .ending
        unconfirmed = nil
        for attempt in 1...Self.endAttempts {
            do {
                try await service.endLiveStream(streamID: streamID, channelID: channelID)
                state = .ended(byCreator: true)
                return
            } catch let error as CoreError where !LiveSender.isTransient(error) {
                break
            } catch {
                if attempt < Self.endAttempts { try? await pause(Double(1 << attempt)) }
            }
        }
        unconfirmed = (streamID, channelID)
        state = .failed(.endNotConfirmed)
    }
}

/// Where the camera's frames go: the encoder on air, nowhere in the preview. Read on the capture threads.
private final class LiveMediaRouter: @unchecked Sendable {
    private let lock = NSLock()
    private var current: (any LiveEncoding)?
    var encoder: (any LiveEncoding)? {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }
}
