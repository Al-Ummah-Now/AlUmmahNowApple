import AVFoundation
import UniformTypeIdentifiers
import VideoToolbox

/// One start of the encoder: H.264 from VideoToolbox, whose bitrate can change without a new start, and AAC, packaged by
/// `AVAssetWriter` as fragmented MP4 in the `mpeg4AppleHLS` profile. A key frame opens every segment.
///
/// Every run encodes with the same settings, so their initialization files are interchangeable: the server's recording
/// names only one of them.
///
/// Used on the encoder's queue only; the callbacks of VideoToolbox and the writer come back to it.
final class LiveEncoderRun: NSObject, @unchecked Sendable {
    enum Event {
        case initialization(Data)
        case segment(Data, duration: Double, date: Date, bitrate: Int)
        case droppedFrame
        case failed(String)
    }

    private struct Frame {
        var sample: CMSampleBuffer
        /// Set on a segment's first frame: what the encoder aims for from here.
        var bitrate: Int?
    }

    private struct Segment {
        var start: CMTime
        var end: CMTime
        var bitrate: Int
    }

    private let format: LiveFormat
    private let queue: DispatchQueue
    private let onEvent: (Event) -> Void
    private var bitrate: Int

    private var compression: VTCompressionSession?
    private var transfer: VTPixelTransferSession?
    private var pool: CVPixelBufferPool?
    /// The last frame that was asked to be a key frame.
    private var lastKeyFrame: CMTime?

    private let audio = LiveAudioEncoder()
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var videoFormat: CMFormatDescription?

    private var frames: [Frame] = []
    private var current: Segment?
    /// Closed segments whose data the writer has not handed over yet.
    private var closed: [Segment] = []
    private var anchor: (time: CMTime, date: Date)?
    private var hasFailed = false

    init(format: LiveFormat, bitrate: Int, queue: DispatchQueue, onEvent: @escaping (Event) -> Void) {
        self.format = format
        self.bitrate = bitrate
        self.queue = queue
        self.onEvent = onEvent
    }

    // MARK: Video in

    func append(video sample: CMSampleBuffer) {
        guard !hasFailed, let source = sample.imageBuffer else { return }
        let time = sample.presentationTimeStamp
        if anchor == nil {
            anchor = (time, Date())
            audio.start(at: time)
        }
        do {
            let session = try compression ?? makeCompression()
            compression = session
            // Half a frame early counts: a camera's clock is never exact.
            let due = LiveFormat.segmentSeconds - 0.5 / Double(LiveFormat.framesPerSecond)
            let isKey = lastKeyFrame.map { (time - $0).seconds >= due } ?? true
            if isKey { lastKeyFrame = time }
            let target = bitrate
            let options = isKey ? [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue] as CFDictionary : nil
            let status = VTCompressionSessionEncodeFrame(
                session, imageBuffer: try fitted(source), presentationTimeStamp: time,
                duration: CMTime(value: 1, timescale: CMTimeScale(LiveFormat.framesPerSecond)), frameProperties: options,
                infoFlagsOut: nil
            ) { [self] status, _, buffer in
                let sample = buffer.map(LiveSample.init)
                queue.async { [self] in compressed(sample?.buffer, status: status, keyBitrate: isKey ? target : nil) }
            }
            if status != noErr { fail("encode \(status)") }
        } catch {
            fail(String(describing: error))
        }
    }

    func setBitrate(_ bitrate: Int) {
        self.bitrate = bitrate
        if let compression { apply(bitrate, to: compression) }
    }

