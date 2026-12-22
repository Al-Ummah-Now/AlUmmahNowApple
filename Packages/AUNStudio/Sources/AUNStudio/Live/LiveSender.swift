import AUNCoreBridge
import Foundation

/// Why a stream from this device stopped, or could not start.
public enum LiveFailure: Error, Equatable, Sendable {
    /// The server's settings are for another encoder: one is on air already, or the server takes no streams from apps.
    /// OBS still works.
    case notFromThisDevice
    /// The server refused the stream key, also after the settings were read again.
    case keyRefused
    /// The API refused (not in the tier, terms, removed): `StudioFailure` has the text.
    case refused(CoreError)
    /// The live server refused a file for good.
    case rejected(status: Int)
    case source(LiveSourceFailure)
    /// The device's encoder failed again and again.
    case encoder
    /// Sending stopped, but the server has not confirmed the end. `end()` tries again.
    case endNotConfirmed
}

/// What the sender knows, after every change.
struct LiveSenderStatus: Equatable, Sendable {
    /// The first playlist is stored: people can watch.
    var isOnAir = false
    var isReconnecting = false
    var queuedSeconds = 0.0
    var droppedSegments = 0
    var bitrate = LiveFormat.maxBitrate
    /// Bits per second the last segment was sent with.
    var uplink = 0
}

