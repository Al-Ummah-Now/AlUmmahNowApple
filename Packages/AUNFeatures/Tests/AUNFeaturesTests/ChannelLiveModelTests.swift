import AUNCoreBridge
import Foundation
import Testing

@testable import AUNFeatures

@MainActor struct ChannelLiveModelTests {
    private let clock = TestClock()

    private func model(_ live: StubLive) -> ChannelLiveModel {
        let clock = clock
        return ChannelLiveModel(channelID: "c", live: live, now: { clock.now })
    }

    private func soon(_ id: String, hours: Double?, status: LiveStatus = .scheduled) -> LiveStream {
        LiveStream(
            id: id, title: id, status: status, channelID: "c",
            scheduledStart: hours.map { clock.now.addingTimeInterval($0 * 3600) })
    }

    private func over(_ id: String, hoursAgo: Double, recorded: Bool = true) -> LiveStream {
        LiveStream(
            id: id, title: id, status: .ended, channelID: "c", endedAt: clock.now.addingTimeInterval(-hoursAgo * 3600),
            hasRecording: recorded)
    }

    private let onAir = LiveStream(id: "on", title: "on", status: .live, channelID: "c")

    @Test func ordersComingSoonestFirstAndLeavesOutWhatNeverStarted() async {
        let live = StubLive()
        await live.set(pages: [ChannelStreamsPage(streams: [onAir])], of: .live)
        await live.set(
            pages: [
                ChannelStreamsPage(streams: [
                    soon("late", hours: 9), soon("gone", hours: -7), soon("first", hours: 1), soon("any", hours: nil),
                    soon("due", hours: -5), soon("off", hours: 2, status: .cancelled),
                ])
            ], of: .scheduled)
        await live.set(
            pages: [
                ChannelStreamsPage(streams: [
                    over("old", hoursAgo: 50), over("bare", hoursAgo: 1, recorded: false), over("new", hoursAgo: 2),
                ])
            ], of: .ended)
        let model = model(live)
        await model.load()
        #expect(model.onAir.map(\.id) == ["on"])
        #expect(model.upcoming.map(\.id) == ["due", "first", "late", "any"])
        #expect(model.past.map(\.id) == ["new", "old"])
        #expect(!model.isEmpty && !model.hasFailed)
    }

    @Test func aStreamThatEndsLeavesAndTheQuietReadAsksOnlyForWhatIsOnAir() async {
        let live = StubLive()
        await live.set(pages: [ChannelStreamsPage(streams: [onAir])], of: .live)
        let model = model(live)
        await model.load()
        #expect(await live.channelReads.count == 3)
        await model.refresh()
        #expect(await live.channelReads.count == 4)
        await live.set(pages: [ChannelStreamsPage(streams: [])], of: .live)
        await live.set(pages: [ChannelStreamsPage(streams: [over("on", hoursAgo: 0)])], of: .ended)
        await model.refresh()
        #expect(model.onAir.isEmpty)
        #expect(model.past.map(\.id) == ["on"])
    }

    @Test func liveSwitchedOffIsQuietAndAFailureIsSaidUntilARetryWorks() async {
        let live = StubLive()
        for status in [LiveStatus.live, .scheduled, .ended] { await live.fail(status, with: CoreError.featureOff) }
        let off = model(live)
        await off.load()
        #expect(off.isEmpty && !off.hasFailed)

        await live.fail(.live, with: CoreError.offline)
        let failing = model(live)
        await failing.load()
        #expect(failing.hasFailed)
        await live.fail(.live, with: nil)
        await live.set(pages: [ChannelStreamsPage(streams: [onAir])], of: .live)
        await failing.load()
        #expect(!failing.hasFailed && failing.onAir.map(\.id) == ["on"])
        // A later failure keeps what is on screen
        await live.fail(.live, with: CoreError.offline)
        await failing.refresh()
        #expect(!failing.hasFailed && failing.onAir.map(\.id) == ["on"])
    }
}
