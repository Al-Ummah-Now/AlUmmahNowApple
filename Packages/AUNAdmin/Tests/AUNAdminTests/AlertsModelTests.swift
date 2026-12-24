import AUNCoreBridge
import AUNDesign
import AUNStudio
import Foundation
import Testing
@preconcurrency import UserNotifications

@testable import AUNAdmin

/// A switch moves only once the server has taken it, on this device as for the emails.
@MainActor
struct AlertsModelTests {
    private actor Emails: AdminAlertServicing {
        private let sample = SampleAdminAlerts()
        private var isBroken = false

        func breaks() { isBroken = true }
        func alerts(reviewsOnly: Bool) async throws -> AdminAlerts { try await sample.alerts(reviewsOnly: reviewsOnly) }

        func set(_ alert: AdminPushAlert, isOn: Bool, reviewsOnly: Bool) async throws {
            if isBroken { throw CoreError.offline }
            try await sample.set(alert, isOn: isOn, reviewsOnly: reviewsOnly)
        }

        func set(_ alert: AdminAlert, isOn: Bool, _ language: AppLanguage) async throws {
            if isBroken { throw AdminRefusal(code: "no_email") }
            try await sample.set(alert, isOn: isOn, language)
        }
    }

    /// Counts the registrations of this device, and refuses them when told to.
    private actor Devices: PushRegistering {
        private(set) var registered: Set<String> = []
        private var isBroken = false
        private var isStrict = false

        func breaks() { isBroken = true }
        /// As the server is: a device it does not know is a 404.
        func isExact() { isStrict = true }

        func register(installID: String, token: String, platform: String, locale: String, appVersion: String) async throws {
            if isBroken { throw CoreError.offline }
            registered.insert(installID)
        }

        func unregister(installID: String) async throws {
            if isBroken { throw CoreError.offline }
            if isStrict, !registered.contains(installID) { throw CoreError.notFound }
            registered.remove(installID)
        }
    }

    private let defaults = UserDefaults(suiteName: "admin-alerts-\(UUID().uuidString)")!

    @Test func anEmailSwitchFollowsTheServer() async {
        let emails = Emails()
        let model = AlertsModel(service: emails, action: ServerAction { _ in }) { _ in }
        await model.load(reviewsOnly: false)
        #expect(model.chosen.value?.emails[.reports] == false)
        await model.set(.reports, isOn: true, .en)
        #expect(model.chosen.value?.emails[.reports] == true)
        await emails.breaks()
        await model.set(.costDigest, isOn: true, .en)
        #expect(model.chosen.value?.emails[.costDigest] == false, "a refused switch does not move")
        #expect(model.action.refusal == .init(id: "costDigest", key: "admin.refused.no_email"))
    }

    @Test func anAppSwitchIsItsOwn() async {
        let service = Emails()
        let model = AlertsModel(service: service, action: ServerAction { _ in }) { _ in }
        await model.load(reviewsOnly: true)
        #expect(model.chosen.value == AdminAlerts(pushes: [.reviewWaiting: true, .reviewDecided: false]))
        await model.set(.reviewDecided, isOn: true, reviewsOnly: true)
        #expect(model.chosen.value?.pushes == [.reviewWaiting: true, .reviewDecided: true])
        await service.breaks()
        await model.load(reviewsOnly: false)
        await model.set(AdminPushAlert.approvals, isOn: true, reviewsOnly: false)
        #expect(model.chosen.value?.pushes[.approvals] == false, "a refused switch does not move")
        #expect(model.action.refusal?.id == "push-approvals")
        #expect(model.chosen.value?.emails[.approvals] == true)
    }

