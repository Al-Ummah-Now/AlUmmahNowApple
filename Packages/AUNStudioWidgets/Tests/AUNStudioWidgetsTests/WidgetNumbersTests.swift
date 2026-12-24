import AUNCoreBridge
import AUNDesign
import Foundation
import SwiftUI
import Testing

@testable import AUNStudioWidgets
@testable import AUNWidgetParts

struct WidgetNumbersTests {
    private func days(_ count: Int) -> WidgetDays {
        WidgetDays(ChannelStats(totalViews: 1000, totalVideos: 3, daily: testDays(count)), readAt: testNow)
    }

    /// The Analytics page reads the period and the one before it apart; the widget cuts both from one answer.
    @Test(arguments: WidgetNeed.periods) func aPeriodHasTheAnalyticsPagesNumbers(_ period: AnalyticsRange) throws {
        let ranges = period.periods(now: testNow)
        let all = testDays(period.rawValue * 2)
        func page(_ range: DateInterval) -> ChannelStats {
            ChannelStats(
                totalViews: 0,
                daily: all.filter { day in
                    guard let start = WidgetDay(date: day.date, views: 0).start else { return false }
                    return start >= range.start && start <= range.end
                })
        }
        let (now, before) = (page(ranges.current), page(ranges.previous))
        let numbers = try #require(WidgetDays(ChannelStats(totalViews: 0, daily: all), readAt: testNow).numbers(period))
        #expect(numbers.days.count == period.rawValue)
        #expect(numbers.total(.views) == Double(now.periodViews))
        #expect(numbers.total(.subscribers) == Double(now.periodSubscribers))
        #expect(numbers.total(.watchTime) == now.watchTime)
        #expect(numbers.change(.views) == periodChange(Double(now.periodViews), Double(before.periodViews)))
        #expect(numbers.change(.watchTime) == periodChange(now.watchTime, before.watchTime))
    }

    @Test func withoutTheDaysBeforeThereIsNoChange() throws {
        let numbers = try #require(days(10).numbers(.days7))
        #expect(numbers.previous == nil)
        #expect(numbers.change(.views) == nil)
        #expect(days(6).numbers(.days7) == nil)
    }

    @Test func bestDayAverageAndAverageView() throws {
        let numbers = try #require(days(14).numbers(.days7))
        #expect(numbers.best(.views)?.views == 14)
        #expect(numbers.average(.views) == 11)
        #expect(numbers.averageView == 60)
        let empty = WidgetNumbers(period: .days7, days: [WidgetDay(date: "2026-12-11", views: 0)], previous: nil)
        #expect(empty.best(.views) == nil)
        #expect(empty.averageView == nil)
    }

    @Test func weekdaysLeaveOutTheDayStillCounted() throws {
        let numbers = try #require(days(28).numbers(.days28))
        let weekdays = numbers.weekdays(.views, now: testNow, firstWeekday: 7)
        #expect(weekdays.map(\.weekday) == [7, 1, 2, 3, 4, 5, 6])
        // Views 1…28, the 28th today (a Friday): the other Fridays had 7, 14 and 21.
        #expect(weekdays.last?.average == 14)
    }

    @Test func recentDaysReplaceTheStoredOnes() throws {
        let stored = days(14)
        var recent = testDays(2)
        recent[0].views = 100
        recent[1].views = 200
        let merged = try #require(
            stored.merging(ChannelStats(totalViews: 0, totalVideos: 4, totalSubscribers: 9, daily: recent), readAt: testNow))
        #expect(merged.days.count == 14)
        #expect(merged.days.suffix(2).map(\.views) == [100, 200])
        #expect(merged.days.dropLast(2).map(\.views) == Array(1...12))
        #expect(merged.subscribers == 9)
        #expect(merged.averageViews == stored.averageViews)
    }

    /// Three days without a reading: the last two would leave a hole, so everything is read again.
    @Test func recentDaysNeverLeaveAGap() {
        let later = testNow.addingTimeInterval(3 * 86400)
        #expect(days(14).merging(ChannelStats(totalViews: 0, daily: testDays(2, now: later)), readAt: later) == nil)
        let next = testNow.addingTimeInterval(86400)
        #expect(days(14).merging(ChannelStats(totalViews: 0, daily: testDays(2, now: next)), readAt: next)?.days.count == 14)
    }
}

struct WidgetStateTests {
    private let full = WidgetSamples.channel(L10n(.en), onAir: true, now: testNow)

    @Test(arguments: StudioWidgetKind.allCases) func everyWidgetHasNumbersAndEveryReasonForNone(_ kind: StudioWidgetKind) {
        let need = WidgetNeed(kind: kind)
        #expect(WidgetState.of(nil, need: need) == .neverOpened)
        var out = testSnapshot([])
        #expect(WidgetState.of(out, need: need) == .noChannel)
        out.status = .signedOut
        #expect(WidgetState.of(out, need: need) == .signedOut)
        #expect(WidgetState.of(testSnapshot([full]), need: need) == .ready(full))
        #expect(WidgetState.of(testSnapshot([full]), need: WidgetNeed(kind: kind, channelID: "gone")) == .channelGone)
        #expect(WidgetState.of(testSnapshot([WidgetChannel(id: "a", name: "A")]), need: need) == .waiting)
        let locked = WidgetChannel(id: "a", name: "A", canSeeNumbers: false, canSeeLive: false)
        #expect(WidgetState.of(testSnapshot([locked]), need: need) == .noAccess)
    }

