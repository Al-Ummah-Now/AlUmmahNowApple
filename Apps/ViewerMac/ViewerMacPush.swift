import AUNCoreBridge
import AUNDesign
import AUNFeatures
import AppKit
@preconcurrency import UserNotifications

/// The Mac viewer's system notifications: this Mac is registered for the signed-in account, as the iPhone viewer does.
@MainActor
final class ViewerMacPush {
    var language: AppLanguage
    let controller: AppPushController
    private let core: CoreBridge
    private let fixtures: Bool
    private var lastBearerToken: String?

    init(core: CoreBridge, language: AppLanguage, fixtures: Bool) {
        self.core = core
        self.language = language
        self.fixtures = fixtures
        controller = AppPushController(
            appRole: "viewer",
            service: core.appPush,
            center: fixtures ? nil : .current(),
            pendingStore: fixtures ? NoopPendingPushUnregisterStore() : KeychainPendingPushUnregisterStore(appRole: "viewer"),
            monitorNetwork: !fixtures)
    }

    /// After every sign-in and sign-out, and whenever the app comes to the front.
    func sync() async {
        guard !fixtures else { return }
        await controller.flushPendingUnregisters()
        if let token = try? await core.auth.accessToken(), !token.isEmpty {
            lastBearerToken = token
            // A build Apple signed without Push Notifications can't get a token, so it doesn't ask for permission either.
            guard AppPushController.isSignedForPush, await controller.requestAuthorization() else { return }
            NSApplication.shared.registerForRemoteNotifications()
            await controller.syncRegistration(language: language)
        } else if let previous = lastBearerToken {
            lastBearerToken = nil
            await controller.unregisterOnSignOut(bearerToken: previous)
        }
    }

    func use(_ language: AppLanguage) async {
        self.language = language
        guard !fixtures, lastBearerToken != nil else { return }
        await controller.syncRegistration(language: language)
    }

    /// The registration belongs to the account: it leaves before the sign-in is revoked.
    func signingOut(bearerToken: String?) async {
        guard let bearerToken, !fixtures else { return }
        lastBearerToken = nil
        await controller.unregisterOnSignOut(bearerToken: bearerToken)
    }
}

final class ViewerMacDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    @MainActor static var push: ViewerMacPush?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if UserDefaults.standard.bool(forKey: "AUNUseFixtures") {
            MacWindow.onceClosedForAutomation { OpenedNotification.shared.open(.init(action: $0)) }
        } else {
            UNUserNotificationCenter.current().delegate = self
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Task { await Self.push?.sync() }
    }

    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        guard let push = Self.push else { return }
        push.controller.didRegister(deviceToken: token, language: push.language)
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        AUNLog.network.error("Viewer Mac APNs registration failed: \(error)")
    }

    /// A tap on a notification opens what it is about (ViewerRootView, WatchWindow).
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        await OpenedNotification.tapped(response)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}
