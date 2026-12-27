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
            openOnceClosedForAutomation()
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
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
            let item = ViewerOpenedNotification.Item(userInfo: response.notification.request.content.userInfo)
        else { return }
        await MainActor.run { Self.open(item) }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    @MainActor
    private static func open(_ item: ViewerOpenedNotification.Item) {
        ViewerOpenedNotification.shared.open(item)
        // The app runs on with its windows closed. Opening it again, as a click on its Dock icon does, brings the main
        // window back, and the notification waits for that.
        guard !NSApp.windows.contains(where: { $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) }) else { return }
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: .init()) { _, error in
            if let error { AUNLog.network.error("The viewer's window did not open: \(error)") }
        }
    }

    /// `-AUNOpenNotificationOnceClosed <path>` stands in for a tap while no window is open, for UI automation.
    private func openOnceClosedForAutomation() {
        guard let action = UserDefaults.standard.string(forKey: "AUNOpenNotificationOnceClosed") else { return }
        Task { @MainActor in
            for await _ in NotificationCenter.default.notifications(named: NSWindow.willCloseNotification).map({ _ in () }) {
                try? await Task.sleep(for: .seconds(1))
                Self.open(.init(action: action))
                return
            }
        }
    }
}
