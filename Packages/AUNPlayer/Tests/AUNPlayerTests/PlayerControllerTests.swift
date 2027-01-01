import AUNCoreBridge
import AVFoundation
import Testing

@testable import AUNPlayer

/// Leave the media clock paused. The test delivers ticks at specific points around the resume seek.
private final class ManualPlaybackPlayer: AVPlayer, @unchecked Sendable {
    @MainActor private(set) var requestedRate: Float?

    override func playImmediately(atRate rate: Float) {
        MainActor.assumeIsolated { requestedRate = rate }
    }
}

private func localVideo() throws -> URL {
    try #require(FixtureCatalogService.playableClip)
}

@MainActor
private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
    for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
    #expect(condition())
}

@MainActor @Suite(.serialized) struct PlayerControllerTests {
    private func controller() -> PlayerController {
        PlayerController { _ in "WEBVTT\n\n00:00.000 --> 00:10.000\nمرحبا\n" }
    }

    private func track() -> SubtitleTrack {
        SubtitleTrack(id: "ar", language: "ar", label: "AR", url: URL(fileURLWithPath: "/tmp/ar.vtt"))
    }

    /// Bytes the app reads itself: the address is never fetched, and a seek reads on from there.
    @Test func playsWhatAReaderGives() async throws {
        let whole = try Data(contentsOf: try localVideo())
        let sut = PlayerController(subtitleLoader: { _ in "" }, privateMedia: true)
        let item = PlaybackItem(url: try #require(URL(string: "review-audio://r1/track.mp4")), title: "")
        sut.load(item, autoplay: false) { range in
            MediaPart(data: whole.dropFirst(range.lowerBound).prefix(range.count), total: whole.count)
        }
        try await waitUntil { sut.phase == .ready && sut.duration > 1 }
        sut.seek(to: 1)
        try await waitUntil { !sut.isSeeking }
        #expect(abs(sut.player.currentTime().seconds - 1) < 0.1)
        sut.stop()
    }

    @Test func aReaderThatFailsFailsThePlayer() async throws {
        let sut = controller()
        let item = PlaybackItem(url: try #require(URL(string: "review-audio://r1/track.mp4")), title: "")
        sut.load(item, autoplay: false) { _ in throw CoreError.offline }
        try await waitUntil { sut.phase == .failed }
        sut.stop()
    }

    @Test func loadsLocalVideoAndReportsDuration() async throws {
        let sut = controller()
        sut.load(PlaybackItem(url: try localVideo(), title: "T"), autoplay: false)
        #expect(sut.phase == .loading)
        try await waitUntil { sut.phase == .ready && sut.duration > 1 }
        sut.stop()
        #expect(sut.phase == .idle)
    }

    #if os(macOS)
        /// Two windows: the one that starts is heard, and going on with the other one turns it round.
        @Test func theOneThatStartsPausesTheOther() async throws {
            let (first, second) = (controller(), controller())
            for sut in [first, second] {
                sut.player.isMuted = true
                sut.load(PlaybackItem(url: try localVideo(), title: "T"))
                try await waitUntil { sut.isPlaying }
            }
            try await waitUntil { !first.isPlaying && second.isPlaying }
            first.play()
            try await waitUntil { first.isPlaying && !second.isPlaying }
            first.stop()
            second.stop()
        }
    #endif

    @Test func missingMediaFails() async throws {
        let sut = controller()
        sut.load(PlaybackItem(url: URL(fileURLWithPath: "/nonexistent.mp4"), title: "T"), autoplay: false)
        try await waitUntil { sut.phase == .failed }
    }

    @Test func speedAndQualityApplyToPlayer() async throws {
        let sut = controller()
        sut.load(PlaybackItem(url: try localVideo(), title: "T", resolutions: ["240p"]), autoplay: false)
        sut.setSpeed(1.5)
        #expect(sut.player.defaultRate == 1.5)
        sut.setQuality(.maximum(height: 240))
        #expect(sut.player.currentItem?.preferredMaximumResolution.height == 240)
        #expect(sut.player.currentItem?.audioTimePitchAlgorithm == .timeDomain)
        sut.stop()
    }

    @Test func skipClampsToBounds() async throws {
        let sut = controller()
        sut.load(PlaybackItem(url: try localVideo(), title: "T"), autoplay: false)
        try await waitUntil { sut.duration > 1 }
        sut.skip(by: -10)
        #expect(sut.currentTime == 0)
        sut.skip(by: sut.duration + 10)
        #expect(sut.currentTime == sut.duration)
        sut.stop()
    }

    @Test func subtitleSelectionShowsCueAndOffClears() async throws {
        let sut = controller()
        sut.load(PlaybackItem(url: try localVideo(), title: "T", subtitles: [track()]), autoplay: false)
        sut.selectSubtitle(id: "ar")
        try await waitUntil { sut.currentCue?.text == "مرحبا" }
        sut.selectSubtitle(id: nil)
        #expect(sut.currentCue == nil)
        sut.stop()
    }

    @Test func quranCreditFollowsActiveCueAndSubtitleSelection() async throws {
        let sut = PlayerController { _ in
            """
            WEBVTT

            00:00.000 --> 00:01.000
            Verse
            Source: Quran Foundation

            00:01.000 --> 00:02.000
            Commentary
            """
        }
        sut.load(PlaybackItem(url: try localVideo(), title: "T", subtitles: [track()]), autoplay: false)
        sut.selectSubtitle(id: "ar")
        try await waitUntil { sut.currentCue?.quranCaption.credited == true }
        #expect(sut.currentCue?.quranCaption.text == "Verse")
        #expect(sut.currentCue?.quranCaption.language == .en)

        try await waitUntil { sut.duration > 1.5 }
        sut.seek(to: 1.5)
        try await waitUntil { sut.currentCue?.text == "Commentary" }
        #expect(sut.currentCue?.quranCaption.credited == false)

        sut.seek(to: 0)
        try await waitUntil { sut.currentCue?.quranCaption.credited == true }
        sut.selectSubtitle(id: nil)
        #expect(sut.currentCue?.quranCaption == nil)
        sut.stop()
    }

    @Test func currentChapterFollowsTime() async throws {
        let sut = controller()
        let chapters = [Chapter(id: "a", startTime: 0, title: "A"), Chapter(id: "b", startTime: 1, title: "B")]
        sut.load(PlaybackItem(url: try localVideo(), title: "T", chapters: chapters), autoplay: false)
        try await waitUntil { sut.duration > 1 }
        sut.seek(to: 1.5)
        #expect(sut.currentChapter?.id == "b")
        sut.stop()
    }

    private func positions() -> PlaybackPositionStore {
        PlaybackPositionStore(defaults: UserDefaults(suiteName: "positions-\(UUID().uuidString)")!)
    }

    private func resumable(_ url: URL) -> PlaybackItem { PlaybackItem(url: url, title: "T", resumeID: "v1") }

    /// E20-A5: Screen Time can end the app with no warning; a new process comes back to where the video was.
    @Test func thePositionSurvivesTheAppBeingEndedWhilePlaying() async throws {
        let (url, store) = (try localVideo(), positions())
        let ended = PlayerController(subtitleLoader: { _ in "" }, positions: store)
        ended.load(resumable(url), autoplay: false)
        try await waitUntil { ended.phase == .ready && ended.duration > 30 }
        ended.seek(to: 20)
        #expect(store.position(of: "v1") == 20)

        // No pause and no stop: the first controller is simply gone.
        let next = PlayerController(subtitleLoader: { _ in "" }, positions: store)
        next.load(resumable(url), autoplay: false)
        #expect(next.currentTime == 20)
        try await waitUntil { next.phase == .ready && abs(next.player.currentTime().seconds - 20) < 0.5 }
        next.stop()
        ended.stop()
    }

    @Test func pausingKeepsTheExactPosition() async throws {
        let (url, store) = (try localVideo(), positions())
        let sut = PlayerController(subtitleLoader: { _ in "" }, positions: store)
        sut.load(resumable(url), autoplay: false)
        try await waitUntil { sut.phase == .ready && sut.duration > 30 }
        sut.seek(to: 12)
        sut.seek(to: 14)
        sut.stop()
        #expect(store.position(of: "v1") == 14)
    }

    @Test func anItemWithoutAResumeIDAndPrivateMediaKeepNothing() async throws {
        let (url, store) = (try localVideo(), positions())
        let live = PlayerController(subtitleLoader: { _ in "" }, positions: store)
        live.load(PlaybackItem(url: url, title: "T"), autoplay: false)
        let review = PlayerController(subtitleLoader: { _ in "" }, privateMedia: true, positions: store)
        review.load(resumable(url), autoplay: false)
        for sut in [live, review] {
            try await waitUntil { sut.phase == .ready && sut.duration > 30 }
            sut.seek(to: 20)
            sut.stop()
        }
        #expect(store.position(of: "v1") == nil)
    }

    /// The seek to the kept position is still on its way, so a tick at 0 is not where the person is.
    @Test func aTickBeforeTheResumeLandsIsIgnored() async throws {
        let (url, store) = (try localVideo(), positions())
        store.save(20, duration: 40, of: "v1")
        let sut = PlayerController(subtitleLoader: { _ in "" }, positions: store)
        sut.load(resumable(url), autoplay: true)
        // Nothing has been awaited since load, so the seek cannot have reported back yet.
        sut.applyTime(0)
        #expect(sut.currentTime == 20)
        #expect(store.position(of: "v1") == 20)
        try await waitUntil { sut.phase == .ready && sut.currentTime > 20 }
        sut.stop()
        #expect((store.position(of: "v1") ?? 0) >= 20)
    }

    /// Playing starts at once; the first ticks (at 0, before the seek lands) must not replace the kept position.
    @Test func autoplayResumesWithoutLosingTheKeptPosition() async throws {
        let (url, store) = (try localVideo(), positions())
        store.save(20, duration: 40, of: "v1")
        let player = ManualPlaybackPlayer()
        let sut = PlayerController(subtitleLoader: { _ in "" }, positions: store, player: player)
        sut.load(resumable(url), autoplay: true)
        #expect(player.requestedRate == 1)
        #expect(sut.isResuming)
        sut.applyTime(0)
        #expect(sut.currentTime == 20)
        #expect(store.position(of: "v1") == 20)

        try await waitUntil { sut.phase == .ready && sut.duration > 30 && !sut.isResuming }
        #expect(player.currentTime().seconds == 20)
        sut.applyTime(20.5)
        #expect(sut.currentTime == 20.5)
        #expect(store.position(of: "v1") == 20)
        sut.stop()
        #expect(store.position(of: "v1") == 20.5)
    }

    @Test func pausingWhilePlayingSavesAtOnce() async throws {
        let (url, store) = (try localVideo(), positions())
        let sut = PlayerController(subtitleLoader: { _ in "" }, positions: store)
        sut.load(resumable(url), autoplay: false)
        try await waitUntil { sut.phase == .ready && sut.duration > 30 }
        sut.seek(to: 12)
        sut.play()
        try await waitUntil { sut.isPlaying && sut.currentTime > 12.3 }
        #expect(store.position(of: "v1") == 12)
        sut.pause()
        try await waitUntil { !sut.isPlaying && (store.position(of: "v1") ?? 0) > 12.3 }
        sut.stop()
    }

    @Test func whereThePlayerWasIsNotReportedWhileASeekIsOnItsWay() {
        let controller = PlayerController(subtitleLoader: { _ in "" })
        controller.seek(to: 50)
        let first = controller.seekCount
        controller.applyTime(10)
        #expect(controller.currentTime == 50)
        controller.seek(to: 80)
        // The first one's end is not the second one's
        controller.finishSeek(first)
        controller.applyTime(10)
        #expect(controller.currentTime == 80)
        controller.finishSeek(controller.seekCount)
        controller.applyTime(80.25)
        #expect(controller.currentTime == 80.25)
    }
}
