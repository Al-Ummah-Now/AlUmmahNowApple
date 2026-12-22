import AUNCoreBridge
import Foundation
import Testing

@testable import AUNStudio

/// The rules that need no camera and no server: playlists, numbers, the queue and the bitrate.
struct LivePlanTests {
    private let date = Date(timeIntervalSince1970: 1_797_811_200.5)

    private func segment(_ number: Int, duration: Double = 2, bitrate: Int = LiveFormat.maxBitrate) -> LiveSegment {
        LiveSegment(number: number, run: 0, data: Data(), duration: duration, date: date, bitrate: bitrate)
    }

    @Test func mainPlaylistNamesTheOneRenditionInTheStreamsShape() {
        let wide = LiveFormat(isUpright: false).mainPlaylist
        #expect(wide.hasPrefix("#EXTM3U\n"))
        #expect(wide.contains("CODECS=\"avc1.4D401F,mp4a.40.2\",RESOLUTION=1280x720,FRAME-RATE=30.000\n720/index.m3u8\n"))
        #expect(LiveFormat(isUpright: true).mainPlaylist.contains("RESOLUTION=720x1280"))
    }

    @Test func playlistKeepsTheLastSixSegments() {
        var playlist = LivePlaylist()
        for number in 100..<108 { playlist.add(number: number, duration: 2, date: date, initName: "init.mp4") }
        let lines = playlist.text.split(separator: "\n").map(String.init)
        #expect(lines.filter { !$0.hasPrefix("#") } == (102..<108).map { "seg_\($0).m4s" })
        #expect(lines.contains("#EXT-X-MEDIA-SEQUENCE:102"))
        #expect(lines.contains("#EXT-X-TARGETDURATION:2"))
        #expect(lines.contains("#EXTINF:2.000,"))
        #expect(lines.contains("#EXT-X-PROGRAM-DATE-TIME:2026-12-21T00:00:00.500Z"))
        #expect(lines.filter { $0.hasPrefix("#EXT-X-MAP") } == ["#EXT-X-MAP:URI=\"init.mp4\""])
        #expect(!lines.contains("#EXT-X-DISCONTINUITY"))
    }

    @Test func aHoleInTheNumbersIsADiscontinuityAndTheMediaSequenceStillCountsByOne() {
        var playlist = LivePlaylist()
        for number in [10, 11, 15, 16] { playlist.add(number: number, duration: 2, date: date, initName: "init.mp4") }
        #expect(
            playlist.text.contains(
                "#EXT-X-DISCONTINUITY\n#EXT-X-PROGRAM-DATE-TIME:2026-12-21T00:00:00.500Z\n#EXTINF:2.000,\nseg_15.m4s"))
        for number in 17...21 { playlist.add(number: number, duration: 2, date: date, initName: "init.mp4") }
        // 10, 11 and 15 left the list: three segments, one of them with the mark.
        #expect(playlist.entries.map(\.number) == [16, 17, 18, 19, 20, 21])
        #expect(playlist.mediaSequence == 13)
        #expect(playlist.discontinuitySequence == 1)
    }

    @Test func anEncoderStartNamesItsOwnInitializationFile() {
        var playlist = LivePlaylist()
        playlist.add(number: 1, duration: 2, date: date, initName: "init.mp4")
        playlist.add(number: 3, duration: 1.23456, date: date, initName: "init_1.mp4")
        #expect(playlist.text.contains("#EXT-X-DISCONTINUITY\n#EXT-X-MAP:URI=\"init_1.mp4\"\n"))
        #expect(playlist.text.contains("#EXTINF:1.235,"))
    }

    @Test func numbersStartAtTheClockAndSkipOneForAnEncoderStart() {
        var numbers = LiveSegmentNumbers()
        let given = [0, 0, 1, 1].map { numbers.next(run: $0, now: date, stored: nil) }
        #expect(given == [1_797_811_200, 1_797_811_201, 1_797_811_203, 1_797_811_204])
    }

    @Test func numbersNeverGoBackWhenTheClockDoes() {
        var numbers = LiveSegmentNumbers()
        #expect(numbers.next(run: 0, now: date, stored: 1_797_900_000) == 1_797_900_002)
    }

    @Test func queueHoldsThirtySecondsAndDropsTheOldest() {
        var queue = LiveSegmentQueue()
        for number in 1...15 { queue.append(segment(number, duration: 2.0001)) }
        #expect(queue.dropped == 0)
        queue.append(segment(16))
        #expect(queue.dropped == 1)
        #expect(queue.first?.number == 2)
        #expect(queue.seconds <= 30.01)
    }

    @Test func queueNeverDropsTheSegmentOnItsWay() {
        var queue = LiveSegmentQueue()
        for number in 1...15 { queue.append(segment(number)) }
        queue.isSending = true
        queue.append(segment(16))
        #expect(queue.segments.prefix(2).map(\.number) == [1, 3])
    }

    @Test func bitrateStepsDownAtOnceAndBackUpSlowly() {
        var bitrate = LiveBitrate()
        bitrate.sent(segment(1), took: 2.1, waiting: 2)
        #expect(bitrate.current == 1_800_000)
        // Made before the step down: it says nothing about the new bitrate.
        bitrate.sent(segment(2), took: 3, waiting: 4)
        #expect(bitrate.current == 1_800_000)
        bitrate.sent(segment(3, bitrate: 1_800_000), took: 2.5, waiting: 4)
        #expect(bitrate.current == 1_300_000)
        for _ in 1..<LiveBitrate.calmSegments { bitrate.sent(segment(4, bitrate: 1_300_000), took: 0.4, waiting: 0) }
        #expect(bitrate.current == 1_300_000)
        bitrate.sent(segment(5, bitrate: 1_300_000), took: 0.4, waiting: 0)
        #expect(bitrate.current == 1_800_000)
    }

    @Test func bitrateStopsAtTheLowestStepAndNeverPassesTheFirst() {
        var bitrate = LiveBitrate()
        for _ in 0..<40 { bitrate.sent(segment(1), took: 0.1, waiting: 0) }
        #expect(bitrate.current == 2_500_000)
        for _ in 0..<9 { bitrate.sent(segment(1, bitrate: 0), took: 9, waiting: 9) }
        #expect(bitrate.current == LiveBitrate.steps.last)
    }

    @Test func onlyAnHTTPSPushServerIsAccepted() {
        #expect(FakeEdge.ingest().folder?.absoluteString.hasSuffix("/\(FakeEdge.session)/\(FakeEdge.key)/") == true)
        #expect(FakeEdge.ingest(transport: "rtmp").folder == nil)
        #expect(FakeEdge.ingest(key: "a/../b").folder == nil)
        #expect(FakeEdge.ingest(key: "").folder == nil)
        let plain = { LiveIngest(transport: "https-hls", url: $0, streamKey: LiveStreamKey("k")).folder }
        #expect(plain("http://live.example.test/ingest/s") == nil)
        #expect(plain("http://localhost:8787/ingest/s") != nil)
    }
}
