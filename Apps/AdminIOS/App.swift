import AUNAdmin
import AUNCoreBridge
import AUNCoreKit
import AUNDesign
import AUNStudio
import AUNWidgetParts
import SwiftUI
import UIKit
@preconcurrency import UserNotifications

/// APNs registration, notification taps (Open, Claim) and the silent push that clears alerts.
final class AdminAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    @MainActor static var push: AdminPush?

    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        if !AdminBootstrap.usesFixtures() { UNUserNotificationCenter.current().delegate = self }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        MainActor.assumeIsolated { Self.push?.didRegister(deviceToken: token) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        AUNLog.admin.error("APNs registration failed: \(error)")
    }

    func application(
        _ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]
    ) async -> UIBackgroundFetchResult {
        nonisolated(unsafe) let info = userInfo
        await Self.push?.handleSilent(userInfo: info)
        return .noData
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        nonisolated(unsafe) let info = response.notification.request.content.userInfo
        let action = response.actionIdentifier
        await Task { @MainActor in await Self.push?.handle(actionIdentifier: action, userInfo: info) }.value
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}

@main
struct AdminIOSApp: App {
    @UIApplicationDelegateAdaptor(AdminAppDelegate.self) private var delegate
    @State private var capture = CaptureMonitor(forcedCapture: UserDefaults.standard.bool(forKey: "AUNFixtureCaptured"))
    @State private var push: AdminPush
    @State private var workspace: AdminWorkspace
    @State private var widgets: AdminWidgetUpdater?
    private var desk: AdminWorkspace.Desk { workspace.desk }

    init() {
        MainActor.assumeIsolated { LaunchClock.appStarted() }
        let fixtures = AdminBootstrap.usesFixtures()
        let push = AdminPush(center: fixtures ? nil : .current())
        _push = State(initialValue: push)
        let workspace = MainActor.assumeIsolated {
            AdminWorkspace(brands: AdminBrand.all(), push: push) { brand in
                let defaults = AdminBootstrap.defaults(for: brand)
                return AdminWorkspace.Desk(
                    brand: brand,
                    session: AdminSession(
                        services: AdminBootstrap.services(for: brand, defaults: defaults),
                        authenticator: fixtures
                            ? FixtureWebAuthenticator() as any WebAuthenticating : SystemWebAuthenticator(),
                        passkeyAuthenticator: fixtures
                            ? FixturePasskeyAuthenticator.fromLaunchArguments() as any PasskeyAuthenticating
                            : SystemPasskeyAuthenticator(),
                        lock: fixtures
                            ? FixtureDeviceUnlock(passcode: !defaults.bool(forKey: "AUNFixtureNoPasscode"))
                            : SystemDeviceUnlock(),
                        installID: AdminBootstrap.installID(defaults: defaults),
                        network: NetworkMonitor(forcedOffline: defaults.bool(forKey: "AUNFixtureOffline"))),
                    settings: AppSettings(defaults: defaults),
                    siteTheme: .live(defaults: defaults, environment: AdminBootstrap.environment(for: brand)))
            }
        }
        _workspace = State(initialValue: workspace)
        _widgets = State(
            initialValue: MainActor.assumeIsolated { AdminAppWidgets.updater(workspace: workspace, fixtures: fixtures) })
        MainActor.assumeIsolated { AdminAppDelegate.push = push }
    }

    var body: some Scene {
        WindowGroup {
            AdminRootView(session: desk.session, capture: capture, push: push)
                .fanousRoot(desk.settings, siteTheme: desk.siteTheme, brand: desk.brand.brand)
                .environment(desk.settings)
                .environment(widgets)
                // Another brand is another sign-in: nothing on screen carries over.
                .id(desk.brand.id)
                .task(id: desk.session.phase == .ready) {
                    guard desk.session.phase == .ready, !AdminBootstrap.usesFixtures() else { return }
                    if await push.requestAuthorization(l10n: { L10n(desk.settings.language, brand: desk.brand.brand)($0) }) {
                        UIApplication.shared.registerForRemoteNotifications()
                    }
                }
        }
        .backgroundTask(.appRefresh(WidgetSystem.wakeID)) { await widgets?.woken() }
    }
}