    @Test func aChannelWithoutVideosSaysSo() {
        var channel = full
        channel.days?.videos = 0
        channel.latest?.video = nil
        #expect(WidgetState.of(testSnapshot([channel]), need: WidgetNeed(kind: .views)) == .noVideos)
        #expect(WidgetState.of(testSnapshot([channel]), need: WidgetNeed(kind: .latest)) == .noVideos)
    }

    @Test func withoutAChannelOfItsOwnAWidgetFollowsStudio() {
        let (a, b) = (WidgetChannel(id: "a", name: "A"), WidgetChannel(id: "b", name: "B"))
        #expect(testSnapshot([a, b], current: "b").channel(nil)?.id == "b")
        #expect(testSnapshot([a, b]).channel(nil)?.id == "a")
        #expect(testSnapshot([a, b], current: "b").channel("a")?.id == "a")
    }

    @Test(arguments: StudioWidgetKind.allCases) func aTapOpensThePageWithTheSameNumbers(_ kind: StudioWidgetKind) throws {
        let snapshot = testSnapshot([full])
        let url = try #require(WidgetNeed(kind: kind, period: .days90).link(snapshot))
        guard case .studio(let link) = AppLink.parse(url) else {
            Issue.record("\(url) does not open Studio")
            return
        }
        #expect(link.channelID == full.id)
        switch kind {
        case .live: #expect(link.section == .live)
        case .latest: #expect(link.videoID == full.latest?.video?.id)
        default:
            #expect(link.section == .analytics)
            #expect(link.period == .days90)
        }
    }

    @Test func aWidgetChangesAtTheMomentsThatMatter() {
        var snapshot = testSnapshot([full])
        snapshot.frequency = .balanced
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let views = WidgetMoments.dates(WidgetNeed(kind: .views), snapshot: snapshot, now: testNow, calendar: calendar)
        #expect(views.first == testNow)
        #expect(views.contains(testNow.addingTimeInterval(3 * 3600 + 1)))
        #expect(views.contains(testNow.addingTimeInterval(12 * 3600)))
        let live = WidgetMoments.dates(WidgetNeed(kind: .live), snapshot: snapshot, now: testNow, calendar: calendar)
        #expect(live.contains(testNow.addingTimeInterval(WidgetLive.currentFor)))
        #expect(live.contains(full.live!.upcoming[0].starts))
        #expect(WidgetMoments.dates(WidgetNeed(kind: .views), snapshot: nil, now: testNow) == [testNow])
    }
}

struct WidgetDrawingTests {
    @Test func theUnitIsSetApartFromTheNumber() {
        #expect(WidgetFigure.parts("12.4K") == [.init(text: "12.4", isUnit: false), .init(text: "K", isUnit: true)])
        #expect(WidgetFigure.parts("١٢٫٤ ألف") == [.init(text: "١٢٫٤", isUnit: false), .init(text: " ألف", isUnit: true)])
        #expect(WidgetFigure.parts("ألفان") == [.init(text: "ألفان", isUnit: false)])
    }

    @Test func timeRunsFromTheRightInArabic() {
        let size = CGSize(width: 100, height: 50)
        let english = WidgetPlot(values: [1, 2, 3], top: 3, size: size, rtl: false)
        let arabic = WidgetPlot(values: [1, 2, 3], top: 3, size: size, rtl: true)
        for (left, right) in zip(english.points([1, 2, 3]), arabic.points([1, 2, 3])) {
            #expect(abs(left.x + right.x - 100) < 0.001)
            #expect(left.y == right.y)
        }
        #expect(english.bar(0).midX < english.bar(2).midX)
        #expect(arabic.bar(0).midX > arabic.bar(2).midX)
    }

    /// The smooth line may not show a day higher or lower than it was.
    @Test func theCurveStaysBetweenTheDays() {
        let points = [0, 40, 38, 5, 5, 49, 0].enumerated().map { CGPoint(x: Double($0.offset) * 10, y: Double($0.element)) }
        let path = WidgetCurve.path(points)
        #expect(path.boundingRect.minY >= -0.001)
        #expect(path.boundingRect.maxY <= 49.001)
    }

    @Test func aDayWithViewsNeverLooksEmpty() {
        let plot = WidgetPlot(values: [0, 1, 10_000], top: 10_000, size: CGSize(width: 90, height: 40), rtl: false)
        #expect(plot.bar(0).height == 0)
        #expect(plot.bar(1).height == 2)
    }

    @Test(arguments: AppLanguage.allCases, StudioWidgetKind.allCases)
    func aScreenReaderHearsNameChannelAndTime(_ language: AppLanguage, _ kind: StudioWidgetKind) throws {
        let l10n = L10n(language)
        let snapshot = WidgetSamples.snapshot(language: language, now: testNow)
        let channel = snapshot.channels[0]
        let context = WidgetContext(
            kind: kind, period: .days28, channel: channel, snapshot: snapshot, now: testNow, l10n: l10n, art: { _ in nil })
        let text = WidgetSpeech.text(context)
        #expect(text.contains(l10n("widget.\(kind.name).title")))
        #expect(text.contains(channel.name))
        #expect(text.contains(context.freshness))
        #expect(!text.contains("⟦"))
        if language == .ar { #expect(text.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789")) == nil) }
    }

    @Test func theSampleChannelsDiffer() {
        let snapshot = WidgetSamples.snapshot(several: true, now: testNow)
        #expect(!WidgetSamples.snapshot(now: testNow).hasSeveralChannels)
        #expect(snapshot.hasSeveralChannels)
        #expect(Set(snapshot.channels.map(\.name)).count == 2)
        #expect(Set(snapshot.channels.map { $0.days?.numbers(.days28)?.total(.views) }).count == 2)
        #expect(snapshot.channels.allSatisfy { $0.days?.days.allSatisfy { $0.views > 0 } == true })
    }
}
