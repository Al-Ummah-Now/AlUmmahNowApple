import AUNAccount
import AUNCoreBridge
import AUNCoreKit
import AUNDesign
import AUNFeatures
import SwiftUI

@main
struct ViewerMacApp: App {
    @NSApplicationDelegateAdaptor(ViewerMacDelegate.self) private var delegate
    @State private var settings = AppSettings()
    @State private var siteTheme = SiteThemeStore.live()
    private let core: CoreBridge
    private let session: ViewerSession
    private let push: ViewerMacPush

    init() {
        // The window chrome in the app's language: in Arabic the traffic lights, title and toolbar mirror, and the
        // settings menu stays in the toolbar (an AppKit left-to-right window under a right-to-left view dropped it).
        AppKitLayoutDirection.match(AppSettings().language)
        AutomationWindow.forgetSavedFrames()
        let fixtures = UserDefaults.standard.bool(forKey: "AUNUseFixtures")
        let environment = AppEnvironment.fromInfoDictionary(Bundle.main.infoDictionary)
        let telemetry = CoreTelemetryService.live(
            environment: environment, userAgentPrefix: "\(AppBrand.current.token)-Viewer-Mac",
            bufferFilename: "viewer-telemetry-buffer.json", fixtures: fixtures)
        if !fixtures { CrashTelemetryHook.install(service: telemetry) }
        let session = MainActor.assumeIsolated {
            ViewerSession(
                services: ViewerAccountBootstrap.services(),
                authenticator: fixtures ? FixtureWebAuthenticator() as any WebAuthenticating : SystemWebAuthenticator())
        }
        self.session = session
        let core = CoreViewerDuplicateBootstrap.install(
            in: ViewerBootstrap.makeCore(telemetry: telemetry, auth: session.auth), fixtures: fixtures)
        self.core = core
        push = MainActor.assumeIsolated {
            let push = ViewerMacPush(core: core, language: AppSettings().language, fixtures: fixtures)
            ViewerMacDelegate.push = push
            session.onBeforeSignOut = { await push.signingOut(bearerToken: $0) }
            return push
        }
    }

    var body: some Scene {
        WindowGroup(id: ViewerRootView.mainWindowID) {
            ViewerRootView(core: core, session: session)
                .background {
                    AutomationWindow.reviewPlacement(height: AutomationWindow.height(700), rightToLeft: settings.language.isRTL)
                }
                .fanousRoot(settings, siteTheme: siteTheme)
                .environment(settings)
                .task(id: session.generation) { await push.sync() }
                .onChange(of: settings.language) { _, language in Task { await push.use(language) } }
        }
        // Fits a 1280x800 screen, so the first rail is on screen in a fresh window.
        .defaultSize(width: AutomationWindow.width(1100), height: AutomationWindow.height(700))
        WindowGroup(id: ViewerRootView.watchWindowID, for: ViewerDestination.self) { $destination in
            if let destination {
                WatchWindow(destination: destination, core: core, session: session)
                    .background {
                        AutomationWindow.reviewPlacement(
                            height: AutomationWindow.watchHeight(680), rightToLeft: settings.language.isRTL)
                    }
                    .fanousRoot(settings, siteTheme: siteTheme)
                    .environment(settings)
            }
        }
        // Wide enough for the player with the title, channel and chapters beside it.
        .defaultSize(width: AutomationWindow.width(1100), height: AutomationWindow.watchHeight(680))
    }
}