    private func apply(_ bitrate: Int, to session: VTCompressionSession) {
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: bitrate as CFNumber)
        // Never over 1.2 times the average in any one second.
        let limits = [Double(bitrate) * 1.2 / 8, 1.0] as CFArray
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_DataRateLimits, value: limits)
    }

    private func makeCompression() throws -> VTCompressionSession {
        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(format.width), height: Int32(format.height), codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil,
            refcon: nil, compressionSessionOut: &session)
        guard status == noErr, let session else { throw EncodeError.sessionFailed(status) }
        let properties: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            // A fixed level, so the stream's parameters stay the same when the bitrate changes.
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_Main_3_1,
            kVTCompressionPropertyKey_ExpectedFrameRate: LiveFormat.framesPerSecond,
            // Key frames come where `append` asks for them, and nowhere else.
            kVTCompressionPropertyKey_MaxKeyFrameInterval: 10 * LiveFormat.framesPerSecond,
            // The same for every camera, so every run's initialization file is the same.
            kVTCompressionPropertyKey_ColorPrimaries: kCVImageBufferColorPrimaries_ITU_R_709_2,
            kVTCompressionPropertyKey_TransferFunction: kCVImageBufferTransferFunction_ITU_R_709_2,
            kVTCompressionPropertyKey_YCbCrMatrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
        ]
        for (key, value) in properties {
            let result = VTSessionSetProperty(session, key: key, value: value as CFTypeRef)
            if key == kVTCompressionPropertyKey_ProfileLevel, result != noErr {
                VTCompressionSessionInvalidate(session)
                throw EncodeError.sessionFailed(result)
            }
        }
        apply(bitrate, to: session)
        return session
    }

    /// The frame at the stream's size. A camera with another shape gets black edges: nothing of the picture is lost.
    private func fitted(_ source: CVPixelBuffer) throws -> CVPixelBuffer {
        if CVPixelBufferGetWidth(source) == format.width, CVPixelBufferGetHeight(source) == format.height { return source }
        if transfer == nil {
            VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transfer)
            if let transfer {
                VTSessionSetProperty(
                    transfer, key: kVTPixelTransferPropertyKey_ScalingMode, value: kVTScalingMode_Letterbox)
            }
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey: format.width, kCVPixelBufferHeightKey: format.height,
                kCVPixelBufferIOSurfacePropertiesKey: [String: Any](),
            ]
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
        }
        var target: CVPixelBuffer?
        guard let transfer, let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &target) == kCVReturnSuccess, let target
        else { throw EncodeError.writerFailed }
        let status = VTPixelTransferSessionTransferImage(transfer, from: source, to: target)
        guard status == noErr else { throw EncodeError.sessionFailed(status) }
        return target
    }

    // MARK: Audio in

    func append(audio sample: CMSampleBuffer, muted: Bool) {
        guard !hasFailed else { return }
        audio.append(sample, muted: muted)
    }

    // MARK: Packaging

    private func compressed(_ sample: CMSampleBuffer?, status: OSStatus, keyBitrate: Int?) {
        guard !hasFailed else { return }
        guard status == noErr else { return fail("frame \(status)") }
        guard let sample else {
            // The encoder left the frame out. If a segment was to start with it, the next frame has to.
            if keyBitrate != nil { lastKeyFrame = nil }
            return onEvent(.droppedFrame)
        }
        if keyBitrate != nil, let format = sample.formatDescription {
            if writer == nil {
                guard prepareWriter(format, start: sample.presentationTimeStamp) else { return }
            } else if let videoFormat, !CMFormatDescriptionEqual(format, otherFormatDescription: videoFormat) {
                return fail("the stream's parameters changed")
            }
        }
        guard writer != nil else { return }
        frames.append(Frame(sample: sample, bitrate: keyBitrate))
        // A microphone that is late or silent must not hold the picture back.
        audio.fillSilence(until: sample.presentationTimeStamp - CMTime(value: 1, timescale: 2))
        write()
        if frames.count > 2 * LiveFormat.framesPerSecond { fail("the writer does not keep up") }
    }

    private func prepareWriter(_ format: CMFormatDescription, start: CMTime) -> Bool {
        guard let audioFormat = audio.format else {
            fail("no AAC encoder")
            return false
        }
        let writer = AVAssetWriter(contentType: .mpeg4Movie)
        writer.outputFileTypeProfile = .mpeg4AppleHLS
        writer.preferredOutputSegmentInterval = .indefinite
        writer.delegate = self
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
        video.expectsMediaDataInRealTime = true
        video.mediaTimeScale = 90_000
        let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: audioFormat)
        sound.expectsMediaDataInRealTime = true
        guard writer.canAdd(video), writer.canAdd(sound) else {
            fail("the writer refused an input")
            return false
        }
        writer.add(video)
        writer.add(sound)
        guard writer.startWriting() else {
            fail("the writer did not start: \(code(writer.error))")
            return false
        }
        writer.startSession(atSourceTime: start)
        (self.writer, videoInput, audioInput, videoFormat) = (writer, video, sound, format)
        return true
    }

    /// Writes what is waiting, sound before the picture it belongs to, so each segment holds the sound of its own time.
    private func write() {
        guard let writer, let videoInput, let audioInput, !hasFailed else { return }
        while let frame = frames.first {
            let time = frame.sample.presentationTimeStamp
            while let packet = audio.packets.first, packet.presentationTimeStamp < time {
                guard audioInput.isReadyForMoreMediaData else { return }
                guard audioInput.append(packet) else { return fail("sound: \(code(writer.error))") }
                audio.packets.removeFirst()
            }
            guard videoInput.isReadyForMoreMediaData else { return }
            if let bitrate = frame.bitrate {
                if let current {
                    closed.append(Segment(start: current.start, end: time, bitrate: current.bitrate))
                    writer.flushSegment()
                }
                current = Segment(start: time, end: time, bitrate: bitrate)
            }
            guard videoInput.append(frame.sample) else { return fail("picture: \(code(writer.error))") }
            current?.end = time + CMTime(value: 1, timescale: CMTimeScale(LiveFormat.framesPerSecond))
            frames.removeFirst()
        }
    }

    private func written(_ data: Data, _ type: AVAssetSegmentType) {
        switch type {
        case .initialization: onEvent(.initialization(data))
        case .separable:
            guard !closed.isEmpty, let anchor else { return }
            let segment = closed.removeFirst()
            onEvent(
                .segment(
                    data, duration: (segment.end - segment.start).seconds,
                    date: anchor.date.addingTimeInterval((segment.start - anchor.time).seconds), bitrate: segment.bitrate))
        @unknown default: break
        }
    }

    // MARK: End

    /// Writes the last, shorter segment. `completion` runs on the encoder's queue after its event.
    func finish(completion: @escaping @Sendable () -> Void) {
        if let compression {
            VTCompressionSessionCompleteFrames(compression, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(compression)
        }
        compression = nil
        // After the frames that were just completed: they come back through this queue.
        queue.async { [self] in finishWriting(attempts: 100, completion: completion) }
    }

    private func finishWriting(attempts: Int, completion: @escaping @Sendable () -> Void) {
        guard let writer, let current, !hasFailed, writer.status == .writing else {
            writer?.cancelWriting()
            return completion()
        }
        if !frames.isEmpty, attempts > 0 {
            write()
            if !frames.isEmpty {
                return queue.asyncAfter(deadline: .now() + 0.01) { [self] in
                    finishWriting(attempts: attempts - 1, completion: completion)
                }
            }
            return finishWriting(attempts: 0, completion: completion)
        }
        closed.append(current)
        self.current = nil
        videoInput?.markAsFinished()
        audioInput?.markAsFinished()
        writer.finishWriting { [self] in queue.async(execute: completion) }
    }

    private func fail(_ reason: String) {
        guard !hasFailed else { return }
        hasFailed = true
        onEvent(.failed(reason))
    }

    private func code(_ error: (any Error)?) -> String {
        guard let error = error as NSError? else { return "unknown" }
        return "\(error.domain) \(error.code)"
    }
}

extension LiveEncoderRun: AVAssetWriterDelegate {
    func assetWriter(
        _ writer: AVAssetWriter, didOutputSegmentData segmentData: Data, segmentType: AVAssetSegmentType,
        segmentReport: AVAssetSegmentReport?
    ) {
        queue.async { [self] in written(segmentData, segmentType) }
    }
}
