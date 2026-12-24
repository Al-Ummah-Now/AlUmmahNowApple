import AUNCoreBridge
import AVFoundation
import Foundation

@testable import AUNStudio

final class LiveBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
    @discardableResult
    func change<T>(_ body: (inout Value) -> T) -> T { lock.withLock { body(&stored) } }
}

/// A clock that only moves when a test, a pause or a slow request moves it.
final class LiveTestClock: Sendable {
    let seconds = LiveBox(0.0)
    let pauses = LiveBox<[Double]>([])
    func pause(_ length: Double) async throws {
        try Task.checkCancellation()
        pauses.change { $0.append(length) }
        seconds.change { $0 += length }
        await Task.yield()
    }
}

/// The live edge's rules (AlUmmahNow `apps/api-videos/src/lib/live/edge.ts`): names, playlists that list only what is
/// stored, the key, and the answers a test asks for.
final class FakeEdge: LiveEdgeSending, @unchecked Sendable {
    enum Reply: Sendable {
        case status(Int, String = "")
        case none
        /// Stored after this many seconds.
        case slow(Double)
    }

    static let session = "00000000-0000-4000-8000-00000000000a"
    static let key = "1.S3cretKey_abc-DEF"

    static func ingest(session: String = session, key: String = key, transport: String = "https-hls") -> LiveIngest {
        LiveIngest(
            transport: transport, url: "https://live.example.test/ingest/\(session)", streamKey: LiveStreamKey(key))
    }

    let clock: LiveTestClock?
    private let lock = NSLock()
    private var replies: [Reply] = []
    private var acceptedKey = FakeEdge.key
    private var storedFiles: [String: Data] = [:]
    private var log: [String] = []
    private var brokenRules: [String] = []
    /// Answers for requests a test did not script.
    private var fallback: Reply = .status(201)

    init(clock: LiveTestClock? = nil) { self.clock = clock }

    func script(_ replies: Reply...) { lock.withLock { self.replies += replies } }
    func always(_ reply: Reply) { lock.withLock { fallback = reply } }
    func accept(key: String) { lock.withLock { acceptedKey = key } }

    /// Paths asked for, in order, without the session and key; a refused one ends with its status.
    var requests: [String] { lock.withLock { log } }
    var files: [String: Data] { lock.withLock { storedFiles } }
    var violations: [String] { lock.withLock { brokenRules } }
    func text(_ path: String) -> String { files[path].flatMap { String(bytes: $0, encoding: .utf8) } ?? "" }
    var segments: [String] { requests.filter { $0.hasPrefix("720/seg_") && !$0.contains(" ") } }

    func put(_ data: Data, to url: URL, contentType: String) async throws -> (status: Int, body: Data) {
        await Task.yield()
        return try answer(data, url, contentType)
    }

    private func answer(_ data: Data, _ url: URL, _ contentType: String) throws -> (status: Int, body: Data) {
        try lock.withLock {
            let parts = url.path().split(separator: "/").map(String.init)
            let path = parts.dropFirst(3).joined(separator: "/")
            let reply = replies.isEmpty ? fallback : replies.removeFirst()
            var status = 201
            var body = ""
            switch reply {
            case .status(let value, let text): (status, body) = (value, text)
            case .none:
                log.append("\(path) none")
                throw LiveNoAnswer(code: -1001)
            case .slow(let seconds): clock?.seconds.change { $0 += seconds }
            }
            if status == 201, parts[2] != acceptedKey { (status, body) = (403, "Bad stream key") }
            guard status == 201 else {
                log.append("\(path) \(status)")
                return (status, Data(body.utf8))
            }
            check(path, data, contentType)
            log.append(path)
            storedFiles[path] = data
            return (201, Data())
        }
    }

