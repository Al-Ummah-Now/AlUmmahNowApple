import AUNCoreBridge
import AUNCoreKit
import AUNDesign
import AUNFeatures
import BackgroundTasks
import SwiftUI

@main
struct ViewerIOSApp: App {
    static let revocationsRefreshTaskID = "net.alummahnow.viewer.downloads.revocations"

    @Environment(\.scenePhase) private var scenePhase
    @State private var settings = AppSettings()
    @State private var siteTheme = SiteThemeStore.live()
    private let core: CoreBridge
    private let downloadSync: CoreOfflineDownloadSyncCoordinator?

    init() {
        let fixtures = UserDefaults.standard.bool(forKey: "AUNUseFixtures")
        let environment = AppEnvironment.fromInfoDictionary(Bundle.main.infoDictionary)
        let telemetry = CoreTelemetryService.live(
            environment: environment, userAgentPrefix: "AlUmmahNow-Viewer-iOS",
            bufferFilename: "viewer-telemetry-buffer.json", fixtures: fixtures)
        if !fixtures { CrashTelemetryHook.install(service: telemetry) }
        let builtCore = ViewerBootstrap.makeCore(telemetry: telemetry)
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
    }

    var body: some Scene {
        WindowGroup {
            ViewerRootView(core: core)
                .fanousRoot(settings, siteTheme: siteTheme)
                .environment(settings)
                .onChange(of: scenePhase) { _, phase in
                    guard !UserDefaults.standard.bool(forKey: "AUNUseFixtures") else { return }
                    if phase == .background {
                        Self.scheduleRevocationsRefresh()
                    } else if phase == .active, let downloadSync {
                        Task { _ = await downloadSync.syncForegroundIfNeeded() }
                    }
                }
        }
    }

    private static func registerRevocationsBackgroundTask(coordinator: CoreOfflineDownloadSyncCoordinator) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: revocationsRefreshTaskID, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            scheduleRevocationsRefresh()
            let work = Task {
                let report = await coordinator.syncBackground()
                refreshTask.setTaskCompleted(success: report.succeeded)
            }
            refreshTask.expirationHandler = { work.cancel() }
        }
    }

    private static func scheduleRevocationsRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: revocationsRefreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
