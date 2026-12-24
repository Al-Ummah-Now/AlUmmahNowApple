import AUNAdminWidgets
import AUNCoreBridge
import AUNDesign
import AUNStudio
import AUNWidgetParts
import Foundation
import Testing
import os

@testable import AUNAdmin

@MainActor
@Suite(.timeLimit(.minutes(2)))
struct AdminWidgetUpdaterTests {
    /// The server's figures: what was asked, and what it answers with.
    final class Server: AdminFigureReading {
        let asked = OSAllocatedUnfairLock(initialState: [[Int: Set<AdminFigurePart>]]())
        let failure = OSAllocatedUnfairLock<(any Error)?>(initialState: nil)
        /// Runs while the server is asked.
        let during = OSAllocatedUnfairLock<(@Sendable () async -> Void)?>(initialState: nil)

        func overview(_ language: AppLanguage) async throws -> AdminFigures { AdminSampleBoard.figures(language) }
        func figures(_ figure: AdminFigure, days: Int, _ language: AppLanguage) async throws -> AdminFigures {
            AdminSampleBoard.figures(language)
        }
        func widgets(_ asked: [Int: Set<AdminFigurePart>], _ language: AppLanguage) async throws -> [Int: AdminFigures] {
            self.asked.withLock { $0.append(asked) }
            await during.withLock { $0 }?()
            if let error = failure.withLock({ $0 }) { throw error }
            return asked.mapValues { _ in AdminSampleBoard.figures(language) }
        }
        var count: Int { asked.withLock { $0.count } }
    }

    /// The device: its widgets, its clock, the open session and the shared folder.
    @MainActor
    final class Device {
        var needs: Set<AdminWidgetNeed> = [AdminWidgetNeed(kind: .attention)]
        var now = Date(timeIntervalSince1970: 1_797_000_000)
        var reloads = 0
        var wakes: [Date?] = []
        var brand = "default"
        var session: AdminSession
        let server = Server()
        let defaults = UserDefaults(suiteName: "admin-widgets-\(UUID().uuidString)")!
        let store = AdminWidgetStore(
            folder: WidgetFolder(url: .temporaryDirectory.appending(path: "admin-widgets-\(UUID().uuidString)")))
        private var updaters: [AdminWidgetUpdater] = []

        init(role: FixtureReviewService.Role = .reviewer, account: String? = "one") {
            session = Self.session(server, role: role, account: account)
        }

        isolated deinit { try? FileManager.default.removeItem(at: store.folder.url) }

        static func session(_ server: Server, role: FixtureReviewService.Role = .reviewer, account: String?) -> AdminSession {
            let review = FixtureReviewService(role: role)
            let accounts = FixtureAccountService(signedIn: account.map { [StudioAccount(id: $0, displayName: "Name")] } ?? [])
            return AdminSession(
                services: AdminServices(accounts: accounts, review: review, push: review, figures: server),
                authenticator: FixtureWebAuthenticator(), lock: FixtureDeviceUnlock(), installID: "install-test-1",
                network: NetworkMonitor(forcedOffline: false))
        }

        func signIn(_ account: String?) { session = Self.session(server, account: account) }

        func updater() throws -> AdminWidgetUpdater {
            let made = AdminWidgetUpdater(
                brand: { [weak self] in self?.brand ?? "" }, session: { [unowned self] in session }, store: store,
                system: .init(
                    needs: { [weak self] in self?.needs ?? [] }, reload: { [weak self] in self?.reloads += 1 },
                    wake: { [weak self] in self?.wakes.append($0) }), defaults: defaults, language: .en,
                now: { [weak self] in self?.now ?? Date() })
            let updater = try #require(made)
            updaters.append(updater)
            return updater
        }

        var saved: AdminWidgetSnapshot? { store.read() }
    }

    /// Signed in and one reading done.
    private func ready() async throws -> (Device, AdminWidgetUpdater) {
        let device = Device()
        let updater = try device.updater()
        await device.session.start()
        updater.update(language: .en, themeID: "lantern")
        await updater.refresh()
        return (device, updater)
    }

