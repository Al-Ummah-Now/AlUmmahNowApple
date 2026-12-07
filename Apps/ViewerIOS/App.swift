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
    private let downloadStore: CoreOfflineDownloadStore?

    init() {
        let fixtures = UserDefaults.standard.bool(forKey: "AUNUseFixtures")
        let environment = AppEnvironment.fromInfoDictionary(Bundle.main.infoDictionary)
        let telemetry = CoreTelemetryService.live(
            environment: environment, userAgentPrefix: "AlUmmahNow-Viewer-iOS",
            bufferFilename: "viewer-telemetry-buffer.json", fixtures: fixtures)
        if !fixtures { CrashTelemetryHook.install(service: telemetry) }
        let builtCore = ViewerBootstrap.makeCore(telemetry: telemetry)
        self.core = builtCore
        if !fixtures,
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        {
            let downloadsDir = appSupport.appendingPathComponent("OfflineDownloads", isDirectory: true)
            self.downloadStore = try? CoreOfflineDownloadStore(rootURL: downloadsDir)
        } else {
            self.downloadStore = nil
        }
        if !fixtures, let store = self.downloadStore {
            Self.registerRevocationsBackgroundTask(service: builtCore.offlineDownloads, auth: builtCore.auth, store: store)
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
                    } else if phase == .active, let store = downloadStore {
                        Task {
                            guard (try? await core.auth.accessToken()) != nil else { return }
                            _ = try? await store.syncRevocationsAndAvailability(
                                using: core.offlineDownloads, videoIDs: [])
                        }
                    }
                }
        }
    }

    private static func registerRevocationsBackgroundTask(
        service: any OfflineDownloadsServicing,
        auth: any AuthSessionProviding,
        store: CoreOfflineDownloadStore
    ) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: revocationsRefreshTaskID, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            scheduleRevocationsRefresh()
            let work = Task {
                guard (try? await auth.accessToken()) != nil else {
                    refreshTask.setTaskCompleted(success: true)
                    return
                }
                do {
                    _ = try await store.syncRevocationsAndAvailability(using: service, videoIDs: [])
                    refreshTask.setTaskCompleted(success: true)
                } catch {
                    refreshTask.setTaskCompleted(success: false)
                }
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
