import AUNCoreBridge
import AUNCoreKit
import AUNDesign
import AUNStudio
import AUNStudioCapture
import AppKit
import SwiftUI
@preconcurrency import UserNotifications

final class StudioMacDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    @MainActor static var push: AppPushController?
    @MainActor static var language: AppLanguage = .ar

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            if StudioBootstrap.usesFixtures() {
                MacWindow.onceClosedForAutomation { OpenedNotification.shared.open(.init(action: $0)) }
            } else {
                UNUserNotificationCenter.current().delegate = self
            }
        }
    }

    /// A stream on air asks before the app goes; Quit works again once it is over.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        LiveQuitGuard.blocks() ? .terminateCancel : .terminateNow
    }

    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        MainActor.assumeIsolated { Self.push?.didRegister(deviceToken: token, language: Self.language) }
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        AUNLog.studio.error("Studio Mac APNs registration failed: \(error)")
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
struct StudioMacApp: App {
    @NSApplicationDelegateAdaptor(StudioMacDelegate.self) private var delegate
    @State private var settings = AppSettings()
    @State private var siteTheme = SiteThemeStore.live()
    private let session: StudioSession
    private let push: AppPushController
    private let widgets: StudioWidgetUpdater?

    init() {
        AppKitLayoutDirection.match(AppSettings().language)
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
        MainActor.assumeIsolated { StudioMacDelegate.push = controller }
        AutomationWindow.forgetSavedFrames()
    }

    var body: some Scene {
        WindowGroup {
            StudioRootView(
                session: session,
                onActiveAccountChanged: { _ in
                    guard !StudioBootstrap.usesFixtures() else { return }
                    StudioMacDelegate.language = settings.language
                    if await push.requestAuthorization() {
                        NSApplication.shared.registerForRemoteNotifications()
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
            .studioWindowTitleHidden()
            .onChange(of: settings.language) { _, lang in
                StudioMacDelegate.language = lang
                Task { await push.syncRegistration(language: lang) }
            }
        }
        // Fits a 1280x800 screen (and CI's), so the bulk bar at the bottom of Content is on screen in a fresh window.
        .defaultSize(width: 1100, height: AutomationWindow.height(680))
    }
}

extension View {
    /// No window title: the sidebar names the app, and an English title would sit in the Arabic chrome.
    @ViewBuilder fileprivate func studioWindowTitleHidden() -> some View {
        if #available(macOS 15, *) { toolbar(removing: .title) } else { self }
    }
}