/// Sends the encoder's output to the live edge, in the order the contract asks for: `master.m3u8`, the initialization
/// file, a segment, and only then the playlist that lists it. One request at a time.
actor LiveSender {
    enum Outcome: Equatable, Sendable {
        /// Everything was sent after `finish`.
        case finished
        case endedElsewhere
        case failed(LiveFailure)
        case cancelled
    }

    struct Dependencies: Sendable {
        var edge: any LiveEdgeSending
        /// Reads the ingest settings again; nil when the stream is over.
        var refresh: @Sendable () async throws -> LiveIngest?
        var numbers: any LiveNumberStoring
        var now: @Sendable () -> Date = { Date() }
        /// A clock for durations that never jumps.
        var uptime: @Sendable () -> Double = {
            let start = ContinuousClock.now
            return { (ContinuousClock.now - start) / .seconds(1) }
        }()
        var pause: @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
        var report: @Sendable (LiveRequestFailure) -> Void = LiveRequestFailure.log
        var status: @Sendable (LiveSenderStatus) -> Void = { _ in }
    }

    private enum Step {
        case main
        case initialization(run: Int, number: Int, Data)
        case segment(LiveSegment, initName: String)
        case playlist
    }

    private enum Answer {
        case stored(seconds: Double)
        case ended
        case refused
        case rejected(Int)
        case unavailable
        case cancelled
    }

    private let format: LiveFormat
    private let dependencies: Dependencies
    private var ingest: LiveIngest
    private var folder: URL

    private var queue = LiveSegmentQueue()
    private var segmentNumbers = LiveSegmentNumbers()
    private var bitrate = LiveBitrate()
    private var playlist: LivePlaylist
    private var stored: LiveNumbers?
    /// Initialization data by encoder start, and the names of those the server has.
    private var initializations: [Int: Data] = [:]
    private var initNames: [Int: String] = [:]
    private var needsMain = true
    private var needsPlaylist = false
    /// The settings were read again and nothing has been stored since.
    private var hasRefreshed = false
    private var failures = 0
    private var isFinishing = false
    private(set) var status = LiveSenderStatus()

    private let wake: AsyncStream<Void>
    private let wakeUp: AsyncStream<Void>.Continuation

    init?(ingest: LiveIngest, format: LiveFormat, dependencies: Dependencies) {
        guard let folder = ingest.folder else { return nil }
        self.ingest = ingest
        self.folder = folder
        self.format = format
        self.dependencies = dependencies
        stored = dependencies.numbers.numbers(session: Self.session(ingest))
        playlist = LivePlaylist(continues: stored != nil)
        (wake, wakeUp) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    /// The session's id, the last part of the address; not secret.
    private static func session(_ ingest: LiveIngest) -> String { URL(string: ingest.url)?.lastPathComponent ?? "" }

    // MARK: Input

    func add(initialization: Data, run: Int) {
        initializations[run] = initialization
    }

    func add(_ data: Data, run: Int, duration: Double, date: Date, bitrate: Int) {
        let number = segmentNumbers.next(run: run, now: dependencies.now(), stored: stored?.segment)
        queue.append(
            LiveSegment(number: number, run: run, data: data, duration: duration, date: date, bitrate: bitrate))
        publish()
        wakeUp.yield()
    }

    /// No more segments come: `run` returns once the queue is empty.
    func finish() {
        isFinishing = true
        wakeUp.yield()
    }

    // MARK: Sending

    func run() async -> Outcome {
        var signals = wake.makeAsyncIterator()
        while !Task.isCancelled {
            guard let step = nextStep() else {
                if isFinishing { return .finished }
                _ = await signals.next()
                continue
            }
            if case .initialization(_, let number, let data) = step, number > LiveFiles.maxInitNumber || data.isEmpty {
                return .failed(.encoder)
            }
            switch await send(step) {
            case .stored(let seconds): completed(step, seconds: seconds)
            case .ended: return .endedElsewhere
            case .rejected(let status): return .failed(.rejected(status: status))
            case .cancelled: return .cancelled
            case .unavailable: await waitToRetry()
            case .refused: if let outcome = await readSettingsAgain() { return outcome }
            }
        }
        return .cancelled
    }

    private func nextStep() -> Step? {
        if needsMain, needsPlaylist || queue.first != nil { return .main }
        if needsPlaylist { return .playlist }
        guard let segment = queue.first else { return nil }
        if let name = initNames[segment.run] { return .segment(segment, initName: name) }
        let number = (stored?.initialization ?? -1) + 1
        return .initialization(run: segment.run, number: number, initializations[segment.run] ?? Data())
    }

    private func send(_ step: Step) async -> Answer {
        let path: String
        let data: Data
        switch step {
        case .main: (path, data) = (LiveFiles.main, Data(format.mainPlaylist.utf8))
        case .playlist: (path, data) = ("\(LiveFormat.rendition)/\(LiveFiles.playlist)", Data(playlist.text.utf8))
        case .initialization(_, let number, let bytes):
            (path, data) = ("\(LiveFormat.rendition)/\(LiveFiles.initialization(number))", bytes)
        case .segment(let segment, _):
            (path, data) = ("\(LiveFormat.rendition)/\(LiveFiles.segment(segment.number))", segment.data)
            queue.isSending = true
        }
        defer { queue.isSending = false }
        let url = folder.appending(path: path)
        let key = ingest.streamKey
        let start = dependencies.uptime()
        do {
            let type = path.hasSuffix(".m3u8") ? "application/vnd.apple.mpegurl" : "video/mp4"
            let (status, body) = try await dependencies.edge.put(data, to: url, contentType: type)
            let seconds = dependencies.uptime() - start
            if status == 201 { return .stored(seconds: seconds) }
            if status == 410 { return .ended }
            dependencies.report(
                LiveRequestFailure(url: url, status: status, response: String(bytes: body, encoding: .utf8) ?? "", key: key))
            switch status {
            case 403, 404: return .refused
            // 408 and 429 ask to come back later. Another 2xx or a 3xx is not the edge but a Wi-Fi sign-in page.
            case 408, 429, 200..<400, 500...: return .unavailable
            default: return .rejected(status)
            }
        } catch let error as LiveNoAnswer {
            dependencies.report(
                LiveRequestFailure(url: url, status: nil, response: "no answer (\(error.code))", key: key))
            // Too slow to finish is the strongest sign that the bitrate is too high.
            let took = dependencies.uptime() - start
            if case .segment(let segment, _) = step, took > segment.duration { adjustBitrate(segment, took: took) }
            return .unavailable
        } catch {
            return .cancelled
        }
    }

    private func completed(_ step: Step, seconds: Double) {
        failures = 0
        switch step {
        case .main: needsMain = false
        case .initialization(let run, let number, _):
            initNames[run] = LiveFiles.initialization(number)
            save(LiveNumbers(segment: stored?.segment ?? 0, initialization: number))
        case .segment(let segment, let initName):
            queue.removeFirst()
            hasRefreshed = false
            playlist.add(number: segment.number, duration: segment.duration, date: segment.date, initName: initName)
            needsPlaylist = true
            save(LiveNumbers(segment: segment.number, initialization: stored?.initialization ?? 0))
            // Earlier encoder starts are not needed again: their segments are sent or dropped.
            initializations = initializations.filter { $0.key >= segment.run }
            status.uplink = Int(Double(segment.data.count) * 8 / max(seconds, 0.001))
            adjustBitrate(segment, took: seconds)
        case .playlist:
            needsPlaylist = false
            status.isOnAir = true
            status.isReconnecting = false
        }
        publish()
    }

    private func save(_ numbers: LiveNumbers) {
        stored = numbers
        dependencies.numbers.save(numbers, session: Self.session(ingest))
    }

    private func adjustBitrate(_ segment: LiveSegment, took: Double) {
        bitrate.sent(segment, took: took, waiting: queue.seconds)
        status.bitrate = bitrate.current
    }

    /// 1, 2, 4, then every 5 s. `master.m3u8` goes first again: small, so it also finds out cheaply that the server is
    /// back.
    private func waitToRetry() async {
        status.isReconnecting = true
        needsMain = true
        publish()
        failures += 1
        try? await dependencies.pause(min(5, Double(1 << min(failures - 1, 3))))
    }

    /// 403 or 404: the key may have been replaced. Once, until a segment is stored again.
    private func readSettingsAgain() async -> Outcome? {
        if hasRefreshed { return .failed(.keyRefused) }
        do {
            guard let fresh = try await dependencies.refresh() else { return .endedElsewhere }
            guard let folder = fresh.folder else { return .failed(.notFromThisDevice) }
            if Self.session(fresh) != Self.session(ingest) {
                // Another session starts empty: every file goes there again.
                stored = dependencies.numbers.numbers(session: Self.session(fresh))
                playlist = LivePlaylist(continues: stored != nil)
                initNames = [:]
                needsPlaylist = false
            }
            ingest = fresh
            self.folder = folder
            needsMain = true
            hasRefreshed = true
        } catch is CancellationError {
            return .cancelled
        } catch let error as CoreError where !Self.isTransient(error) {
            return .failed(.refused(error))
        } catch {
            await waitToRetry()
        }
        return nil
    }

    static func isTransient(_ error: CoreError) -> Bool { RenditionUploader.isTransient(error) }

    private func publish() {
        status.queuedSeconds = queue.seconds
        status.droppedSegments = queue.dropped
        dependencies.status(status)
    }
}
