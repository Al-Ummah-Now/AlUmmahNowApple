import AUNCoreBridge
import AUNDesign
import AUNStudioWidgets
import AUNWidgetParts
import Foundation
import Testing
import os

@testable import AUNStudio

@MainActor
@Suite(.timeLimit(.minutes(2)))
struct StudioWidgetUpdaterTests {
    /// The widgets, the clock and the server of one test.
    @MainActor
    final class Desk {
        var needs: Set<WidgetNeed> = [WidgetNeed(kind: .views)]
        var now = Date(timeIntervalSince1970: 1_797_000_000)
        var reloads = 0
        var wakes: [Date?] = []
        let defaults = UserDefaults(suiteName: "studio-widgets-\(UUID().uuidString)")!
        let store = WidgetSnapshotStore(folder: .temporaryDirectory.appending(path: "studio-widgets-\(UUID().uuidString)"))
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let failure = OSAllocatedUnfairLock<CoreError?>(initialState: nil)
        /// For one channel only.
        let failing = OSAllocatedUnfairLock<[String: CoreError]>(initialState: [:])
        /// Runs while the server is asked.
        let during = OSAllocatedUnfairLock<(@Sendable () async -> Void)?>(initialState: nil)
        /// Held as the app holds its own: the session knows the updater only weakly.
        private var updaters: [StudioWidgetUpdater] = []

        isolated deinit { try? FileManager.default.removeItem(at: store.folder) }

        func updater(_ session: StudioSession) throws -> StudioWidgetUpdater {
            let system = StudioWidgetUpdater.System(
                needs: { [weak self] in self?.needs ?? [] }, reload: { [weak self] in self?.reloads += 1 },
                wake: { [weak self] in self?.wakes.append($0) })
            let server = source
            let made = StudioWidgetUpdater(
                session: session, store: store, system: system, defaults: defaults, language: .en,
                now: { [weak self] in self?.now ?? Date() }, source: { _ in server })
            let updater = try #require(made)
            updaters.append(updater)
            return updater
        }

        private var source: WidgetSource {
            let (asked, failure, failing, during) = (asked, failure, failing, during)
            return WidgetSource(
                stats: { channel, period in
                    asked.withLock { $0.append(channel) }
                    await during.withLock { $0 }?()
                    if let error = failure.withLock({ $0 }) ?? failing.withLock({ $0[channel] }) { throw error }
                    return Self.stats(channel, period)
                },
                days: { channel, period in
                    asked.withLock { $0.append("\(channel) days") }
                    return Self.stats(channel, period)
                },
                top: { _, _, _ in [] }, latest: { _ in nil }, streams: { _ in [] },
                liveState: { _, _ in throw CoreError.notFound }, art: { _ in Data() })
        }

        /// 10 views a day for channel "a", 20 for any other.
        nonisolated static func stats(_ channel: String, _ period: DateInterval) -> ChannelStats {
            let count = Int(period.duration / 86400) + 1
            let days = (0..<count).map { index in
                DailyMetric(
                    date: period.start.addingTimeInterval(Double(index) * 86400).formatted(.iso8601.year().month().day()),
                    views: channel == "a" ? 10 : 20)
            }
            return ChannelStats(totalViews: 100, totalVideos: 2, daily: days)
        }
    }

    /// A person with two channels of their own and one they only moderate.
    static func session() async -> StudioSession {
        let studio = TermsStudioStub(.terms(true))
        await studio.channels([
            StudioChannel(id: "a", name: "A", isMain: true), StudioChannel(id: "b", name: "B"),
            StudioChannel(id: "c", name: "C", role: .moderator, capabilities: ["comment.moderate"]),
        ])
        var services = StudioServices.fixtures(signedIn: true)
        services.studio = studio
        return StudioSession(
            services: services, authenticator: FixtureWebAuthenticator(),
            defaults: UserDefaults(suiteName: "studio-widgets-\(UUID().uuidString)")!)
    }

    /// Signed in, channels read, one reading done.
    private func ready() async throws -> (Desk, StudioSession, StudioWidgetUpdater) {
        let (desk, session) = (Desk(), await Self.session())
        let updater = try desk.updater(session)
        await session.start()
        updater.update(language: .en, themeID: "lantern")
        await updater.refresh()
        return (desk, session, updater)
    }

    @Test func withoutTheSharedFolderThereAreNoWidgets() async {
        let updater = StudioWidgetUpdater(
            session: await Self.session(), store: nil, system: .init(needs: { [] }, reload: {}, wake: { _ in }),
            defaults: .standard)
        #expect(updater == nil)
    }

    @Test func theNumbersOfTheOpenChannelAreSaved() async throws {
        let (desk, session, updater) = try await ready()
        let saved = try #require(desk.store.read())
        #expect(saved.status == .signedIn)
        #expect(saved.themeID == "lantern")
        #expect(saved.currentChannelID == session.channel?.id)
        #expect(saved.channels.map(\.id) == session.channels.map(\.id))
        #expect(saved.channel(nil)?.days?.numbers(.days28)?.total(.views) == 280)
        #expect(saved.channels.map(\.canSeeNumbers) == [true, true, false])
        #expect(desk.asked.withLock { $0 } == ["a"])
        #expect(updater.lastRead == desk.now)
        #expect(desk.reloads > 0)
    }

    @Test func noWidgetsMeansNoRequests() async throws {
        let (desk, session) = (Desk(), await Self.session())
        desk.needs = []
        let updater = try desk.updater(session)
        await session.start()
        await updater.refresh(force: true)
        #expect(desk.asked.withLock { $0 }.isEmpty)
        #expect(updater.hasNoWidgets)
        updater.left()
        #expect(desk.wakes.last == .some(nil))
    }

