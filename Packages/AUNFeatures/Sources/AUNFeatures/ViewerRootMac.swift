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
        /// The pages over the open section: the library's own, all Shorts and the player.
        @State private var path = NavigationPath()
        /// How deep the Short on screen is in the path.
        @State private var shortDepth: Int?
        /// One more each time Shorts is pressed.
        @State private var shortsVisit = 0
        @State private var shortSheets = ShortSheets()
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
                    FanousSidebarRow(l10n("home.title"), icon: "house", selected: marked == "home") {
                        select("home")
                    }
                    .accessibilityIdentifier("section-home")
                    FanousSidebarRow(
                        l10n(ViewerSection.shorts.key), icon: ViewerSection.shorts.icon, selected: marked == "shorts"
                    ) {
                        // From the newest, also when it is open.
                        shortsVisit += 1
                        select("shorts")
                    }
                    .accessibilityIdentifier("section-shorts")
                    if core.catalog is any ViewerExploring {
                        FanousSidebarRow(l10n("viewer.explore.title"), icon: "safari", selected: marked == "explore") {
                            select("explore")
                        }
                    }
                    if core.catalog is any ViewerSearching {
                        FanousSidebarRow(l10n("viewer.search.title"), icon: "magnifyingglass", selected: marked == "search") {
                            select("search")
                        }
                    }
                    FanousSidebarRow(l10n("viewer.more.title"), icon: "ellipsis", selected: marked == "more") {
                        select("more")
                    }
                    if session.isSignedIn {
                        FanousSidebarRow(
                            l10n("viewer.library.title"), icon: "play.square.stack", selected: marked == "library"
                        ) {
                            openLibrary(nil)
                        }
                        .accessibilityIdentifier("library-button")
                    }
                    if hasLive || selection == "live" {
                        FanousSidebarRow(
                            l10n("live.title"), icon: "dot.radiowaves.left.and.right", selected: marked == "live"
                        ) {
                            select("live")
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
            .shortSheets(shortSheets, actions: actions)
            .environment(actions)
            .environment(\.openViewerDestination, OpenViewerDestination { open($0) })
            .environment(\.channelLive, core.live)
            .environment(\.viewerSubscriptions, .init(core))
            .onChange(of: VideoWindows.shared.short, initial: true) {
                if let queue = VideoWindows.shared.takeShort() { open(.short(queue)) }
            }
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
                if !session.isSignedIn, selection == "library" { select("home") }
                if let loaded = try? await core.events.viewerFeatures() { features = loaded }
                badge = NotificationBadge()
                if session.isSignedIn, let loaded = try? await core.notifications.badge() { badge = loaded }
            }
            .task(id: session.generation) { await ViewerBlockStore.shared.follow(core, session) }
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

        private var detail: some View {
            NavigationStack(path: $path) {
                section
                    .navigationDestination(for: ViewerDestination.self, destination: shorts)
                    .libraryDestinations(actions: actions) { open(.video($0)) }
            }
            .id(stackID)
            .onChange(of: path.count) { _, count in
                if let shortDepth, count < shortDepth { self.shortDepth = nil }
            }
        }

        /// Each section starts its own stack: Shorts at every press, More with every account.
        private var stackID: String {
            switch selection {
            case "shorts": "shorts-\(shortsVisit)"
            case "more": "more-\(session.generation)"
            default: selection ?? "home"
            }
        }

        @ViewBuilder private var section: some View {
            if selection == "shorts" {
                player(nil)
            } else if selection == "more" {
                ViewerMoreView(
                    core: core, signedIn: session.isSignedIn, features: features, openLibrary: openLibrary, open: open)
            } else if selection == "library", session.isSignedIn {
                ViewerLibraryView(actions: actions) { open(.video($0)) }
            } else if selection == "explore", let service = core.catalog as? any ViewerExploring {
                ViewerExploreView(live: core.live, openLive: { open(.live($0)) }, service: service) { open(.video($0)) }
            } else if selection == "search", let search = core.catalog as? any ViewerSearching {
                ViewerSearchView(service: search, environment: core.environment) { open(.video($0)) }
            } else if selection == "live" {
                LiveListView(live: core.live) { open(.live($0.id)) }
            } else {
                HomeView(core: core, hasLive: $hasLive, open: open)
            }
        }

        @ViewBuilder private func shorts(_ destination: ViewerDestination) -> some View {
            if case .short(let queue) = destination {
                player(queue)
            } else if let service = core.catalog as? any ShortsServing {
                ShortsListView(service: service)
            }
        }

        @ViewBuilder private func player(_ queue: ShortsQueue?) -> some View {
            if let service = core.catalog as? any ShortsServing {
                ViewerShortsView(
                    service: service, catalog: core.catalog, environment: core.environment, queue: queue,
                    openVideo: { open(.video($0)) })
            }
        }

        /// The section the sidebar marks: Shorts while a Short is on screen, wherever it was opened.
        private var marked: String? { shortDepth == path.count ? "shorts" : selection }

        private func select(_ section: String) {
            path = NavigationPath()
            shortDepth = nil
            selection = section
        }

        private func open(_ destination: ViewerDestination) {
            switch destination {
            case .liveList: select("live")
            case .library: openLibrary(nil)
            case .explore: select("explore")
            case .search: select("search")
            case .subscriptions: select("more")
            case .short:
                path.append(destination)
                shortDepth = path.count
            case .shortsList: path.append(destination)
            case .video, .live, .channel, .channelPosts, .post: openWindow(id: Self.watchWindowID, value: destination)
            }
        }

        private func openNotification(_ item: OpenedNotification.Item) {
            ViewerNotificationTarget.open(
                item.action, site: core.environment.webBaseURL, language: l10n.language, screen: open,
                page: { openURL($0) })
        }

        private func openLibrary(_ route: LibraryRoute?) {
            select("library")
            if let route { path.append(route) }
        }

        public static let watchWindowID = "watch"
    }

    /// One video window. Space plays or pauses, and arrow keys skip in the reading direction.
    public struct WatchWindow: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.openWindow) private var openWindow
        @Environment(\.dismiss) private var dismiss
        @State private var actions: ViewerActions
        @State private var path: [ViewerDestination] = []
        /// The Short that this window's video turned out to be, while no window with the menu is open.
        @State private var short: ShortsQueue?
        @State private var shortSheets = ShortSheets()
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
                if case .live(let id) = destination {
                    LiveWatchView(streamID: id, core: core)
                } else {
                    // In a stack, so the channel row and the Up next cards' channel names open the channel here.
                    NavigationStack(path: $path) {
                        page.navigationDestination(for: ViewerDestination.self) { opened in
                            if case .short(let queue) = opened { player(queue, back: nil) }
                        }
                    }
                }
            }
            .shortSheets(shortSheets, actions: actions)
            .environment(actions)
            .environment(\.viewerSubscriptionSession, .init(session))
            .onAppear {
                switch destination {
                case .video, .live: VideoWindows.shared.opened += 1
                default: break
                }
            }
            .task(id: session.generation) {
                // A restored watch window can be the only open window.
                let userID = actions.currentUserID
                if ViewerOwnershipStore.shared.ownership.userID != userID {
                    await ViewerOwnershipStore.shared.load(core: core, userID: userID)
                }
            }
            .environment(
                \.openViewerDestination, OpenViewerDestination { open($0) }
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

        @ViewBuilder private var page: some View {
            switch destination {
            case .video(let id):
                if let short {
                    player(short, back: { dismiss() })
                } else {
                    WatchView(
                        videoID: id, catalog: core.catalog, webBaseURL: core.environment.webBaseURL,
                        siteOrigin: core.environment.apiBaseURL, offlineDownloads: core.offlineDownloads,
                        auth: core.auth, openVideo: openVideo, openShort: { play(ShortsQueue($0)) })
                }
            case .short(let queue): player(queue, back: { dismiss() })
            case .channel(let id): ViewerChannelScreen(id: id, posts: false, core: core, openVideo: openVideo)
            case .channelPosts(let id): ViewerChannelScreen(id: id, posts: true, core: core, openVideo: openVideo)
            case .post(let id): ViewerPostScreen(id: id, actions: actions, openVideo: openVideo)
            // These open in the main window.
            case .live, .liveList, .library, .shortsList, .explore, .search, .subscriptions: EmptyView()
            }
        }

        /// The window's video is a Short: it plays beside the menu, and this window has nothing left to show. Without a window
        /// that has the menu it plays here.
        private func play(_ queue: ShortsQueue) {
            guard let main = VideoWindows.main else { return short = queue }
            VideoWindows.shared.short = queue
            main.makeKeyAndOrderFront(nil)
            dismiss()
        }

        @ViewBuilder private func player(_ queue: ShortsQueue, back: (() -> Void)?) -> some View {
            if let service = core.catalog as? any ShortsServing {
                ViewerShortsView(
                    service: service, catalog: core.catalog, environment: core.environment, queue: queue, back: back,
                    openVideo: openVideo)
            }
        }

        /// A Short plays in this window, over the page it was opened from; everything else has its own.
        private func open(_ opened: ViewerDestination) {
            if opened.isShort {
                path.append(opened)
            } else {
                openWindow(id: ViewerRootView.watchWindowID, value: opened)
            }
        }

        private func openVideo(_ id: String) {
            openWindow(id: ViewerRootView.watchWindowID, value: ViewerDestination.video(id))
        }
    }

    /// What the app's windows tell each other.
    @MainActor @Observable
    final class VideoWindows {
        static let shared = VideoWindows()
        /// One more for each window that opens with a video of its own: a Short that plays elsewhere pauses.
        var opened = 0
        /// A Short for the main window, the one with the menu.
        var short: ShortsQueue?

        /// The window with the menu. SwiftUI names a window after its group; the main group has no id of its own:
        /// with one, macOS remembers a closed menu for the next launch.
        static var main: NSWindow? {
            NSApp.windows.first {
                guard $0.isVisible || $0.isMiniaturized, let name = $0.identifier?.rawValue else { return false }
                return name.contains("AppWindow") && !name.hasPrefix(ViewerRootView.watchWindowID)
            }
        }

        /// Only one of several main windows gets it.
        func takeShort() -> ShortsQueue? {
            defer { short = nil }
            return short
        }
    }

    enum SkipKey {
        /// The media timeline runs left to right in every language.
        static func delta(isRightArrow: Bool) -> Double {
            isRightArrow ? PlayerController.skipInterval : -PlayerController.skipInterval
        }
    }
#endif
