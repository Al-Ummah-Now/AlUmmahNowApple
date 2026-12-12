#if os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import AUNPlayer
    import SwiftUI

    /// macOS shell: the sidebar is the home for later sections, and each video opens in its own window.
    public struct ViewerRootView: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.openWindow) private var openWindow
        @Environment(\.scenePhase) private var scenePhase
        @State private var selection: String? = "home"
        /// Something is on air or coming: the Live section is there.
        @State private var hasLive = false
        @State private var showsDuplicateLibrary = false
        @State private var showDuplicateLibrary = false
        @State private var showingBlocked = false
        private let core: CoreBridge

        public init(core: CoreBridge) { self.core = core }

        public var body: some View {
            NavigationSplitView {
                List {
                    FanousSidebarRow(l10n("home.title"), icon: "house", selected: selection == "home") {
                        selection = "home"
                    }
                    .accessibilityIdentifier("section-home")
                    if showsDuplicateLibrary {
                        FanousSidebarRow(l10n("duplicates.library"), icon: "books.vertical", selected: false) {
                            showDuplicateLibrary = true
                        }
                        .accessibilityIdentifier("viewer-duplicate-library")
                    }
                    if hasLive || selection == "live" {
                        FanousSidebarRow(
                            l10n("live.title"), icon: "dot.radiowaves.left.and.right", selected: selection == "live"
                        ) {
                            selection = "live"
                        }
                        .accessibilityIdentifier("section-live")
                    }
                }
                .scrollContentBackground(.hidden)
                .fanousMaterial(.rail)
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(min: 160, ideal: 200)
            } detail: {
                detail
                    .toolbar {
                        FanousSidebarToggle()
                        ToolbarItem(placement: .primaryAction) {
                            SettingsMenu(environment: core.environment, telemetry: core.telemetry) { showingBlocked = true }
                        }
                    }
                    .navigationTitle(l10n("app.name"))
                    // The web header's colours on the window toolbar, as on iPhone and iPad, so its icons show in light.
                    .fanousNavigationBar()
            }
            .sheet(isPresented: $showingBlocked) {
                BlockedListSheet(store: .shared)
            }
            .sheet(isPresented: $showDuplicateLibrary) {
                if let service = core.duplicates {
                    ViewerDuplicateLibrary(service: service, collections: core.duplicateCollections) {
                        showsDuplicateLibrary = false
                        showDuplicateLibrary = false
                        await refreshDuplicateAccess()
                    }
                    .frame(minWidth: 650, minHeight: 480)
                }
            }
            .task {
                await core.telemetry.flush()
                await refreshDuplicateAccess()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { core.telemetry.persist() }
                if phase == .active { Task { await core.telemetry.flush() } }
            }
            // The content's minimum, under the 52-point toolbar: low enough for the review frames' 614-point window
            // (AutomationWindow), which a higher minimum would stretch.
            .frame(minWidth: 900, minHeight: 520)
            // A universal link reuses this window (instead of a new one) and opens the video in its own window.
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            .onOpenURL { url in
                if let destination = ViewerLinks.destination(for: url) { open(destination) }
            }
        }

        private func refreshDuplicateAccess() async {
            guard core.duplicates != nil, !core.duplicateCollections.isEmpty,
                (try? await core.auth.accessToken()) != nil
            else { return }
            showsDuplicateLibrary = (try? await core.events.viewerFeatures())?.isOn(.duplicates) == true
        }

        @ViewBuilder private var detail: some View {
            if selection == "live" {
                LiveListView(live: core.live) { open(.live($0.id)) }
            } else {
                HomeView(core: core, hasLive: $hasLive, open: open)
            }
        }

        private func open(_ destination: ViewerDestination) {
            switch destination {
            case .liveList: selection = "live"
            case .video, .live: openWindow(id: Self.watchWindowID, value: destination)
            }
        }

        public static let watchWindowID = "watch"
    }

    /// One video window. Space plays or pauses, and arrow keys skip in the reading direction.
    public struct WatchWindow: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.openWindow) private var openWindow
        private let destination: ViewerDestination
        private let core: CoreBridge

        public init(destination: ViewerDestination, core: CoreBridge) {
            self.destination = destination
            self.core = core
        }

        public var body: some View {
            Group {
                switch destination {
                case .video(let id):
                    WatchView(
                        videoID: id, catalog: core.catalog, webBaseURL: core.environment.webBaseURL,
                        siteOrigin: core.environment.apiBaseURL, offlineDownloads: core.offlineDownloads, auth: core.auth,
                        openVideo: { openWindow(id: ViewerRootView.watchWindowID, value: ViewerDestination.video($0)) })
                case .live(let id): LiveWatchView(streamID: id, core: core)
                case .liveList: EmptyView()
                }
            }
            .frame(minWidth: 860, minHeight: 480)
            // The window title in the app's language («الأمة الآن»), not the system's bundle name.
            .navigationTitle(l10n("app.name"))
            .fanousNavigationBar()
        }
    }

    enum SkipKey {
        /// The media timeline runs left to right in every language.
        static func delta(isRightArrow: Bool) -> Double {
            isRightArrow ? PlayerController.skipInterval : -PlayerController.skipInterval
        }
    }
#endif
