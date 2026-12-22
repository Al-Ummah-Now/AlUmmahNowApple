import AVFoundation

/// Sound as AAC-LC 48 kHz stereo, without holes: silence stands in while the microphone is muted, late or missing, so
/// the stream always has the sound its playlist promises. Used on the encoder's queue only.
final class LiveAudioEncoder {
    private static let rate = Double(LiveFormat.audioSampleRate)
    private static let packetFrames = 1024
    /// Smaller differences between the sound's clock and its length are the clock's.
    private static let tolerance = 0.04

    /// Encoded sound, oldest first.
    var packets: [CMSampleBuffer] = []
    let format: CMFormatDescription?

    private let encoder: AVAudioConverter?
    private let pcm: AVAudioFormat?
    private var resampler: AVAudioConverter?
    private var start: CMTime?
    /// Samples given to the encoder since `start`.
    private var written = 0
    private var packetCount = 0

    init() {
        var aac = AudioStreamBasicDescription(
            mSampleRate: Self.rate, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0, mBytesPerPacket: 0,
            mFramesPerPacket: UInt32(Self.packetFrames), mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0,
            mReserved: 0)
        pcm = AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 2)
        encoder = pcm.flatMap { pcm in AVAudioFormat(streamDescription: &aac).flatMap { AVAudioConverter(from: pcm, to: $0) } }
        encoder?.bitRate = LiveFormat.audioBitrate
        let cookie = encoder?.magicCookie ?? Data()
        var description: CMFormatDescription?
        cookie.withUnsafeBytes { bytes in
            _ = CMAudioFormatDescriptionCreate(
                allocator: nil, asbd: &aac, layoutSize: 0, layout: nil, magicCookieSize: bytes.count,
                magicCookie: bytes.baseAddress, extensions: nil, formatDescriptionOut: &description)
        }
        format = encoder == nil ? nil : description
    }

    func start(at time: CMTime) { start = time }

    func append(_ sample: CMSampleBuffer, muted: Bool) {
        guard let start, let sound = samples(sample) else { return }
        let length = Int(sound.frameLength)
        let offset = (sample.presentationTimeStamp - start).seconds
        guard offset.isFinite else { return }
        let position = Int((offset * Self.rate).rounded())
        let difference = position - written
        var skipped = 0
        if Double(abs(difference)) > Self.tolerance * Self.rate {
            // Later than the sound so far: silence in between. Earlier (silence stood in for it already, or it is
            // from before the first frame): only what is new.
            if difference > 0 { encodeSilence(difference) } else { skipped = min(-difference, length) }
        }
        guard skipped < length else { return }
        if muted {
            encodeSilence(length - skipped)
        } else if let rest = skipped == 0 ? sound : tail(of: sound, from: skipped) {
            encode(rest)
        }
    }

    func fillSilence(until time: CMTime) {
        guard let start else { return }
        let missing = Int((time - start).seconds * Self.rate) - written
        if missing > 0 { encodeSilence(missing) }
    }

    // MARK: PCM

    /// The captured sound at 48 kHz stereo, whatever the microphone's format is.
    private func samples(_ sample: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let pcm, let description = sample.formatDescription, sample.numSamples > 0 else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        guard let captured = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sample.numSamples))
        else { return nil }
        captured.frameLength = captured.frameCapacity
        guard
            CMSampleBufferCopyPCMDataIntoAudioBufferList(
                sample, at: 0, frameCount: Int32(sample.numSamples), into: captured.mutableAudioBufferList) == noErr
        else { return nil }
        if format == pcm { return captured }
        if resampler?.inputFormat != format {
            resampler = AVAudioConverter(from: format, to: pcm)
            // One microphone is heard on both sides; of several channels, the first two.
            resampler?.channelMap = format.channelCount == 1 ? [0, 0] : [0, 1]
        }
        let capacity = AVAudioFrameCount(Double(captured.frameLength) * Self.rate / format.sampleRate) + 64
        guard let resampler, let result = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: capacity) else { return nil }
        let input = OneBuffer(captured)
        var error: NSError?
        let status = resampler.convert(to: result, error: &error) { _, state in input.take(state) }
        return status == .error || result.frameLength == 0 ? nil : result
    }

    private func tail(of buffer: AVAudioPCMBuffer, from offset: Int) -> AVAudioPCMBuffer? {
        let count = Int(buffer.frameLength) - offset
        guard let rest = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: AVAudioFrameCount(count)),
            let source = buffer.floatChannelData, let target = rest.floatChannelData
        else { return nil }
        rest.frameLength = AVAudioFrameCount(count)
        for channel in 0..<Int(buffer.format.channelCount) {
            target[channel].update(from: source[channel] + offset, count: count)
        }
        return rest
    }

    private func encodeSilence(_ count: Int) {
        guard let pcm else { return }
        var left = count
        while left > 0 {
            let length = min(left, 4800)
            guard let silence = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(length)),
                let channels = silence.floatChannelData
            else { return }
            silence.frameLength = AVAudioFrameCount(length)
            for channel in 0..<Int(pcm.channelCount) { channels[channel].update(repeating: 0, count: length) }
            encode(silence)
            left -= length
        }
    }

    // MARK: AAC

    private func encode(_ buffer: AVAudioPCMBuffer) {
        guard let encoder else { return }
        written += Int(buffer.frameLength)
        let input = OneBuffer(buffer)
        while true {
            let output = AVAudioCompressedBuffer(
                format: encoder.outputFormat, packetCapacity: 8, maximumPacketSize: encoder.maximumOutputPacketSize)
            var error: NSError?
            let status = encoder.convert(to: output, error: &error) { _, state in input.take(state) }
            if status == .error { return }
            add(output)
            if status != .haveData || output.packetCount == 0 { return }
        }
    }

    private func add(_ buffer: AVAudioCompressedBuffer) {
        guard let start, let format, let descriptions = buffer.packetDescriptions, let encoder else { return }
        // The encoder's first packets hold its run-in, not sound; what is sent starts with the first frame.
        let priming = Int(encoder.primeInfo.leadingFrames)
        for index in 0..<Int(buffer.packetCount) {
            let position = packetCount * Self.packetFrames - priming
            packetCount += 1
            guard position >= 0 else { continue }
            var description = descriptions[index]
            let bytes = Data(
                bytes: buffer.data.advanced(by: Int(description.mStartOffset)), count: Int(description.mDataByteSize))
            description.mStartOffset = 0
            let time = start + CMTime(value: CMTimeValue(position), timescale: CMTimeScale(Self.rate))
            if let packet = Self.packet(bytes, description, format: format, time: time) { packets.append(packet) }
        }
    }

    private static func packet(
        _ data: Data, _ description: AudioStreamPacketDescription, format: CMFormatDescription, time: CMTime
    ) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        guard
            CMBlockBufferCreateWithMemoryBlock(
                allocator: nil, memoryBlock: nil, blockLength: data.count, blockAllocator: nil, customBlockSource: nil,
                offsetToData: 0, dataLength: data.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
                == noErr, let block
        else { return nil }
        let copied = data.withUnsafeBytes { bytes in
            bytes.baseAddress.map {
                CMBlockBufferReplaceDataBytes(with: $0, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count)
            }
        }
        guard copied == noErr else { return nil }
        var sample: CMSampleBuffer?
        var descriptions = [description]
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, presentationTimeStamp: time,
            packetDescriptions: &descriptions, sampleBufferOut: &sample)
        return sample
    }
}

/// Hands one buffer to a converter, then says there is no more for now. The converter calls it while it converts, on
/// the same thread.
private final class OneBuffer: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?
    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }

    func take(_ state: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        defer { buffer = nil }
        state.pointee = buffer == nil ? .noDataNow : .haveData
        return buffer
    }
}
