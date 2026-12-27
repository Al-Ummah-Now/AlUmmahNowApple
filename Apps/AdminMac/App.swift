import AUNAdmin
import AUNCoreBridge
import AUNCoreKit
import AUNDesign
import AUNStudio
import AppKit
import SwiftUI
@preconcurrency import UserNotifications

/// APNs registration and notification taps on the Mac. Every window is kept out of screen capture.
final class AdminMacDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    @MainActor static var push: AdminPush?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { WindowCaptureGuard.install() }
        if AdminBootstrap.usesFixtures() {
            MainActor.assumeIsolated {
                MacWindow.onceClosedForAutomation { path in
                    let review = path.split(separator: "/").last.map(String.init) ?? ""
                    Task { await Self.push?.handle(actionIdentifier: "", userInfo: ["reviewId": review]) }
                }
            }
        } else {
            UNUserNotificationCenter.current().delegate = self
        }
    }

    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        MainActor.assumeIsolated { Self.push?.didRegister(deviceToken: token) }
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        AUNLog.admin.error("APNs registration failed: \(error)")
    }

    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        nonisolated(unsafe) let info = userInfo
        Task { @MainActor in await Self.push?.handleSilent(userInfo: info) }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        nonisolated(unsafe) let info = response.notification.request.content.userInfo
        let action = response.actionIdentifier
        await Task { @MainActor in
            await Self.push?.handle(actionIdentifier: action, userInfo: info)
            if action != UNNotificationDismissActionIdentifier { MacWindow.bringBack() }
        }.value
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}

@main
struct AdminMacApp: App {
    @NSApplicationDelegateAdaptor(AdminMacDelegate.self) private var delegate
    @State private var capture = CaptureMonitor()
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
        MainActor.assumeIsolated { AppKitLayoutDirection.match(workspace.desk.settings.language) }
        _workspace = State(initialValue: workspace)
        _widgets = State(
            initialValue: MainActor.assumeIsolated { AdminAppWidgets.updater(workspace: workspace, fixtures: fixtures) })
        MainActor.assumeIsolated { AdminMacDelegate.push = push }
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
                        NSApplication.shared.registerForRemoteNotifications()
                    }
                }
        }
        .defaultSize(width: 1100, height: 720)
        // One window: a second one could sit unwatched on another desktop.
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}