    /// The payloads the server sends (AlUmmahNow apps/processor/src/push/senders/apns.ts).
    @Test func aTapOnAnAlertOpensItsPage() async {
        let push = AdminPush(center: nil, defaults: defaults)
        func tap(_ alert: String, _ url: String, tenant: String? = nil) async {
            push.pendingPage = nil
            push.pendingReviewID = nil
            var info: [AnyHashable: Any] = ["type": "staff_alert", "alert": alert, "url": url]
            info["tenant"] = tenant
            await push.handle(actionIdentifier: UNNotificationDefaultActionIdentifier, userInfo: info)
        }
        for (alert, url, page) in [
            ("overdue_reports", "/moderation", AdminPage.decisions(.reports)),
            ("approvals", "/approvals", .decisions(.approvals)),
            ("site_down", "/status", .site), ("costs", "/costs", .figure(.costs)),
        ] {
            await tap(alert, url)
            #expect(push.pendingPage == page)
        }
        await tap("review_decided", "/moderation/review/r-1")
        #expect(push.pendingPage == nil && push.pendingReviewID == "r-1")
        await tap("later", "/later")
        #expect(push.pendingPage == nil && push.pendingReviewID == nil)
        await tap("costs", "/costs", tenant: "unknown")
        #expect(push.pendingPage == nil, "a brand this app does not have opens nothing")
    }

    private func ready(_ devices: Devices) async -> AdminSession {
        let session = AdminSession(
            services: AdminServices(
                accounts: FixtureAccountService(signedIn: [StudioAccount(id: "fx-reviewer")]), review: FixtureReviewService(),
                push: devices),
            authenticator: FixtureWebAuthenticator(), lock: FixtureDeviceUnlock(), installID: "install-1",
            network: NetworkMonitor(forcedOffline: false))
        await session.start()
        await session.unlock(reason: "test")
        return session
    }

    /// The registration runs on its own after the token arrives.
    private func until(_ holds: () async -> Bool) async {
        for _ in 0..<200 where await !holds() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func alertsOnThisDeviceAreTurnedOffAndStayOff() async throws {
        let devices = Devices()
        let session = await ready(devices)
        let push = AdminPush(center: nil, defaults: defaults)
        push.attach(session, language: .en)
        push.didRegister(deviceToken: Data([1, 2]))
        await until { await !devices.registered.isEmpty }
        #expect(await devices.registered == ["install-1"])
        #expect(push.isOn)

        try await push.turn(false)
        #expect(await devices.registered.isEmpty)
        #expect(!push.isOn)

        // The next launch gets a token again, and must not turn them back on.
        let next = AdminPush(center: nil, defaults: defaults)
        #expect(!next.isOn)
        next.attach(session, language: .en)
        next.didRegister(deviceToken: Data([1, 2]))
        try await Task.sleep(for: .milliseconds(50))
        #expect(await devices.registered.isEmpty)
        try await next.turn(true)
        #expect(await devices.registered == ["install-1"])
        #expect(next.isOn)
    }

    @Test func aDeviceTheServerDidNotForgetIsStillOn() async {
        let devices = Devices()
        let push = AdminPush(center: nil, defaults: defaults)
        push.attach(await ready(devices), language: .en)
        await devices.breaks()
        await #expect(throws: CoreError.offline) { try await push.turn(false) }
        await push.look()
        #expect(push.isOn)
    }

    /// Its registration failed, or the push token never came.
    @Test func aDeviceTheServerNeverKnewCanBeTurnedOff() async throws {
        let devices = Devices()
        await devices.isExact()
        let push = AdminPush(center: nil, defaults: defaults)
        push.attach(await ready(devices), language: .en)
        try await push.turn(false)
        #expect(!push.isOn)
        #expect(!AdminPush(center: nil, defaults: defaults).isOn)
    }

    /// Whoever has to use a passkey now is told so, instead of being called no staff.
    @Test func aMissingPasskeyHasItsOwnPage() async {
        let session = await ready(Devices())
        #expect(session.phase == .ready)
        session.passkeyIsNeeded()
        #expect((session.phase, session.profile == nil, session.queue == nil) == (.needsPasskey, true, true))
        #expect(AdminFailure(ReviewError.passkeyRequired) == .passkey)
        #expect(AdminFailure(AdminRefusal(code: "passkey_required")) == .passkey)
        for l10n in [L10n(.en), L10n(.ar)] { #expect(l10n.found("admin.needsPasskey.message") != nil) }
    }
}
