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
        @Environment(\.openURL) private var openURL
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
        /// One more each time Shorts is pressed.
        @State private var shortsVisit = 0
        /// The Shorts opened over Home, in this window.
        @State private var homePath: [ViewerDestination] = []
        private let core: CoreBridge
        private let session: ViewerSession

        public init(core: CoreBridge, session: ViewerSession) {
            self.core = core
            self.session = session
            _actions = State(initialValue: ViewerActions(core: core, session: session))
        }

        public var body: some View {
            TurningSplitView {
                List {
                    FanousSidebarRow(l10n("home.title"), icon: "house", selected: selection == "home") {
                        homePath = []
                        selection = "home"
                    }
                    .accessibilityIdentifier("section-home")
                    FanousSidebarRow(
                        l10n(ViewerSection.shorts.key), icon: ViewerSection.shorts.icon, selected: selection == "shorts"
                    ) {
                        // From the newest, also when it is open.
                        shortsVisit += 1
                        selection = "shorts"
                    }
                    .accessibilityIdentifier("section-shorts")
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
                .sidebarWidth(min: 160, ideal: 200)
            } detail: {
                detail
                    .toolbar {
                        FanousSidebarToggle()
                        FanousWindowTitle(l10n("app.name"))
                        ToolbarItemGroup(placement: .primaryAction) {
                            if session.isSignedIn {
                                NotificationBellButton(unseenCount: badge.unseenCount) { showNotifications = true }
                            }
                            SettingsMenu(environment: core.environment, telemetry: core.telemetry) { showingBlocked = true }
                            ViewerAccountButton(session: session, showingAccount: $showingAccount)
                        }
                    }
                    .navigationTitle(l10n("app.name"))
                    .fanousWindowTitleHidden()
                    .fanousHeaderBar()
            }
            .environment(\.viewerSubscriptionSession, .init(session) { showingAccount = true })
            .environment(actions)
            .environment(\.openViewerDestination, OpenViewerDestination { open($0) })
            .environment(\.channelLive, core.live)
            .environment(\.viewerSubscriptions, .init(core))
            .sheet(isPresented: $showingBlocked) {
                BlockedListSheet(store: .shared)
            }
            .sheet(isPresented: $showingAccount) {
                ViewerAccountSheet(session: session, openChannel: { open(.channel($0)) }) {
                    if session.isSignedIn { ViewerAccountLinks(core: core).id(session.generation) }
                }
            }
            .sheet(isPresented: $showNotifications) {
                NotificationsSheetView(
                    service: core.notifications, quietHoursEnabled: features.isOn(.quietHours), onOpenItem: openNotification
                ) {
                    badge = $0
                }
                .frame(minWidth: 520, minHeight: 480)
            }
            .sheet(item: Binding(get: { session.profileGate.pendingAccount }, set: { _ in })) { account in
                CreateProfileSheet(
                    account: account,
                    gate: session.profileGate,
                    onCreated: { accountID, displayName in
                        session.didCreateVideosProfile(accountID: accountID, displayName: displayName)
                    },
                    onSignOut: { await session.signOut() }
                )
            }
            .overlay(alignment: .bottom) { ViewerNoticeToast(session: session, hidden: showingAccount) }
            .task {
                await core.telemetry.flush()
                if session.phase == .loading { await session.start() }
            }
            // A page to open at launch (`-AUNOpenChannel <id>`), for UI automation.
            .task { if let destination = ViewerDestination.launch() { open(destination) } }
            .task { OpenedNotification.shared.openForAutomation() }
            .opensSystemNotifications(core: core, open: open) { badge = $0 }
            // Again after every sign-in and sign-out.
            .task(id: session.generation) {
                if !session.isSignedIn, selection == "library" { selection = "home" }
                if let loaded = try? await core.events.viewerFeatures() { features = loaded }
                badge = NotificationBadge()
                if session.isSignedIn, let loaded = try? await core.notifications.badge() { badge = loaded }
            }
            .task(id: session.generation) {
                await ViewerOwnershipStore.shared.load(core: core, userID: session.isSignedIn ? session.account?.id : nil)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { core.telemetry.persist() }
                if phase == .active {
                    Task {
                        await core.telemetry.flush()
                        if session.isSignedIn { await session.profileGate.check(account: session.account) }
                    }
                }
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
            if selection == "shorts", let service = core.catalog as? any ShortsServing {
                NavigationStack {
                    ViewerShortsView(
                        service: service, catalog: core.catalog, environment: core.environment,
                        openVideo: { open(.video($0)) })
                }
                .id(shortsVisit)
            } else if selection == "more" {
                NavigationStack {
                    ViewerMoreView(
                        core: core, signedIn: session.isSignedIn, features: features, openLibrary: openLibrary, open: open)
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
                        .navigationDestination(for: ViewerDestination.self, destination: shorts)
                }
            }
        }

        @ViewBuilder private func shorts(_ destination: ViewerDestination) -> some View {
            if let service = core.catalog as? any ShortsServing {
                if case .short(let queue) = destination {
                    ViewerShortsView(
                        service: service, catalog: core.catalog, environment: core.environment, queue: queue,
                        openVideo: { open(.video($0)) })
                } else {
                    ShortsListView(service: service, open: open)
                }
            }
        }

        private func open(_ destination: ViewerDestination) {
            switch destination {
            case .liveList: selection = "live"
            case .library: openLibrary(nil)
            case .explore: selection = "explore"
            case .search: selection = "search"
            case .subscriptions: selection = "more"
            case .short, .shortsList:
                if selection != "home" {
                    homePath = []
                    selection = "home"
                }
                homePath.append(destination)
            case .video, .live, .channel, .channelPosts, .post: openWindow(id: Self.watchWindowID, value: destination)
            }
        }

        private func openNotification(_ item: OpenedNotification.Item) {
            ViewerNotificationTarget.open(
                item.action, site: core.environment.webBaseURL, language: l10n.language, screen: open,
                page: { openURL($0) })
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
        private let session: ViewerSession
        private let destination: ViewerDestination
        private let core: CoreBridge

        /// `session`: the app's one viewer session, so like, subscribe, save and report act as the signed-in viewer.
        public init(destination: ViewerDestination, core: CoreBridge, session: ViewerSession) {
            self.session = session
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
                case .channel(let id): channel(id, posts: false)
                case .channelPosts(let id): channel(id, posts: true)
                case .post(let id): NavigationStack { ViewerPostScreen(id: id, actions: actions, openVideo: openVideo) }
                // These open in the main window.
                case .liveList, .library, .short, .shortsList, .explore, .search, .subscriptions: EmptyView()
                }
            }
            .environment(actions)
            .environment(\.viewerSubscriptionSession, .init(session))
            .task(id: session.generation) {
                // A restored watch window can be the only open window.
                let userID = actions.currentUserID
                if ViewerOwnershipStore.shared.ownership.userID != userID {
                    await ViewerOwnershipStore.shared.load(core: core, userID: userID)
                }
            }
            .environment(
                \.openViewerDestination, OpenViewerDestination { openWindow(id: ViewerRootView.watchWindowID, value: $0) }
            )
            .environment(\.channelLive, core.live)
            .environment(\.viewerSubscriptions, .init(core))
            // It can be the only open window.
            .opensSystemNotifications(core: core) { openWindow(id: ViewerRootView.watchWindowID, value: $0) }
            .frame(minWidth: 860, minHeight: 480)
            // The window title in the app's language («الأمة الآن»), not the system's bundle name.
            .navigationTitle(l10n("app.name"))
            .toolbar { FanousWindowTitle(l10n("app.name")) }
            .fanousWindowTitleHidden()
            .fanousHeaderBar()
        }

        private func channel(_ id: String, posts: Bool) -> some View {
            NavigationStack { ViewerChannelScreen(id: id, posts: posts, core: core, openVideo: openVideo) }
        }

        private func openVideo(_ id: String) {
            openWindow(id: ViewerRootView.watchWindowID, value: ViewerDestination.video(id))
        }
    }

    enum SkipKey {
        /// The media timeline runs left to right in every language.
        static func delta(isRightArrow: Bool) -> Double {
            isRightArrow ? PlayerController.skipInterval : -PlayerController.skipInterval
        }
    }
#endif
