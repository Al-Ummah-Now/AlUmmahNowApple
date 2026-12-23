import AUNCoreBridge
import Foundation
import ImageIO
import Testing

@testable import AUNStudioWidgets

struct WidgetReaderTests {
    private let channel = WidgetChannel(id: "a", name: "A")
    private let daily: Set<WidgetNeed> = [
        WidgetNeed(kind: .overview), WidgetNeed(kind: .views, period: .days7), WidgetNeed(kind: .subscribers),
        WidgetNeed(kind: .watchTime),
    ]

    @Test func oneRequestServesEveryWidgetWithDays() async throws {
        try await withStore { store in
            let server = FakeSource()
            let reading = try await WidgetReader(source: server.source, store: store).read(channel, for: daily, now: testNow)
            #expect(server.asked == ["stats"])
            #expect(reading.failure == nil)
            #expect(reading.channel.days?.days.count == 56)
            #expect(reading.channel.days?.numbers(.days7)?.previous?.count == 7)
            #expect(reading.channel.days?.averageViews == 1250)
        }
    }

    @Test func withinTheHourOnlyTheLastTwoDaysAreRead() async throws {
        try await withStore { store in
            let server = FakeSource()
            let reader = WidgetReader(source: server.source, store: store)
            let first = try await reader.read(channel, for: daily, now: testNow)
            let later = testNow.addingTimeInterval(60)
            let second = try await reader.read(first.channel, for: daily, now: later)
            #expect(server.asked == ["stats", "days"])
            #expect(second.channel.days?.readAt == later)
            #expect(second.channel.days?.readWholeAt == testNow)
            _ = try await reader.read(second.channel, for: daily, now: testNow.addingTimeInterval(3601))
            _ = try await reader.read(second.channel, for: daily, everything: true, now: later)
            // A longer period than before needs its own days.
            _ = try await reader.read(second.channel, for: [WidgetNeed(kind: .views, period: .days90)], now: later)
            #expect(server.asked == ["stats", "days", "stats", "stats", "stats"])
        }
    }

    @Test func onlyWhatIsPlacedIsRead() async throws {
        try await withStore { store in
            let server = FakeSource()
            let reader = WidgetReader(source: server.source, store: store)
            _ = try await reader.read(channel, for: [WidgetNeed(kind: .live)], now: testNow)
            #expect(server.asked == ["streams"])
            _ = try await reader.read(channel, for: [WidgetNeed(kind: .topVideos)], now: testNow)
            #expect(server.asked == ["streams", "top"])
            _ = try await reader.read(channel, for: [WidgetNeed(kind: .audience)], now: testNow)
            #expect(server.asked == ["streams", "top", "days"])
        }
    }

    @Test func rankingsAndAudienceWaitAQuarterOfAnHour() async throws {
        try await withStore { store in
            let server = FakeSource()
            let reader = WidgetReader(source: server.source, store: store)
            let needs: Set<WidgetNeed> = [WidgetNeed(kind: .topVideos), WidgetNeed(kind: .audience)]
            let first = try await reader.read(channel, for: needs, now: testNow)
            #expect(first.channel.top[28]?.videos.first?.views == 50)
            #expect(first.channel.audience[28]?.countries.map(\.key) == ["EG", "SA"])
            _ = try await reader.read(first.channel, for: needs, now: testNow.addingTimeInterval(14 * 60))
            #expect(server.asked.count == 2)
            _ = try await reader.read(first.channel, for: needs, now: testNow.addingTimeInterval(15 * 60))
            #expect(server.asked.count == 4)
        }
    }

    @Test func aFailureKeepsTheLastNumbersAndTheirTime() async throws {
        try await withStore { store in
            let server = FakeSource()
            let reader = WidgetReader(source: server.source, store: store)
            let needs = daily.union([WidgetNeed(kind: .latest)])
            let first = try await reader.read(channel, for: needs, now: testNow)
            server.set { $0.failures = ["days": .offline] }
            let later = testNow.addingTimeInterval(120)
            let second = try await reader.read(first.channel, for: needs, now: later)
            #expect(second.failure as? CoreError == .offline)
            #expect(second.channel.days == first.channel.days)
            #expect(second.channel.latest?.readAt == later)
        }
    }

