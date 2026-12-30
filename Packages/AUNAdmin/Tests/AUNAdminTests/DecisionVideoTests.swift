import AUNCoreBridge
import AUNDesign
import Foundation
import Testing

@testable import AUNAdmin

/// The video beside a decision: in the private player, asked for only when somebody opens it, and gone with the page.
@MainActor
struct DecisionVideoTests {
    private let clip = [FixtureCatalogService.playableClip].compactMap(\.self)

    private func wait(_ video: DecisionVideo, for state: DecisionVideo.State) async throws {
        for _ in 0..<200 where video.state != state { try await Task.sleep(for: .milliseconds(5)) }
        #expect(video.state == state)
    }

    @Test func aReasonsTimeOpensTheVideoThere() async throws {
        let video = DecisionVideo()
        #expect(video.player.isPrivateMedia)
        #expect(!video.player.player.allowsExternalPlayback)
        video.open(at: 74) { [clip] in clip }
        try await wait(video, for: .open)
        #expect(video.player.currentTime == 74)
        var asked = 0
        video.open(at: 12) {
            asked += 1
            return []
        }
        #expect((asked, video.player.currentTime) == (0, 12))
    }

    /// Two taps ask once, and the later one says where to start.
    @Test func theLastTimeAskedForCounts() async throws {
        let video = DecisionVideo()
        var asked = 0
        let address: @MainActor () async throws -> [URL] = { [clip] in
            asked += 1
            try await Task.sleep(for: .milliseconds(20))
            return clip
        }
        video.open(at: 74, address)
        video.open(at: 30, address)
        try await wait(video, for: .open)
        #expect((asked, video.player.currentTime) == (1, 30))
    }

    @Test func closingLeavesNothingOfTheVideo() async throws {
        let video = DecisionVideo()
        video.open { [clip] in clip }
        try await wait(video, for: .open)
        video.close()
        #expect((video.state, video.player.player.currentItem) == (.closed, nil))
    }

    /// The answer to a page that has gone must not start a video.
    @Test func anAddressThatComesTooLateIsDropped() async throws {
        let video = DecisionVideo()
        video.open { [clip] in
            try? await Task.sleep(for: .milliseconds(20))
            return clip
        }
        video.close()
        try await Task.sleep(for: .milliseconds(60))
        #expect((video.state, video.player.player.currentItem) == (.closed, nil))
    }

    @Test func aVideoThatCannotBeOpenedCanBeTriedAgain() async throws {
        let video = DecisionVideo()
        video.open { throw CoreError.offline }
        try await wait(video, for: .failed)
        video.open { [] }
        try await wait(video, for: .nothing)
    }

    @Test func anAudioTrackSaysWhatItIs() {
        let dub = ReviewTrack(label: "Français", language: "fr", kind: "dub")
        let bare = { (text: String) in text.filter { !"\u{2068}\u{2069}\u{200E}\u{200F}".contains($0) } }
        #expect(bare(AudioTrackCard.line(dub, L10n(.en))) == "Français · French · Dub")
        #expect(bare(AudioTrackCard.line(dub, L10n(.ar))).contains("الفرنسية"))
        // Its name says the language already, and a kind from a later server is left out.
        let english = ReviewTrack(label: "english", language: "en", kind: "later")
        #expect(bare(AudioTrackCard.line(english, L10n(.en))) == "english")
    }

    /// The first copy does not play: the next one goes on from the same moment.
    @Test func aCopyThatDoesNotPlayGivesWayToTheNext() async throws {
        let video = DecisionVideo()
        let missing = URL(filePath: "/nowhere/copy.mp4")
        video.open(at: 2) { [clip] in [missing] + clip }
        for _ in 0..<400 where video.player.phase != .ready { try await Task.sleep(for: .milliseconds(10)) }
        #expect((video.state, video.player.phase) == (.open, .ready))
        #expect((video.player.item?.url, video.player.item?.startAt) == (clip.first, 2))
        video.close()
        video.open { [missing, missing] }
        for _ in 0..<400 where video.player.phase != .failed { try await Task.sleep(for: .milliseconds(10)) }
        #expect(video.player.phase == .failed, "none is left")
    }
}
