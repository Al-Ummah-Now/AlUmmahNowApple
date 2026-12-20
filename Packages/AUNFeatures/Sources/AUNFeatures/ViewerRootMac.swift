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
        @State private var actions: ViewerActions
        /// The library's own pages, under its list.
        @State private var libraryPath: [LibraryRoute] = []
        /// Home's pages (today's prayer times) and More's (Islamic features).
        @State private var homePath: [ViewerDestination] = []
        @State private var morePath: [ViewerDestination] = []
        private let core: CoreBridge
        private let session: ViewerSession

        public init(core: CoreBridge, session: ViewerSession) {
            self.core = core
            self.session = session
            _actions = State(initialValue: ViewerActions(core: core, session: session))
            switch ViewerDestination.launch() {
            case .islamicSettings?:
                _selection = State(initialValue: "more")
                _morePath = State(initialValue: [.islamicSettings])
            case .prayerTimes?:
                _selection = State(initialValue: "home")
                _homePath = State(initialValue: [.prayerTimes])
            default: break
            }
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
                    if session.isSignedIn {
                        FanousSidebarRow(
                            l10n("viewer.library.title"), icon: "play.square.stack", selected: selection == "library"
                        ) {
                            openLibrary(nil)
                        }
                        .accessibilityIdentifier("library-button")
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
            .environment(actions)
            .environment(\.openViewerDestination, OpenViewerDestination { open($0) })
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
                if !session.isSignedIn, selection == "library" { selection = "home" }
                if let loaded = try? await core.events.viewerFeatures() {
                    features = loaded
                    IslamicPreferences.shared.available = loaded
                }
                // UI automation: a video's own window at launch, once the features are in (`-AUNOpenWatchWindow <id>`).
                if UserDefaults.standard.bool(forKey: "AUNUseFixtures"),
                    let id = UserDefaults.standard.string(forKey: "AUNOpenWatchWindow")
                {
                    open(.video(id))
                }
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
                NavigationStack(path: $morePath) {
                    ViewerMoreView(
                        core: core, signedIn: session.isSignedIn, features: features, openLibrary: openLibrary, open: open
                    )
                    .navigationDestination(for: ViewerDestination.self) { islamicPage($0) }
                }
                .id(session.generation)
            } else if selection == "library", session.isSignedIn {
                NavigationStack(path: $libraryPath) {
                    ViewerLibraryView(actions: actions) { open(.video($0)) }
                        .libraryDestinations(actions: actions) { open(.video($0)) }
                }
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
                NavigationStack(path: $homePath) {
                    HomeView(core: core, hasLive: $hasLive, open: open)
                        .navigationDestination(for: ViewerDestination.self) { islamicPage($0) }
                }
            }
        }

        @ViewBuilder private func islamicPage(_ destination: ViewerDestination) -> some View {
            switch destination {
            case .islamicSettings: IslamicSettingsView()
            case .prayerTimes: PrayerTimesView()
            default: EmptyView()
            }
        }

        private func open(_ destination: ViewerDestination) {
            switch destination {
            case .liveList: selection = "live"
            case .library: openLibrary(nil)
            case .islamicSettings:
                selection = "more"
                morePath = [.islamicSettings]
            case .prayerTimes:
                selection = "home"
                homePath = [.prayerTimes]
            case .video, .live, .channel: openWindow(id: Self.watchWindowID, value: destination)
            }
        }

        private func openLibrary(_ route: LibraryRoute?) {
            libraryPath = route.map { [$0] } ?? []
            selection = "library"
        }

        public static let watchWindowID = "watch"
    }

    /// One video window. Space plays or pauses, and arrow keys skip in the reading direction.
    public struct WatchWindow: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.openWindow) private var openWindow
        @State private var actions: ViewerActions
        private let destination: ViewerDestination
        private let core: CoreBridge

        /// `session`: the app's one viewer session, so like, subscribe, save and report act as the signed-in viewer.
        public init(destination: ViewerDestination, core: CoreBridge, session: ViewerSession) {
            self.destination = destination
            self.core = core
            _actions = State(initialValue: ViewerActions(core: core, session: session))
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
                case .channel(let id):
                    NavigationStack {
                        ViewerChannelScreen(id: id, core: core) {
                            openWindow(id: ViewerRootView.watchWindowID, value: ViewerDestination.video($0))
                        }
                    }
                case .liveList, .library, .islamicSettings, .prayerTimes: EmptyView()
                }
            }
            .environment(actions)
            .environment(
                \.openViewerDestination, OpenViewerDestination { openWindow(id: ViewerRootView.watchWindowID, value: $0) }
            )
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