    @Test(arguments: [CoreError.forbidden, .featureOff]) func aRefusalTakesTheNumbersAway(_ error: CoreError) async throws {
        try await withStore { store in
            let server = FakeSource()
            let reader = WidgetReader(source: server.source, store: store)
            let needs = daily.union([WidgetNeed(kind: .live)])
            let first = try await reader.read(channel, for: needs, now: testNow)
            server.set { $0.failures = ["days": error] }
            let second = try await reader.read(first.channel, for: needs, now: testNow.addingTimeInterval(60))
            #expect(second.failure == nil)
            #expect(!second.channel.canSeeNumbers)
            #expect(second.channel.days == nil)
            #expect(second.channel.live != nil)
        }
    }

    @Test func anEndedSignInStopsTheReading() async throws {
        try await withStore { store in
            let server = FakeSource()
            server.set { $0.failures = ["stats": .signInRequired] }
            let reader = WidgetReader(source: server.source, store: store)
            await #expect(throws: CoreError.signInRequired) {
                _ = try await reader.read(channel, for: daily.union([WidgetNeed(kind: .topVideos)]), now: testNow)
            }
            #expect(server.asked == ["stats"])
        }
    }

    @Test func nothingIsAskedWithoutTheRight() async throws {
        try await withStore { store in
            let server = FakeSource()
            let locked = WidgetChannel(id: "a", name: "A", canSeeNumbers: false, canSeeLive: false)
            let all = Set(StudioWidgetKind.allCases.map { WidgetNeed(kind: $0) })
            _ = try await WidgetReader(source: server.source, store: store).read(locked, for: all, now: testNow)
            #expect(server.asked.isEmpty)
        }
    }

    @Test func liveShowsTheStreamOnAirAndTheNextOnes() async throws {
        try await withStore { store in
            let server = FakeSource()
            let starts = (1...4).map { testNow.addingTimeInterval(Double($0) * 3600) }
            server.set { state in
                state.streams =
                    [
                        StudioLiveStream(id: "on", title: "On air", status: .live, startedAt: testNow.addingTimeInterval(-600)),
                        StudioLiveStream(
                            id: "past", title: "Late", status: .scheduled, scheduledStart: testNow.addingTimeInterval(-60)),
                    ]
                    + starts.reversed().map {
                        StudioLiveStream(id: "\($0)", title: "Next", status: .scheduled, scheduledStart: $0)
                    }
            }
            let reader = WidgetReader(source: server.source, store: store)
            let live = try #require(try await reader.read(channel, for: [WidgetNeed(kind: .live)], now: testNow).channel.live)
            #expect(live.onAir?.viewers == 12)
            #expect(live.onAir?.startedAt == testNow.addingTimeInterval(-600))
            #expect(live.upcoming.map(\.starts) == Array(starts.prefix(3)))
            #expect(live.isCurrent(at: testNow.addingTimeInterval(29 * 60)))
            #expect(!live.isCurrent(at: testNow.addingTimeInterval(30 * 60)))
        }
    }

    @Test func aThumbnailIsSavedSmallAndOnce() async throws {
        try await withStore { store in
            let server = FakeSource()
            let reader = WidgetReader(source: server.source, store: store)
            let needs: Set<WidgetNeed> = [WidgetNeed(kind: .latest)]
            let first = try await reader.read(channel, for: needs, now: testNow)
            let name = try #require(first.channel.latest?.video?.art)
            #expect(!name.contains("example"))
            let source = try #require(CGImageSourceCreateWithURL(store.artURL(name) as CFURL, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect((image.width, image.height) == (640, 360))
            _ = try await reader.read(first.channel, for: needs, now: testNow.addingTimeInterval(60))
            #expect(server.asked.filter { $0 == "art" }.count == 1)
        }
    }
}

