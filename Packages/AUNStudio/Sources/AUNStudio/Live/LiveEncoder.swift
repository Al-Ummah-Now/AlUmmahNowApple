import AUNCoreBridge
import AVFoundation

enum LiveEncoderOutput: Sendable {
    /// An encoder start's initialization file; it comes before the segments of its run.
    case initialization(run: Int, Data)
    case segment(run: Int, Data, duration: Double, date: Date, bitrate: Int)
    /// The encoder failed several times without a segment in between.
    case failed
}

/// Turns captured frames into HLS segments.
protocol LiveEncoding: AnyObject, Sendable {
    func append(video sample: LiveSample)
    func append(audio sample: LiveSample)
    func setBitrate(_ bitrate: Int)
    func setMuted(_ muted: Bool)
    /// Closes the segment being made. The next frame starts the encoder again.
    func interrupt()
    /// Closes the last segment; nothing comes out after this returns.
    func finish() async
    /// Frames the encoder could not keep up with.
    var droppedFrames: Int { get }
}

/// The hardware encoder. One `LiveEncoderRun` at a time makes segments; an interruption, a hole in the frames or an
/// error ends it, and the next frame starts another one.
final class LiveEncoder: LiveEncoding, @unchecked Sendable {
    /// A longer hole than this between two frames (camera switched, device asleep) starts the encoder again: stretching
    /// the segment over it would take it past the playlist's target duration.
    static let longestGap = 0.4
    private static let maxFailures = 5

    /// Everything below is used on this queue only.
    private let queue = DispatchQueue(label: "aun.live.encoder", qos: .userInitiated)
    private let format: LiveFormat
    private let output: @Sendable (LiveEncoderOutput) -> Void
    private var bitrate = LiveFormat.maxBitrate
    private var isMuted = false
    private var run: LiveEncoderRun?
    private var runCount = 0
    /// A run is writing its last segment; frames wait for no one, so they are left out until it is done.
    private var isClosing = false
    private var isFinished = false
    private var failures = 0
    /// After a failure: a while later each time, since the system may need a moment to give the encoder back.
    private var retryAt = ContinuousClock.now
    private var lastFrame: CMTime?
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private let lock = NSLock()
    private var dropped = 0
    private var framesWaiting = 0

    init(format: LiveFormat, output: @escaping @Sendable (LiveEncoderOutput) -> Void) {
        self.format = format
        self.output = output
    }

    var droppedFrames: Int { lock.withLock { dropped } }

    /// Every frame so far is with the hardware and no run is closing. A synthetic camera waits for this; a real one
    /// cannot wait.
    var isReady: Bool { queue.sync { !isClosing } }

    func append(video sample: LiveSample) {
        // A capture device has few buffers: when the queue is behind, a frame is left out instead of kept.
        let accepted = lock.withLock {
            guard framesWaiting < 6 else {
                dropped += 1
                return false
            }
            framesWaiting += 1
            return true
        }
        guard accepted else { return }
        queue.async { [self] in
            encode(sample.buffer)
            lock.withLock { framesWaiting -= 1 }
        }
    }

    func append(audio sample: LiveSample) {
        queue.async { [self] in
            if !isClosing { run?.append(audio: sample.buffer, muted: isMuted) }
        }
    }

    func setBitrate(_ bitrate: Int) {
        queue.async { [self] in
            guard bitrate != self.bitrate else { return }
            self.bitrate = bitrate
            run?.setBitrate(bitrate)
        }
    }

    func setMuted(_ muted: Bool) { queue.async { [self] in isMuted = muted } }

    func interrupt() { queue.async { [self] in close() } }

    func finish() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                isFinished = true
                close()
                if isClosing { waiters.append(continuation) } else { continuation.resume() }
            }
        }
    }

    private func encode(_ sample: CMSampleBuffer) {
        guard !isFinished, !isClosing, sample.imageBuffer != nil, ContinuousClock.now >= retryAt else { return }
        let time = sample.presentationTimeStamp
        if let lastFrame {
            let gap = (time - lastFrame).seconds
            // A camera faster than 30 fps: every other frame.
            if gap >= 0, gap < 0.7 / Double(LiveFormat.framesPerSecond) { return }
            if run != nil, gap > Self.longestGap || gap < 0 {
                self.lastFrame = nil
                close()
                return
            }
        }
        lastFrame = time
        if run == nil {
            let number = runCount
            runCount += 1
            run = LiveEncoderRun(format: format, bitrate: bitrate, queue: queue) { [weak self] event in
                self?.handle(event, run: number)
            }
        }
        run?.append(video: sample)
    }

    private func handle(_ event: LiveEncoderRun.Event, run number: Int) {
        switch event {
        case .initialization(let data): output(.initialization(run: number, data))
        case .segment(let data, let duration, let date, let bitrate):
            failures = 0
            output(.segment(run: number, data, duration: duration, date: date, bitrate: bitrate))
        case .droppedFrame: lock.withLock { dropped += 1 }
        case .failed(let reason):
            guard !isClosing else { return }
            AUNLog.studio.error("Live: the encoder stopped: \(reason, privacy: .public)")
            failures += 1
            retryAt = .now + .milliseconds(500 * failures)
            if failures > Self.maxFailures {
                run = nil
                isFinished = true
                output(.failed)
            } else {
                close()
            }
        }
    }

    private func close() {
        guard let run, !isClosing else { return }
        isClosing = true
        lastFrame = nil
        run.finish { [self] in
            self.run = nil
            isClosing = false
            for waiter in waiters { waiter.resume() }
            waiters = []
        }
    }
}
