import AUNCoreBridge
import AUNStudioWidgets
import Foundation
import Testing
import os

@testable import AUNStudio

/// Several widgets, each with a channel of its own.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct StudioWidgetChannelsTests {
    typealias Desk = StudioWidgetUpdaterTests.Desk
    private let viewsOfA = WidgetNeed(kind: .views, channelID: "a")
    private let viewsOfB = WidgetNeed(kind: .views, channelID: "b")

    /// Views of A beside Views of B, both read once.
    private func ready(_ needs: Set<WidgetNeed>? = nil) async throws -> (Desk, StudioSession, StudioWidgetUpdater) {
        let (desk, session) = (Desk(), await StudioWidgetUpdaterTests.session())
        desk.needs = needs ?? [viewsOfA, viewsOfB]
        let updater = try desk.updater(session)
        await session.start()
        updater.update(language: .en, themeID: "lantern")
        desk.reloads = 0
        await updater.refresh()
        return (desk, session, updater)
    }

    private func views(_ desk: Desk, _ channel: String) -> Double? {
        desk.store.read()?.channel(channel)?.days?.numbers(.days28)?.total(.views)
    }

    private func asked(_ desk: Desk) -> [String] { desk.asked.withLock { $0 } }

    @Test func twoChannelsSideBySideNeverMix() async throws {
        let (desk, _, updater) = try await ready()
        #expect(views(desk, "a") == 280)
        #expect(views(desk, "b") == 560)
        let saved = desk.store.read()
        for (need, id) in [(viewsOfA, "a"), (viewsOfB, "b")] {
            guard case .ready(let channel) = WidgetState.of(saved, need: need) else {
                Issue.record("no numbers for \(id)")
                continue
            }
            #expect(channel.id == id)
            #expect(need.link(saved)?.absoluteString.contains(id) == true)
        }
        #expect(!updater.hasFailed)
        #expect(updater.hasSeveralChannels)
    }

    @Test func allWidgetsOfAChannelShareOneRequest() async throws {
        let (desk, _, _) = try await ready([
            viewsOfA, WidgetNeed(kind: .overview, channelID: "a", period: .days7),
            WidgetNeed(kind: .watchTime, channelID: "a", period: .days90), WidgetNeed(kind: .subscribers), viewsOfB,
        ])
        #expect(asked(desk) == ["a", "b"])
        // Both channels' new numbers are drawn in one go.
        #expect(desk.reloads == 1)
    }

    @Test func aChannelNoWidgetShowsIsNotAskedFor() async throws {
        let (desk, _, _) = try await ready([viewsOfB])
        #expect(asked(desk) == ["b"])
        #expect(views(desk, "a") == nil)
    }

    @Test func channelsAreReadOneAfterTheOther() async throws {
        let (desk, _, updater) = try await ready()
        let running = OSAllocatedUnfairLock(initialState: (now: 0, most: 0))
        desk.during.withLock {
            $0 = {
                running.withLock {
                    $0.now += 1; $0.most = max($0.most, $0.now)
                }
                await Task.yield()
                running.withLock { $0.now -= 1 }
            }
        }
        await updater.refresh(force: true)
        #expect(asked(desk) == ["a", "b", "a", "b"])
        #expect(running.withLock { $0.most } == 1)
    }

    @Test func oneFailingChannelHoldsUpNoOther() async throws {
        let (desk, _, updater) = try await ready()
        desk.failing.withLock { $0 = ["a": .offline] }
        for _ in 0..<3 { await updater.refresh(force: true) }
        #expect(updater.hasFailed)
        #expect(views(desk, "a") == 280)
        let before = asked(desk).count
        desk.now += 120
        await updater.refresh()
        // A waits four minutes after its third failure; B is as fresh as ever.
        #expect(asked(desk).dropFirst(before) == ["b days"])
        #expect(desk.store.read()?.channel("b")?.days?.readAt == desk.now)
        #expect(desk.store.read()?.channel("a")?.days?.readAt == desk.now - 120)
        #expect(try #require(updater.wait()) == 120)
        desk.failing.withLock { $0 = [:] }
        desk.now += 120
        await updater.refresh()
        #expect(!updater.hasFailed)
        #expect(updater.lastRead == desk.now)
    }

    @Test func aRefusalEmptiesOnlyItsOwnWidgets() async throws {
        let (desk, _, updater) = try await ready()
        desk.failing.withLock { $0 = ["b": .forbidden] }
        await updater.refresh(force: true)
        let saved = desk.store.read()
        #expect(WidgetState.of(saved, need: viewsOfB) == .noAccess)
        #expect(saved?.channel("b")?.days == nil)
        #expect(views(desk, "a") == 280)
        #expect(!updater.hasFailed)
    }

    @Test func aRemovedChannelIsGoneOnlyForItsOwnWidgets() async throws {
        let gone = WidgetNeed(kind: .views, channelID: "gone")
        let (desk, _, updater) = try await ready([viewsOfA, gone])
        #expect(asked(desk) == ["a"])
        #expect(WidgetState.of(desk.store.read(), need: gone) == .channelGone)
        #expect(views(desk, "a") == 280)
        #expect(!updater.hasFailed)
    }

    @Test func anotherAccountClearsEveryChannel() async throws {
        let (desk, session, _) = try await ready()
        await session.signIn(addingAccount: true)
        #expect(session.account?.id != FixtureAccountService.creator.id)
        #expect(desk.store.read()?.channels.contains { $0.days != nil } == false)
        session.resetSignedOut()
        #expect(desk.store.read()?.channels.isEmpty == true)
    }

    @Test func aNewWidgetIsReadAtOnce() async throws {
        let (desk, _, updater) = try await ready([viewsOfA])
        desk.needs.insert(viewsOfB)
        await updater.refresh()
        #expect(asked(desk) == ["a", "b"])
        desk.needs.insert(WidgetNeed(kind: .overview, channelID: "a", period: .days90))
        await updater.refresh()
        #expect(asked(desk) == ["a", "b", "a"])
    }

    @Test func aTapOpensTheWidgetsOwnChannel() async throws {
        let (desk, session, _) = try await ready()
        let window = StudioWindowState()
        #expect(session.channel?.id == "a")
        let url = try #require(viewsOfB.link(desk.store.read()))
        guard case .studio(let link) = AppLink.parse(url) else {
            Issue.record("\(url) does not open Studio")
            return
        }
        await window.open(link, in: session)
        #expect(session.channel?.id == "b")
        #expect(window.takeAnalytics(for: "b")?.period == .days28)
    }
}