    @Test func withoutTheSharedFolderThereAreNoWidgets() {
        let device = Device()
        #expect(
            AdminWidgetUpdater(
                brand: { "default" }, session: { device.session }, store: nil,
                system: .init(needs: { [] }, reload: {}, wake: { _ in }), defaults: device.defaults) == nil)
    }

    /// The app is locked whenever it opens; the widgets do not wait for the unlock.
    @Test func theNumbersAreReadWhileTheAppIsLocked() async throws {
        let (device, updater) = try await ready()
        #expect(device.session.phase == .locked)
        let saved = try #require(device.saved)
        #expect((saved.status, saved.language, saved.themeID) == (.signedIn, .en, "lantern"))
        #expect(saved.readings[30] != nil)
        #expect(device.server.asked.withLock { $0 } == [[30: [.attention]]])
        #expect(updater.lastRead == device.now)
        #expect(device.reloads > 0)
    }

    @Test func allWidgetsAreOneQuestionByPeriod() async throws {
        let device = Device()
        device.needs = [
            AdminWidgetNeed(kind: .visits, period: 7), AdminWidgetNeed(kind: .views, period: 7), AdminWidgetNeed(kind: .cloud),
            AdminWidgetNeed(kind: .overview, preset: .minimal), AdminWidgetNeed(kind: .overview, preset: .critical),
        ]
        await device.session.start()
        await (try device.updater()).refresh()
        #expect(
            device.server.asked.withLock { $0 } == [
                [7: [.visits, .videos], 30: [.costs, .cloud, .attention, .health, .jobs, .live]]
            ])
    }

    @Test func noWidgetsMeansNoRequests() async throws {
        let device = Device()
        device.needs = []
        let updater = try device.updater()
        await device.session.start()
        await updater.refresh(force: true)
        #expect(device.server.asked.withLock { $0 }.isEmpty)
        #expect(updater.hasNoWidgets)
        updater.left()
        #expect(device.wakes.last == .some(nil))
    }

    @Test func signingOutEmptiesTheWidgetsAtOnce() async throws {
        let (device, updater) = try await ready()
        let reloads = device.reloads
        await device.session.signOut()
        updater.update(language: .en, themeID: "lantern")
        #expect(device.saved?.status == .signedOut)
        #expect(device.saved?.readings.isEmpty == true)
        #expect(device.reloads == reloads + 1)
        #expect(device.wakes.last == .some(nil))
        updater.update(language: .en, themeID: "lantern")
        #expect(device.reloads == reloads + 1, "nothing is left to empty")
    }

    @Test(arguments: [(FixtureReviewService.Role.viewer, AdminWidgetSnapshot.Status.notStaff)])
    func anAccountThatLostItsRoleLeavesNoNumbers(
        _ role: FixtureReviewService.Role, _ status: AdminWidgetSnapshot.Status
    ) async throws {
        let (device, updater) = try await ready()
        device.session = Device.session(device.server, role: role, account: "one")
        await device.session.start()
        await device.session.unlock(reason: "test")
        updater.update(language: .en, themeID: "lantern")
        #expect(device.saved?.status == status)
        #expect(device.saved?.readings.isEmpty == true)
    }

    /// Nobody watches the session here: the reading itself is the first to notice the other account. The old one's numbers
    /// are gone and the widgets drawn again before the server is asked for the new one's.
    @Test func anotherAccountsNumbersAreGoneBeforeTheServerIsAsked() async throws {
        let (device, updater) = try await ready()
        device.signIn("two")
        let reloads = device.reloads
        let seen = OSAllocatedUnfairLock<(status: AdminWidgetSnapshot.Status?, readings: Int?, redrawn: Bool)?>(
            initialState: nil)
        device.server.during.withLock { during in
            during = { [weak device] in
                let now = await MainActor.run {
                    (device?.saved?.status, device?.saved?.readings.count, device?.reloads == reloads + 1)
                }
                seen.withLock { $0 = now }
            }
        }
        await updater.refresh()
        let before = try #require(seen.withLock { $0 })
        #expect((before.status, before.readings, before.redrawn) == (.signedIn, 0, true))
        // The reading that found out goes on, for the new account.
        #expect(device.saved?.readings[30] != nil)
        #expect(!updater.isReading)
    }

    @Test func anotherBrandsNumbersGoToo() async throws {
        let (device, updater) = try await ready()
        device.brand = "other"
        device.server.failure.withLock { $0 = CoreError.offline }
        await updater.refresh(force: true)
        #expect(device.saved?.readings.isEmpty == true)
    }

    @Test func aReadingThatEndsAfterSignOutIsNotSaved() async throws {
        let (device, updater) = try await ready()
        device.server.during.withLock { during in
            during = { [weak device] in
                await device?.session.signOut()
                await updater.update(language: .en, themeID: "lantern")
            }
        }
        await updater.refresh(force: true)
        #expect(device.server.count == 2)
        #expect(device.saved?.status == .signedOut)
        #expect(device.saved?.readings.isEmpty == true)
        #expect(!updater.isReading)
    }

    @Test(arguments: [
        (CoreError.signInRequired as any Error, AdminWidgetSnapshot.Status.signedOut),
        (ReviewError.notStaff, .notStaff), (ReviewError.passkeyRequired, .passkey),
    ])
    func aRefusalByTheServerEmptiesThem(_ error: any Error, _ status: AdminWidgetSnapshot.Status) async throws {
        let (device, updater) = try await ready()
        device.server.failure.withLock { $0 = error }
        await updater.refresh(force: true)
        #expect(device.saved?.status == status)
        #expect(device.saved?.readings.isEmpty == true)
        // Signed in again, the next reading fills them.
        device.server.failure.withLock { $0 = nil }
        await updater.refresh(force: true)
        #expect(device.saved?.status == .signedIn)
        #expect(device.saved?.readings[30] != nil)
    }

    @Test func aFailureKeepsTheNumbersAndWaitsLongerEachTime() async throws {
        let (device, updater) = try await ready()
        device.now += 3600
        device.server.failure.withLock { $0 = CoreError.offline }
        await updater.refresh()
        #expect(updater.hasFailed)
        #expect(device.saved?.hasFailed == true)
        #expect(device.saved?.readings[30] != nil)
        #expect(try #require(updater.wait()) == 60)
        await updater.refresh()
        #expect(device.server.count == 2)
        await updater.refresh(force: true)
        #expect(device.server.count == 3)
        #expect(try #require(updater.wait()) == 120)
        device.server.failure.withLock { $0 = nil }
        await updater.refresh(force: true)
        #expect(!updater.hasFailed)
        #expect(device.saved?.hasFailed == false)
    }

    @Test func aNewWidgetIsReadAtOnce() async throws {
        let (device, updater) = try await ready()
        await updater.refresh()
        #expect(device.server.count == 1)
        device.needs.insert(AdminWidgetNeed(kind: .visits, period: 90))
        await updater.refresh()
        #expect(device.server.asked.withLock { $0.last } == [30: [.attention], 90: [.visits]])
    }

    /// The server names parts of the site in one language, so the old answer does not do.
    @Test func anotherLanguageIsReadAgain() async throws {
        let (device, updater) = try await ready()
        updater.update(language: .ar, themeID: "lantern")
        #expect(device.saved?.language == .ar)
        #expect(device.saved?.readings[30] != nil)
        await updater.refresh()
        #expect(device.server.count == 2)
    }

    @Test func theChoiceIsKeptAndCountsAtOnce() async throws {
        let (device, updater) = try await ready()
        #expect(updater.frequency == .often)
        #expect(try #require(updater.wait()) == 900)
        updater.frequency = .nearRealTime
        #expect(try #require(updater.wait()) == 60)
        #expect(device.saved?.frequency == .nearRealTime)
        #expect(try device.updater().frequency == .nearRealTime)
        updater.left()
        #expect(device.wakes.last == device.now.addingTimeInterval(900))
        updater.frequency = .whenOpen
        #expect(updater.wait() == nil)
        updater.left()
        #expect(device.wakes.last == .some(nil))
    }

    /// iOS starts the app with no window, so nothing called `session.start()`; the reading must not lock or open anything.
    @Test func inTheBackgroundItReadsWithoutTouchingTheSession() async throws {
        let device = Device()
        let updater = try device.updater()
        await updater.woken()
        #expect(device.session.phase == .loading)
        #expect(device.saved?.readings[30] != nil)
        #expect(device.wakes.last == device.now.addingTimeInterval(900))
    }

    @Test func signedOutInTheBackgroundIsSignedOut() async throws {
        let device = Device(account: nil)
        await (try device.updater()).woken()
        #expect(device.server.asked.withLock { $0 }.isEmpty)
        #expect(device.saved?.status == .signedOut)
        #expect(device.wakes.last == .some(nil))
    }

    /// The shared folder names nobody.
    @Test func nobodyIsNamedInTheFile() async throws {
        let (device, _) = try await ready()
        let text = try String(contentsOf: device.store.folder.url.appending(path: "snapshot.json"), encoding: .utf8)
        #expect(!text.contains("@") && !text.contains("\"one\"") && !text.contains("Name"))
    }

    /// The app is mostly locked when a widget is tapped: its page waits for the shell.
    @Test func aTappedPageWaitsForTheShell() throws {
        let push = AdminPush(center: nil)
        push.open(try #require(AdminWidgetKind.link(AdminWidgetKind.cloud.path)))
        #expect(push.pendingPage == .figure(.costs))
        push.open(try #require(URL(string: "https://page/costs")))
        push.open(try #require(URL(string: "\(AdminApp.urlScheme)://review/r1")))
        #expect(push.pendingReviewID == "r1")
        for kind in AdminWidgetKind.allCases { #expect(AdminPage(path: kind.path) != nil, "\(kind)") }
    }
}