struct WidgetSnapshotStoreTests {
    @Test func aChannelsPictureIsSavedSmallAndKept() async throws {
        try await withStore { store in
            let url = try #require(URL(string: "https://example.com/avatar.jpg"))
            #expect(store.savedArt(url) == nil)
            await WidgetReader(source: FakeSource().source, store: store).savePicture(url)
            let name = try #require(store.savedArt(url))
            let source = try #require(CGImageSourceCreateWithURL(store.artURL(name) as CFURL, nil))
            #expect(try #require(CGImageSourceCreateImageAtIndex(source, 0, nil)).width == 160)
            var channel = WidgetChannel(id: "a", name: "A")
            channel.picture = name
            try store.write(testSnapshot([channel]))
            #expect(store.savedArt(url) == name)
            try store.write(testSnapshot([]))
            #expect(store.savedArt(url) == nil)
        }
    }

    @Test func whatIsWrittenIsRead() async throws {
        try await withStore { store in
            #expect(store.read() == nil)
            let snapshot = WidgetSamples.snapshot(language: .ar, now: testNow)
            try store.write(snapshot)
            #expect(store.read() == snapshot)
        }
    }

    @Test func clearingLeavesNoNumberAndNoPicture() async throws {
        try await withStore { store in
            #expect(try store.saveArt(testPicture(width: 40, height: 40), name: "a.jpg"))
            try store.write(WidgetSamples.snapshot(now: testNow))
            var empty = testSnapshot([])
            empty.status = .signedOut
            try store.clear(leaving: empty)
            #expect(store.read() == empty)
            #expect(try FileManager.default.contentsOfDirectory(atPath: store.folder.path) == ["snapshot.json"])
        }
    }

    @Test func picturesNothingShowsAreDeleted() async throws {
        try await withStore { store in
            for name in ["kept.jpg", "old.jpg"] { #expect(try store.saveArt(testPicture(width: 40, height: 40), name: name)) }
            var channel = WidgetChannel(id: "a", name: "A")
            channel.latest = WidgetLatest(readAt: testNow, video: WidgetVideo(id: "v", title: "V", views: 1, art: "kept.jpg"))
            try store.write(testSnapshot([channel]))
            #expect(store.hasArt("kept.jpg"))
            #expect(!store.hasArt("old.jpg"))
        }
    }

    @Test func anUnknownVersionOrDamagedFileIsNoFile() async throws {
        try await withStore { store in
            var newer = testSnapshot([])
            newer.version = WidgetSnapshot.currentVersion + 1
            try store.write(newer)
            #expect(store.read() == nil)
            try Data("{".utf8).write(to: store.folder.appending(path: "snapshot.json"))
            #expect(store.read() == nil)
            #expect(try !store.saveArt(Data("no picture".utf8), name: "x.jpg"))
        }
    }

    /// The file holds nothing that could sign anyone in or say who they are.
    @Test func theFileHasOnlyNumbersAndPublicNames() async throws {
        try await withStore { store in
            try store.write(WidgetSamples.snapshot(now: testNow))
            let text = try String(contentsOf: store.folder.appending(path: "snapshot.json"), encoding: .utf8).lowercased()
            for word in ["token", "bearer", "email", "account", "@"] { #expect(!text.contains(word), "\(word)") }
        }
    }

    @Test func timesDoNotCountAsAChange() {
        var later = WidgetSamples.snapshot(now: testNow)
        later.channels[0].days?.readAt = testNow.addingTimeInterval(60)
        later.channels[0].top[28]?.readAt = testNow.addingTimeInterval(60)
        #expect(later != WidgetSamples.snapshot(now: testNow))
        #expect(later.withoutTimes == WidgetSamples.snapshot(now: testNow).withoutTimes)
    }
}
