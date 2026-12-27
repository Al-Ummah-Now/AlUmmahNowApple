import AUNAccount
import AUNCoreBridge
import AUNCoreKit
import AUNDesign
import AUNFeatures
import BackgroundTasks
import SwiftUI
import UIKit
@preconcurrency import UserNotifications

final class ViewerAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    @MainActor static var push: AppPushController?
    @MainActor static var language: AppLanguage = .ar

    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        if !UserDefaults.standard.bool(forKey: "AUNUseFixtures") {
            UNUserNotificationCenter.current().delegate = self
        }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        MainActor.assumeIsolated { Self.push?.didRegister(deviceToken: token, language: Self.language) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        AUNLog.network.error("Viewer APNs registration failed: \(error)")
    }

    /// A tap on a notification opens what it is about (ViewerRootView).
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
            let item = ViewerOpenedNotification.Item(userInfo: response.notification.request.content.userInfo)
        else { return }
        await MainActor.run { ViewerOpenedNotification.shared.open(item) }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}

@main
struct ViewerIOSApp: App {
    nonisolated static let revocationsRefreshTaskID = "\(AppBrand.current.apps.viewer).downloads.revocations"

    @UIApplicationDelegateAdaptor(ViewerAppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var settings = AppSettings()
    @State private var siteTheme = SiteThemeStore.live()
    @State private var lastBearerToken: String?
    private let core: CoreBridge
    private let session: ViewerSession
    private let downloadSync: CoreOfflineDownloadSyncCoordinator?
    private let push: AppPushController

    init() {
        let fixtures = UserDefaults.standard.bool(forKey: "AUNUseFixtures")
        let environment = AppEnvironment.fromInfoDictionary(Bundle.main.infoDictionary)
        let telemetry = CoreTelemetryService.live(
            environment: environment, userAgentPrefix: "\(AppBrand.current.token)-Viewer-iOS",
            bufferFilename: "viewer-telemetry-buffer.json", fixtures: fixtures)
        if !fixtures { CrashTelemetryHook.install(service: telemetry) }
        let session = MainActor.assumeIsolated {
            ViewerSession(
                services: ViewerAccountBootstrap.services(),
                authenticator: fixtures ? FixtureWebAuthenticator() as any WebAuthenticating : SystemWebAuthenticator())
        }
        self.session = session
        let builtCore = CoreViewerDuplicateBootstrap.install(
            in: ViewerBootstrap.makeCore(telemetry: telemetry, auth: session.auth), fixtures: fixtures)
        self.core = builtCore
        if !fixtures {
            let coordinator = CoreOfflineDownloadSyncCoordinator(
                rootURLProvider: {
                    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
                        .appendingPathComponent("OfflineDownloads", isDirectory: true)
                },
                service: builtCore.offlineDownloads,
                auth: builtCore.auth)
            self.downloadSync = coordinator
            Self.registerRevocationsBackgroundTask(coordinator: coordinator)
            coordinator.warmUpInBackground()
        } else {
            self.downloadSync = nil
        }
        let controller = MainActor.assumeIsolated {
            AppPushController(
                appRole: "viewer",
                service: builtCore.appPush,
                center: fixtures ? nil : .current(),
                pendingStore: fixtures ? NoopPendingPushUnregisterStore() : KeychainPendingPushUnregisterStore(appRole: "viewer"),
                monitorNetwork: !fixtures)
        }
        self.push = controller
        MainActor.assumeIsolated {
            ViewerAppDelegate.push = controller
            // The device's push registration belongs to the account: it leaves before the refresh token is revoked.
            session.onBeforeSignOut = { token in
                guard let token, !fixtures else { return }
                await controller.unregisterOnSignOut(bearerToken: token)
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            ViewerRootView(core: core, session: session)
                .fanousRoot(settings, siteTheme: siteTheme)
                .environment(settings)
                // Registers for pushes once signed in, and again after every sign-in or sign-out.
                .task(id: session.generation) { await syncViewerPush() }
                .onChange(of: scenePhase) { _, phase in
                    guard !UserDefaults.standard.bool(forKey: "AUNUseFixtures") else { return }
                    if phase == .background {
                        Self.scheduleRevocationsRefresh()
                    } else if phase == .active {
                        if let downloadSync {
                            Task { _ = await downloadSync.syncForegroundIfNeeded() }
                        }
                        Task {
                            await push.flushPendingUnregisters()
                            await syncViewerPush()
                        }
                    }
                }
                .onChange(of: settings.language) { _, lang in
                    ViewerAppDelegate.language = lang
                    Task { await push.syncRegistration(language: lang) }
                }
        }
    }

    private func syncViewerPush() async {
        guard !UserDefaults.standard.bool(forKey: "AUNUseFixtures") else { return }
        let token = try? await core.auth.accessToken()
        if let token, !token.isEmpty {
            lastBearerToken = token
            ViewerAppDelegate.language = settings.language
            if await push.requestAuthorization() {
                UIApplication.shared.registerForRemoteNotifications()
                await push.syncRegistration(language: settings.language)
            }
        } else if let previous = lastBearerToken {
            lastBearerToken = nil
            await push.unregisterOnSignOut(bearerToken: previous)
        }
    }

    /// The system calls the handler on its own queue. `App` is main-actor isolated and so was a closure written here, which
    /// Swift stops the app for when it runs anywhere else; `@Sendable` keeps it off the main actor.
    private nonisolated static func registerRevocationsBackgroundTask(coordinator: CoreOfflineDownloadSyncCoordinator) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: revocationsRefreshTaskID, using: nil) { @Sendable task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            scheduleRevocationsRefresh()
            // A BGTask may be completed from any thread; Swift does not know that
            nonisolated(unsafe) let refresh = refreshTask
            let work = Task {
                let report = await coordinator.syncBackground()
                refresh.setTaskCompleted(success: report.succeeded)
            }
            refreshTask.expirationHandler = { work.cancel() }
        }
    }

    private nonisolated static func scheduleRevocationsRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: revocationsRefreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