    private func check(_ path: String, _ data: Data, _ type: String) {
        let names = #/master\.m3u8|720/index\.m3u8|720/init(_\d{1,3})?\.mp4|720/seg_\d{1,20}\.m4s/#
        if path.wholeMatch(of: names) == nil { brokenRules.append("name \(path)") }
        let isPlaylist = path.hasSuffix(".m3u8")
        if type != (isPlaylist ? "application/vnd.apple.mpegurl" : "video/mp4") { brokenRules.append("type \(path)") }
        if !isPlaylist, storedFiles[path] != nil, storedFiles[path] != data { brokenRules.append("overwrote \(path)") }
        guard isPlaylist else { return }
        let lines = (String(bytes: data, encoding: .utf8) ?? "").split(separator: "\n").map(String.init)
        if lines.first != "#EXTM3U" { brokenRules.append("header \(path)") }
        guard path != "master.m3u8" else { return }
        var referenced = lines.filter { !$0.hasPrefix("#") }
        referenced += lines.compactMap { $0.firstMatch(of: #/URI="([^"]+)"/#).map { String($0.1) } }
        for name in referenced where storedFiles["720/\(name)"] == nil {
            brokenRules.append("\(name) listed before it was stored")
        }
        if storedFiles["master.m3u8"] == nil { brokenRules.append("playlist before master") }
    }
}

final class MemoryLiveNumbers: LiveNumberStoring {
    let saved = LiveBox<[String: LiveNumbers]>([:])
    func numbers(session: String) -> LiveNumbers? { saved.value[session] }
    func save(_ numbers: LiveNumbers, session: String) { saved.change { $0[session] = numbers } }
}

final class FakeLiveService: LiveBroadcastServicing {
    let answers: LiveBox<[Result<LiveIngest?, CoreError>]>
    let endings: LiveBox<[CoreError?]>
    let ended = LiveBox(0)
    let asked = LiveBox(0)

    /// The last answer repeats.
    init(_ answers: [Result<LiveIngest?, CoreError>] = [.success(FakeEdge.ingest())], endings: [CoreError?] = [nil]) {
        self.answers = LiveBox(answers)
        self.endings = LiveBox(endings)
    }

    func liveIngest(streamID: String, channelID: String?) async throws -> LiveIngest? {
        asked.change { $0 += 1 }
        return try answers.change { $0.count > 1 ? $0.removeFirst() : $0[0] }.get()
    }

    func endLiveStream(streamID: String, channelID: String?) async throws {
        ended.change { $0 += 1 }
        if let error = endings.change({ $0.count > 1 ? $0.removeFirst() : $0[0] }) { throw error }
    }
}

/// An encoder a test speaks for.
final class FakeEncoder: LiveEncoding {
    let output: @Sendable (LiveEncoderOutput) -> Void
    let bitrates = LiveBox<[Int]>([])
    let muted = LiveBox(false)
    let interruptions = LiveBox(0)
    let finished = LiveBox(false)
    let frames = LiveBox(0)
    var droppedFrames: Int { 0 }

    init(output: @escaping @Sendable (LiveEncoderOutput) -> Void) { self.output = output }
    func append(video sample: LiveSample) { frames.change { $0 += 1 } }
    func append(audio sample: LiveSample) {}
    func setBitrate(_ bitrate: Int) { bitrates.change { $0.append(bitrate) } }
    func setMuted(_ muted: Bool) { self.muted.value = muted }
    func interrupt() { interruptions.change { $0 += 1 } }
    func finish() async { finished.value = true }

    func segment(_ run: Int = 0) {
        output(.segment(run: run, Data([UInt8(run)]), duration: 2, date: Date(), bitrate: LiveFormat.maxBitrate))
    }
}

/// A camera without a device: a moving picture and a tone, at the pace of a real one.
final class SyntheticCamera: LiveFrameSource, @unchecked Sendable {
    let size: (width: Int, height: Int)
    let failure: LiveSourceFailure?
    let handler = LiveBox<(@Sendable (LiveSourceEvent) -> Void)?>(nil)
    let selected = LiveBox("back")
    let isUpright: Bool
    /// The system holds the camera: it does not stop until this is false.
    let isStuck = LiveBox(false)
    /// The encoder frames wait for, so that a slow computer loses none.
    let encoder = LiveBox<LiveEncoder?>(nil)
    private let devices = [LiveDevice(id: "back", name: "Back"), LiveDevice(id: "front", name: "Front")]

    init(width: Int = 1280, height: Int = 720, isUpright: Bool = false, failure: LiveSourceFailure? = nil) {
        size = (width, height)
        self.isUpright = isUpright
        self.failure = failure
    }

    func start(events: @escaping @Sendable (LiveSourceEvent) -> Void) async throws {
        if let failure { throw failure }
        handler.value = events
    }
    func stop() async {
        // The system's own call: it does not hear a cancelled task.
        while isStuck.value { await Task { try? await Task.sleep(for: .milliseconds(5)) }.value }
        handler.value = nil
    }
    func lockOrientation() async -> Bool { isUpright }
    func cameras() async -> [LiveDevice] { devices }
    func microphones() async -> [LiveDevice] { [LiveDevice(id: "mic", name: "Mic")] }
    func currentCamera() async -> LiveDevice? { devices.first { $0.id == selected.value } }
    func select(camera id: String) async throws { selected.value = id }
    func select(microphone id: String) async throws {}

    func emit(_ event: LiveSourceEvent) { handler.value?(event) }

    /// Delivers frames `from`..<`to` of a 30 fps camera that has been on since second 100 of its clock.
    func film(from: Int, to: Int, sound: Bool = true) async throws {
        for index in from..<to {
            if sound, let tone = Self.tone(index) { emit(.audio(LiveSample(tone))) }
            if let frame = Self.frame(index, width: size.width, height: size.height) { emit(.video(LiveSample(frame))) }
            try await Task.sleep(for: .milliseconds(10))
            while encoder.value?.isReady == false { try await Task.sleep(for: .milliseconds(5)) }
        }
    }

    static func frame(_ index: Int, width: Int, height: Int) -> CMSampleBuffer? {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        for plane in 0..<2 {
            guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) else { continue }
            let row = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
            for line in 0..<CVPixelBufferGetHeightOfPlane(buffer, plane) {
                memset(base + line * row, plane == 0 ? Int32((line + index * 4) % 200 + 16) : 128, row)
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        var format: CMFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: CMTime(value: 3000 + Int64(index), timescale: 30),
            decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: buffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample)
        return sample
    }

    /// A thirtieth of a second of a 44.1 kHz mono 16-bit microphone.
    static func tone(_ index: Int) -> CMSampleBuffer? {
        let count = 1470
        var samples = (0..<count).map { Int16(8000 * sin(Double(index * count + $0) * 2 * .pi * 440 / 44_100)) }
        var description = AudioStreamBasicDescription(
            mSampleRate: 44_100, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2, mFramesPerPacket: 1,
            mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var format: CMFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
            extensions: nil, formatDescriptionOut: &format)
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: count * 2, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: count * 2, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard let block, let format else { return nil }
        CMBlockBufferReplaceDataBytes(with: &samples, blockBuffer: block, offsetIntoDestination: 0, dataLength: count * 2)
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: count,
            presentationTimeStamp: CMTime(value: 4_410_000 + Int64(index * count), timescale: 44_100),
            packetDescriptions: nil, sampleBufferOut: &sample)
        return sample
    }
}

/// Waits for something another task does; false after `seconds`.
func eventually(within seconds: Double = 20, _ condition: @escaping @MainActor () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await condition()
}
