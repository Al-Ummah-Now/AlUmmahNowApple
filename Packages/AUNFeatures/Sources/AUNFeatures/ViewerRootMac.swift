#if os(macOS)
    import AUNAccount
    import AUNCoreBridge
    import AUNDesign
    import AUNPlayer
    import SwiftUI

    /// macOS shell: the sidebar is the home for later sections, and each video opens in its own window.
    public struct ViewerRootView: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.openWindow) private var openWindow
        @Environment(\.scenePhase) private var scenePhase
        @State private var selection: String? = ViewerBootstrap.reviewDestination
        /// Something is on air or coming: the Live section is there.
        @State private var hasLive = false
        @State private var showingBlocked = false
        @State private var showingAccount = false
        @State private var showNotifications = false
        @State private var badge = NotificationBadge()
        @State private var features = UserFeatures.none
        private let core: CoreBridge
        private let session: ViewerSession

        public init(core: CoreBridge, session: ViewerSession) {
            self.core = core
            self.session = session
        }

        public var body: some View {
            NavigationSplitView {
                List {
                    FanousSidebarRow(l10n("home.title"), icon: "house", selected: selection == "home") {
                        selection = "home"
                    }
                    .accessibilityIdentifier("section-home")
                    if core.catalog is any ViewerExploring {
                        FanousSidebarRow(l10n("viewer.explore.title"), icon: "safari", selected: selection == "explore") {
                            selection = "explore"
                        }
                    }
                    if core.catalog is any ViewerSearching {
                        FanousSidebarRow(l10n("viewer.search.title"), icon: "magnifyingglass", selected: selection == "search") {
                            selection = "search"
                        }
                    }
                    FanousSidebarRow(l10n("viewer.more.title"), icon: "ellipsis", selected: selection == "more") {
                        selection = "more"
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
                        ToolbarItemGroup(placement: .primaryAction) {
                            if session.isSignedIn {
                                NotificationBellButton(unseenCount: badge.unseenCount) { showNotifications = true }
                            }
                            SettingsMenu(environment: core.environment, telemetry: core.telemetry) { showingBlocked = true }
                            ViewerAccountButton(session: session, showingAccount: $showingAccount)
                        }
                    }
                    .navigationTitle(l10n("app.name"))
                    .fanousHeaderBar()
            }
            .environment(\.viewerSubscriptionSession, .init(generation: session.generation) { showingAccount = true })
            .sheet(isPresented: $showingBlocked) {
                BlockedListSheet(store: .shared)
            }
            .sheet(isPresented: $showingAccount) {
                ViewerAccountSheet(session: session) {
                    if session.isSignedIn { ViewerAccountLinks(core: core).id(session.generation) }
                }
            }
            .sheet(isPresented: $showNotifications) {
                NotificationsSheetView(service: core.notifications, quietHoursEnabled: features.isOn(.quietHours)) {
                    badge = $0
                }
                .frame(minWidth: 520, minHeight: 480)
            }
            .overlay(alignment: .bottom) { ViewerNoticeToast(session: session, hidden: showingAccount) }
            .task {
                await core.telemetry.flush()
                if session.phase == .loading { await session.start() }
            }
            // Again after every sign-in and sign-out.
            .task(id: session.generation) {
                if let loaded = try? await core.events.viewerFeatures() { features = loaded }
                badge = NotificationBadge()
                if session.isSignedIn, let loaded = try? await core.notifications.badge() { badge = loaded }
                await ViewerOwnershipStore.shared.load(core: core, userID: session.isSignedIn ? session.account?.id : nil)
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

        @ViewBuilder private var detail: some View {
            if selection == "more" {
                NavigationStack { ViewerMoreView(core: core, signedIn: session.isSignedIn, features: features, open: open) }
                    .id(session.generation)
            } else if selection == "explore", let service = core.catalog as? any ViewerExploring {
                NavigationStack {
                    ViewerExploreView(live: core.live, openLive: { open(.live($0)) }, service: service) { open(.video($0)) }
                }
            } else if selection == "search", let search = core.catalog as? any ViewerSearching {
                NavigationStack {
                    ViewerSearchView(service: search, environment: core.environment) { open(.video($0)) }
                }
            } else if selection == "live" {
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
                    // In a stack, so the channel row and the Up next cards' channel names open the channel here.
                    NavigationStack {
                        WatchView(
                            videoID: id, catalog: core.catalog, webBaseURL: core.environment.webBaseURL,
                            siteOrigin: core.environment.apiBaseURL, offlineDownloads: core.offlineDownloads,
                            auth: core.auth,
                            openVideo: { openWindow(id: ViewerRootView.watchWindowID, value: ViewerDestination.video($0)) })
                    }
                case .live(let id): LiveWatchView(streamID: id, core: core)
                case .liveList: EmptyView()
                }
            }
            .frame(minWidth: 860, minHeight: 480)
            // The window title in the app's language («الأمة الآن»), not the system's bundle name.
            .navigationTitle(l10n("app.name"))
            .fanousHeaderBar()
        }
    }

    enum SkipKey {
        /// The media timeline runs left to right in every language.
        static func delta(isRightArrow: Bool) -> Double {
            isRightArrow ? PlayerController.skipInterval : -PlayerController.skipInterval
        }
    }
#endif
