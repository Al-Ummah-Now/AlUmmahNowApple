import AUNCoreBridge
import Foundation
import Testing

@testable import AUNFeatures

private func short(_ id: String, channel: String = "c") -> Video {
    var video = Video(id: id, title: id, channelID: channel, channelName: channel)
    video.isShort = true
    return video
}

/// The newest Shorts after any one: always `latest`.
private struct LatestShorts: ShortsServing {
    var latest: [Video] = []

    func shorts(after: String?, limit: Int) async throws -> ShortsPage { ShortsPage(items: latest, next: nil) }
}

/// All Shorts from the newest: `new`, `a`, then `old`. After any other one nothing follows.
private struct PublicShorts: ShortsServing {
    func shorts(after: String?, limit: Int) async throws -> ShortsPage {
        switch after {
        case nil: ShortsPage(items: [short("new"), short("a")], next: "a")
        case "a": ShortsPage(items: [short("old")], next: nil)
        default: ShortsPage(items: [], next: nil)
        }
    }
}

private struct OneVideo: CatalogServicing {
    let video: Video

    func homeRails(limit: Int) async throws -> [HomeRail] { [] }
    func video(id: String) async throws -> Video { video }
    func subtitles(videoID: String) async throws -> [SubtitleTrack] { [] }
    func chapters(videoID: String) async throws -> [Chapter] { [] }
    func subtitleText(url: URL) async throws -> String { "" }
}

@MainActor @Suite struct ShortsPlayerTests {
    @Test func aCardOfAShortLeadsToTheTallPlayerAndAnyOtherToItsPage() {
        #expect(ViewerDestination(short("s1")) == .short(ShortsQueue(short("s1"))))
        #expect(ViewerDestination(Video(id: "v1", title: "V")) == .video("v1"))

        var opened: [ViewerDestination] = []
        var videos: [String] = []
        let open: OpenViewerDestination? = OpenViewerDestination { opened.append($0) }
        open(short("s1"), video: { videos.append($0) })
        open(Video(id: "v1", title: "V"), video: { videos.append($0) })
        #expect(opened == [.short(ShortsQueue(short("s1")))])
        #expect(videos == ["v1"])
    }

    @Test func theNormalPageHandsAShortOverAndPlaysNothing() async {
        let model = WatchViewModel(videoID: "s1", catalog: OneVideo(video: short("s1")))
        var handed: String?
        await model.load(language: .en, openShort: { handed = $0.id })
        #expect(handed == "s1")
        #expect(model.player.item == nil)
    }

    /// A playlist goes on inside itself, then through the Shorts after the opened one.
    @Test func aListGoesOnInsideItselfFirst() async throws {
        let queue = try #require(ShortsQueue([short("a"), short("b"), short("c")], openedID: "b", source: .list))
        let feed = ShortsFeedModel(service: LatestShorts(latest: [short("a"), short("n")]), queue: queue, isShown: { _ in true })
        await feed.fill()
        var seen: [String?] = []
        for _ in 0..<4 {
            seen.append(feed.current?.id)
            feed.next()
        }
        #expect(seen == ["b", "c", "n", "n"])
    }

    /// After a channel's last Short all Shorts follow, from the newest one and without the ones already there.
    @Test func afterAChannelComesThePublicListFromTheNewest() async throws {
        let queue = try #require(
            ShortsQueue([short("a"), short("b"), short("c")], openedID: "b", source: .channel(id: "c", rest: .none)))
        let feed = ShortsFeedModel(service: PublicShorts(), queue: queue, isShown: { _ in true })
        var seen: [String?] = []
        for _ in 0..<5 {
            await feed.fill()
            seen.append(feed.current?.id)
            feed.next()
        }
        #expect(seen == ["b", "c", "new", "old", "old"])
    }

    @Test func blockingTheChannelOnScreenGoesOnToTheNextOther() throws {
        var blocked: Set<String> = []
        let list = [short("a", channel: "x"), short("b"), short("c"), short("d", channel: "y")]
        let feed = ShortsFeedModel(
            service: LatestShorts(), queue: try #require(ShortsQueue(list, openedID: "b")),
            isShown: { !blocked.contains($0.channelID ?? "") })
        feed.leaveBlocked()
        #expect(feed.current?.id == "b", "nothing is blocked")
        blocked = ["c"]
        feed.leaveBlocked()
        #expect(feed.current?.id == "d")
        blocked = ["c", "y"]
        feed.leaveBlocked()
        #expect(feed.current?.id == "a", "none after it: back to the last one")
        blocked = ["c", "x", "y"]
        feed.leaveBlocked()
        #expect(feed.current == nil)
    }

    /// A link brings only the id: its channel is known once the Short is read.
    @Test func whatTheShortSaysIsKept() {
        let feed = ShortsFeedModel(
            service: LatestShorts(), queue: ShortsQueue(id: "s1"), isShown: { $0.channelID != "blocked" })
        #expect(feed.visible.count == 1)
        feed.learn(short("s1", channel: "blocked"))
        #expect(feed.visible.isEmpty)
    }

    @Test func moreHoldsWhatAppliesInOneOrder() {
        #expect(
            ShortChoice.list(isOwn: false, hasChannel: true, hasCaptions: true, canSave: true, qualities: 3)
                == [.report, .block, .captions, .save, .quality])
        #expect(
            ShortChoice.list(isOwn: false, hasChannel: true, hasCaptions: false, canSave: false, qualities: 1)
                == [.report, .block])
        #expect(ShortChoice.list(isOwn: true, hasChannel: true, hasCaptions: false, canSave: true, qualities: 0) == [.save])
    }
}
