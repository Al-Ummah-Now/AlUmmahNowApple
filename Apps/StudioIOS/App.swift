import AUNCoreBridge
import AUNCoreKit
import AUNDesign
import AUNStudio
import AUNStudioCapture
import AUNWidgetParts
import SwiftUI
import UIKit
@preconcurrency import UserNotifications

/// Hands iOS the completion handler when it relaunches Studio for finished background uploads,
/// and forwards APNs device tokens to `AppPushController`.
final class StudioAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    @MainActor static var push: AppPushController?
    @MainActor static var language: AppLanguage = .ar
    @MainActor static var session: StudioSession?

    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        if !StudioBootstrap.usesFixtures() { UNUserNotificationCenter.current().delegate = self }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        MainActor.assumeIsolated { Self.push?.didRegister(deviceToken: token, language: Self.language) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        AUNLog.studio.error("Studio APNs registration failed: \(error)")
    }

    func application(
        _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == TUSTransfer.backgroundIdentifier else { return completionHandler() }
        nonisolated(unsafe) let completion = completionHandler
        StudioBootstrap.liveTransfer.handleBackgroundEvents { completion() }
        // Started in the background there is no window that would start the session, and uploads go only for people who
        // are signed in.
        guard let session = Self.session else { return }
        session.uploads.wokenByUploads(inBackground: application.applicationState == .background)
        Task { await session.start() }
    }

    /// A tap on a notification opens what it is about (StudioRootView).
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

@main
struct StudioIOSApp: App {
    @UIApplicationDelegateAdaptor(StudioAppDelegate.self) private var delegate
    @State private var settings = AppSettings()
    @State private var siteTheme = SiteThemeStore.live()
    private let session: StudioSession
    private let push: AppPushController
    private let widgets: StudioWidgetUpdater?

    init() {
        let fixtures = MainActor.assumeIsolated { StudioBootstrap.usesFixtures() }
        let builtServices = StudioBootstrap.services()
        let preferences = StudioBootstrap.preferences()
        let uploads = UploadQueue(services: builtServices, defaults: preferences)
        let pushService: any AppPushRegistering =
            fixtures
            ? NoopAppPushService()
            : NativeAppPushService(baseURL: builtServices.environment.apiBaseURL, accounts: builtServices.accounts)
        let controller = MainActor.assumeIsolated {
            AppPushController(
                appRole: "studio",
                service: pushService,
                center: fixtures ? nil : .current(),
                pendingStore: fixtures ? NoopPendingPushUnregisterStore() : KeychainPendingPushUnregisterStore(appRole: "studio"),
                monitorNetwork: !fixtures)
        }
        session = StudioSession(
            services: builtServices, uploads: uploads,
            authenticator: fixtures ? FixtureWebAuthenticator() as any WebAuthenticating : SystemWebAuthenticator(),
            passkeyAuthenticator: fixtures ? FixturePasskeyAuthenticator.fromLaunchArguments() : SystemPasskeyAuthenticator(),
            defaults: preferences)
        session.onBeforeSignOut = { _, bearer in
            if !fixtures { await controller.unregisterOnSignOut(bearerToken: bearer) }
        }
        self.push = controller
        widgets = StudioAppWidgets.updater(session: session, fixtures: fixtures, defaults: preferences)
        MainActor.assumeIsolated {
            StudioAppDelegate.push = controller
            StudioAppDelegate.session = fixtures ? nil : session
        }
    }

    var body: some Scene {
        WindowGroup {
            StudioRootView(
                session: session,
                onActiveAccountChanged: { _ in
                    guard !StudioBootstrap.usesFixtures() else { return }
                    StudioAppDelegate.language = settings.language
                    if await push.requestAuthorization() {
                        UIApplication.shared.registerForRemoteNotifications()
                        await push.syncRegistration(language: settings.language)
                    }
                },
                onForeground: { activeAccountID in
                    guard !StudioBootstrap.usesFixtures() else { return }
                    // Signed in: re-sync the active account's registration (it flushes pending unregisters first).
                    if activeAccountID != nil {
                        await push.syncRegistration(language: settings.language)
                    } else {
                        await push.flushPendingUnregisters()
                    }
                }
            )
            .fanousRoot(settings, siteTheme: siteTheme)
            .environment(settings)
            .environment(widgets)
            .environment(\.liveCapture, { StudioBootstrap.usesFixtures() ? .fixture() : .camera() })
            .onChange(of: settings.language) { _, lang in
                StudioAppDelegate.language = lang
                Task { await push.syncRegistration(language: lang) }
            }
        }
        .backgroundTask(.appRefresh(WidgetSystem.wakeID)) { await widgets?.woken() }
    }
}