    @Test func signingOutClearsEverythingAtOnce() async throws {
        let (desk, session, _) = try await ready()
        let reloads = desk.reloads
        session.resetSignedOut()
        let saved = try #require(desk.store.read())
        #expect(saved.status == .signedOut)
        #expect(saved.channels.isEmpty)
        #expect(desk.reloads == reloads + 1)
    }

    @Test func anotherAccountNeverSeesTheNumbersBefore() async throws {
        let (desk, session, _) = try await ready()
        await session.signIn(addingAccount: true)
        #expect(session.account?.id != FixtureAccountService.creator.id)
        let saved = try #require(desk.store.read())
        #expect(saved.status == .signedIn)
        #expect(saved.channels.allSatisfy { $0.days == nil })
    }

    /// The app starts again with the same account: the widgets keep what they show until the next reading.
    @Test func startingAgainKeepsTheNumbers() async throws {
        let (desk, _, _) = try await ready()
        let next = await Self.session()
        let updater = try desk.updater(next)
        await next.start()
        updater.update(language: .ar, themeID: "zujaj")
        #expect(desk.store.read()?.channel(nil)?.days != nil)
        #expect(desk.store.read()?.language == .ar)
        #expect(desk.asked.withLock { $0 } == ["a"])
    }

    /// Numbers that arrive after the account left are dropped.
    @Test func aReadingThatEndsAfterSignOutIsNotSaved() async throws {
        let (desk, session, updater) = try await ready()
        desk.during.withLock { $0 = { await session.resetSignedOut() } }
        await updater.refresh(force: true)
        #expect(desk.asked.withLock { $0 }.count == 2)
        #expect(desk.store.read()?.status == .signedOut)
        #expect(desk.store.read()?.channels.isEmpty == true)
        #expect(!updater.isReading)
    }

    @Test func anEndedSignInClearsTheNumbers() async throws {
        let (desk, _, updater) = try await ready()
        desk.failure.withLock { $0 = .signInRequired }
        await updater.refresh(force: true)
        #expect(desk.store.read()?.status == .signedOut)
        #expect(desk.store.read()?.channels.isEmpty == true)
    }

    @Test func aFailureWaitsLongerEachTimeAndUpdateNowDoesNot() async throws {
        let (desk, _, updater) = try await ready()
        desk.now += 2 * 3600
        desk.failure.withLock { $0 = .offline }
        await updater.refresh()
        #expect(updater.hasFailed)
        #expect(desk.store.read()?.channel(nil)?.days != nil)
        let asked = desk.asked.withLock { $0 }.count
        await updater.refresh()
        #expect(desk.asked.withLock { $0 }.count == asked)
        await updater.refresh(force: true)
        #expect(desk.asked.withLock { $0 }.count == asked + 1)
        #expect((1...8).map(StudioWidgetUpdater.pause) == [60, 120, 240, 480, 960, 1920, 3600, 3600])
        desk.failure.withLock { $0 = nil }
        await updater.refresh(force: true)
        #expect(!updater.hasFailed)
    }

    @Test func theChoiceIsKeptAndCountsAtOnce() async throws {
        let (desk, session, updater) = try await ready()
        #expect(updater.frequency == .balanced)
        #expect(try #require(updater.wait()) == 3600)
        updater.frequency = .nearRealTime
        #expect(try #require(updater.wait()) == 60)
        #expect(desk.store.read()?.frequency == .nearRealTime)
        #expect(try desk.updater(session).frequency == .nearRealTime)
        updater.frequency = .whenOpen
        #expect(updater.wait() == nil)
        updater.left()
        #expect(desk.wakes.last == .some(nil))
    }

    @Test(arguments: [(WidgetFrequency.nearRealTime, 900.0), (.often, 900), (.balanced, 3600), (.seldom, 21600)])
    func inTheBackgroundStudioAsksForItsNextMoment(_ choice: WidgetFrequency, _ seconds: Double) async throws {
        let (desk, _, updater) = try await ready()
        updater.frequency = choice
        updater.left()
        #expect(desk.wakes.last == desk.now.addingTimeInterval(seconds))
    }

    /// Redrawing costs battery: when nothing but the time changed, a quarter of an hour passes first.
    @Test func unchangedNumbersAreDrawnAgainOnlyNowAndThen() async throws {
        let (desk, _, updater) = try await ready()
        let reloads = desk.reloads
        desk.now += 120
        await updater.refresh()
        #expect(desk.asked.withLock { $0 }.last?.hasSuffix("days") == true)
        #expect(desk.reloads == reloads)
        updater.left()
        #expect(desk.reloads == reloads + 1)
        desk.now += StudioWidgetUpdater.redrawEvery
        await updater.refresh()
        #expect(desk.reloads == reloads + 2)
    }

    @Test func anotherChannelIsReadAtOnce() async throws {
        let (desk, session, updater) = try await ready()
        let other = try #require(session.channels.first { $0.id == "b" })
        await session.select(other)
        updater.update(language: .en, themeID: "lantern")
        await updater.refresh()
        #expect(desk.asked.withLock { $0 }.last == other.id)
        #expect(desk.store.read()?.channel(nil)?.id == other.id)
        #expect(desk.store.read()?.channel(nil)?.days != nil)
    }

    @Test func aLinkOpensItsPeriodOnce() async {
        let (session, window) = (await Self.session(), StudioWindowState())
        await window.open(StudioLink(channelID: "c", section: .analytics, period: .days90), in: session)
        #expect(window.takeAnalytics(for: "other") == nil)
        #expect(window.takeAnalytics(for: "c")?.period == .days90)
        #expect(window.takeAnalytics(for: "c") == nil)
        await window.open(StudioLink(channelID: "c", section: .live), in: session)
        #expect(window.linkedAnalytics == nil)
    }
}
