import AUNCoreBridge
import AVFoundation
import Foundation
import Testing

@testable import AUNStudio
@testable import AUNStudioCapture

/// The real encoder and sender with a synthetic camera, against the fake edge. One after another: each encodes video.
@Suite(.serialized) @MainActor
struct LiveEncoderTests {
    private struct Output: Sendable {
        var initializations: [Data] = []
        var segments: [(run: Int, data: Data, duration: Double, bitrate: Int)] = []
        var failed = false
    }

    private func collect(_ output: LiveBox<Output>) -> @Sendable (LiveEncoderOutput) -> Void {
        { item in
            output.change {
                switch item {
                case .initialization(_, let data): $0.initializations.append(data)
                case .segment(let run, let data, let duration, _, let bitrate):
                    $0.segments.append((run, data, duration, bitrate))
                case .failed: $0.failed = true
                }
            }
        }
    }

    /// Plays the files as one MP4, as a player would, and gives the video's and the sound's length.
    private func inspect(_ data: Data) async throws -> (size: CGSize, video: Double, audio: Double, frames: Int, firstIsKey: Bool)
    {
        let url = FileManager.default.temporaryDirectory.appending(path: "live-\(UUID().uuidString).mp4")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let audio = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let (size, videoRange) = try await video.load(.naturalSize, .timeRange)
        let audioRange = try await audio.load(.timeRange)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        var frames = 0
        var firstIsKey = false
        while let sample = output.copyNextSampleBuffer() {
            guard sample.numSamples > 0 else { continue }
            if frames == 0 {
                let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
                firstIsKey = attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool != true
            }
            frames += sample.numSamples
        }
        return (size, videoRange.duration.seconds, audioRange.duration.seconds, frames, firstIsKey)
    }

    @Test func aSyntheticCameraGoesLiveAndEveryStoredFilePlays() async throws {
        let camera = SyntheticCamera()
        let edge = FakeEdge()
        let live = LiveBroadcaster(
            source: camera, service: FakeLiveService(), edge: edge, numbers: MemoryLiveNumbers(), report: { _ in },
            makeEncoder: { format, output in
                let encoder = LiveEncoder(format: format, output: output)
                camera.encoder.value = encoder
                return encoder
            })
        await live.goLive(streamID: "s1")
        try await camera.film(from: 0, to: 150)
        #expect(await eventually { live.state == .live })
        await live.end()
        #expect(live.state == .ended(byCreator: true))
        #expect(edge.violations == [])
        // 5 s: two whole segments and a last one of a second.
        #expect(edge.segments.count == 3)
        let durations = edge.text("720/index.m3u8").matches(of: #/#EXTINF:([\d.]+),/#).compactMap { Double($0.1) }
        #expect(abs(durations.reduce(0, +) - 5) < 0.1)
        let initialization = try #require(edge.files["720/init.mp4"])
        let whole = try await inspect(edge.segments.reduce(initialization) { $0 + (edge.files[$1] ?? Data()) })
        #expect(whole.size == CGSize(width: 1280, height: 720))
        #expect(abs(whole.video - 5) < 0.15)
        #expect(abs(whole.audio - whole.video) < 0.2)
        // Every segment starts with a key frame, so it plays by itself.
        for name in edge.segments {
            #expect(try await inspect(initialization + (edge.files[name] ?? Data())).firstIsKey)
        }
    }

    @Test func aNewBitrateKeepsTheEncoderAndAnInterruptionStartsItAgain() async throws {
        let output = LiveBox(Output())
        let encoder = LiveEncoder(format: LiveFormat(isUpright: true), output: collect(output))
        // A camera of another shape, and no microphone at all.
        let camera = SyntheticCamera(width: 640, height: 480)
        camera.encoder.value = encoder
        try await camera.start { event in
            if case .video(let sample) = event { encoder.append(video: sample) }
        }
        try await camera.film(from: 0, to: 70, sound: false)
        encoder.setBitrate(LiveBitrate.steps[4])
        try await camera.film(from: 70, to: 130, sound: false)
        #expect(await eventually { output.value.segments.count == 2 })
        #expect(output.value.initializations.count == 1)
        encoder.interrupt()
        // Back after ten seconds away.
        try await camera.film(from: 430, to: 460, sound: false)
        await encoder.finish()
        let result = output.value
        #expect(!result.failed)
        #expect(result.initializations.count == 2)
        #expect(result.segments.map(\.run) == [0, 0, 0, 1])
        #expect(result.segments.allSatisfy { $0.duration <= 2.5 })
        #expect(result.segments.map(\.bitrate).prefix(3) == [LiveBitrate.steps[0], LiveBitrate.steps[0], LiveBitrate.steps[4]])
        let first = try await inspect(result.initializations[0] + result.segments[0].data)
        #expect(first.size == CGSize(width: 720, height: 1280))
        #expect(first.audio > 1.3)
        // The recording names one initialization file for all: the second encoder start must play with the first's.
        let last = try #require(result.segments.last)
        #expect(try await inspect(result.initializations[0] + last.data).frames > 15)
    }

    @Test func aHoleInTheFramesStartsTheEncoderAgain() async throws {
        let output = LiveBox(Output())
        let encoder = LiveEncoder(format: LiveFormat(isUpright: false), output: collect(output))
        let camera = SyntheticCamera()
        camera.encoder.value = encoder
        try await camera.start { event in
            switch event {
            case .video(let sample): encoder.append(video: sample)
            case .audio(let sample): encoder.append(audio: sample)
            default: break
            }
        }
        try await camera.film(from: 0, to: 30)
        try await camera.film(from: 60, to: 64)
        try await camera.film(from: 64, to: 90)
        await encoder.finish()
        #expect(output.value.segments.map(\.run) == [0, 1])
        #expect(output.value.segments.allSatisfy { $0.duration < 1.2 })
    }

    @Test func mutedSoundIsSilenceOfTheSameLength() throws {
        let audio = LiveAudioEncoder()
        audio.start(at: CMTime(value: 100, timescale: 1))
        for index in 0..<60 {
            let tone = try #require(SyntheticCamera.tone(index))
            audio.append(tone, muted: index >= 30)
        }
        // Two seconds are 93 packets; the encoder keeps the last few.
        #expect(audio.packets.count > 85 && audio.packets.count <= 94)
        let first = try #require(audio.packets.first).presentationTimeStamp.seconds
        #expect(first >= 100 && first < 100.03)
        let loud = audio.packets[10..<30].map(\.totalSampleSize).reduce(0, +)
        let muted = audio.packets[60..<80].map(\.totalSampleSize).reduce(0, +)
        #expect(muted < loud / 4)
    }

    @Test func aLateMicrophoneTakesOverFromTheSilence() throws {
        let audio = LiveAudioEncoder()
        audio.start(at: CMTime(value: 100, timescale: 1))
        audio.fillSilence(until: CMTime(value: 101, timescale: 1))
        // Sound from second 0.5 on: the first half second of it is covered already.
        for index in 15..<60 { audio.append(try #require(SyntheticCamera.tone(index)), muted: false) }
        let times = audio.packets.map(\.presentationTimeStamp.seconds)
        #expect(zip(times, times.dropFirst()).allSatisfy { abs($1 - $0 - 1024.0 / 48_000) < 0.0001 })
        #expect(try #require(times.last) < 102)
    }

    #if os(iOS) || os(macOS)
        @Test func aDeviceHeldUprightFilmsUpright() {
            #expect([0, 90, 180, 270].map(LiveCamera.isUpright) == [false, true, false, true])
        }
    #endif
}
