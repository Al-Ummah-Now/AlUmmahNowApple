#if os(iOS)
    import AUNAccount
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// iPhone and iPad shell.
    public struct ViewerRootView: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.scenePhase) private var scenePhase
        @Environment(\.openURL) private var openURL
        /// A path of any screen: the app's destinations and the library's own pages (`LibraryRoute`).
        @State private var path = NavigationPath()
        @State private var showingBlocked = false
        @State private var badge = NotificationBadge()
        @State private var features = UserFeatures.none
        @State private var showingAccount = false
        @State private var showNotifications = false
        @State private var showEvents = false
        @Environment(\.horizontalSizeClass) private var sizeClass
        @State private var section: String? = ViewerBootstrap.reviewDestination
        @State private var actions: ViewerActions
        private let core: CoreBridge
        private let session: ViewerSession

        /// `initial` opens a page at launch (`-AUNOpenVideo <id>`, `-AUNOpenLive <id>`), for UI automation.
        public init(core: CoreBridge, session: ViewerSession, initial: ViewerDestination? = .launch()) {
            self.core = core
            self.session = session
            _actions = State(initialValue: ViewerActions(core: core, session: session))
            _path = State(initialValue: NavigationPath(initial.map { [$0] } ?? []))
        }

        /// Room for iPadOS's window resize corner under scrolled content.
        private static var corner: CGFloat { UIDevice.current.userInterfaceIdiom == .pad ? 12 : 0 }

        public var body: some View {
            Group {
                if sizeClass == .regular {
                    NavigationSplitView {
                        List(selection: $section) {
                            ForEach(sections, id: \.id) { item in
                                sidebarRow(item)
                            }
                        }
                        // The selected row's outline is drawn in the tint: in its fill's colour it is part of the fill.
                        .tint(Fanous.part(\.drawerActiveBg))
                        .contentMargins(.top, FanousScale.spacingMd, for: .scrollContent)
                        // The header across the whole window. The status bar has one look for all of it, taken from the
                        // sidebar: in light mode the battery was black on the dark header beside it, 1.43:1.
                        .fanousHeaderBar()
                    } detail: {
                        sectionStack(section ?? "home")
                    }
                } else {
                    TabView(selection: $section) {
                        ForEach(sections, id: \.id) { item in
                            sectionStack(item.id)
                                .tabItem { Label(l10n(item.key), systemImage: item.icon) }
                                .tag(Optional(item.id))
                        }
                    }
                }
            }
            .environment(\.viewerSubscriptionSession, .init(session) { showingAccount = true })
            .environment(actions)
            .environment(\.openViewerDestination, OpenViewerDestination { path.append($0) })
            .environment(\.channelLive, core.live)
            .environment(\.viewerSubscriptions, .init(core))
            .sheet(isPresented: $showingBlocked) {
                BlockedListSheet(store: .shared)
            }
            .sheet(isPresented: $showingAccount) {
                ViewerAccountSheet(session: session, openChannel: { path.append(ViewerDestination.channel($0)) }) {
                    if session.isSignedIn { ViewerAccountLinks(core: core).id(session.generation) }
                }
            }
            .overlay(alignment: .bottom) { ViewerNoticeToast(session: session, hidden: showingAccount) }
            .sheet(isPresented: $showNotifications) {
                NotificationsSheetView(
                    service: core.notifications,
                    quietHoursEnabled: features.isOn(.quietHours),
                    onOpenItem: { open(notification: $0.action) { path.append($0) } }
                ) { badge = $0 }
            }
            .sheet(isPresented: $showEvents) {
                EventsCalendarSheetView(environment: core.environment, service: core.events)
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
            .task {
                await core.telemetry.flush()
                if session.phase == .loading { await session.start() }
            }
            // Again after every sign-in and sign-out: what the header shows depends on who is signed in.
            .task(id: session.generation) {
                if let loadedFeatures = try? await core.events.viewerFeatures() {
                    features = loadedFeatures
                }
                badge = NotificationBadge()
                if session.isSignedIn, let loadedBadge = try? await core.notifications.badge() {
                    badge = loadedBadge
                }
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
            // Signing out closes the library and every page under it.
            .onChange(of: session.isSignedIn) { _, signedIn in
                if !signedIn, section == "more" { path = NavigationPath() }
            }
            .onOpenURL { url in
                if let destination = ViewerLinks.destination(for: url) { show(destination) }
            }
            .task { OpenedNotification.shared.openForAutomation() }
            // A tap on a system notification, also the one that started the app.
            .onChange(of: OpenedNotification.shared.item, initial: true) {
                guard let item = OpenedNotification.shared.take() else { return }
                open(notification: item.action) { show($0) }
                guard let id = item.id else { return }
                Task { if let counts = try? await core.notifications.setRead(true, ids: [id]) { badge = counts } }
            }
        }

        /// From outside the app: over whatever is open.
        private func show(_ destination: ViewerDestination) {
            (showNotifications, showEvents, showingAccount, showingBlocked) = (false, false, false, false)
            path = NavigationPath([destination])
        }

        private func open(notification action: String, screen: (ViewerDestination) -> Void) {
            switch ViewerNotificationTarget(
                action: action, site: core.environment.webBaseURL, language: l10n.language)
            {
            case .screen(let destination): screen(destination)
            case .page(let url): openURL(url)
            case nil: AUNLog.network.error("A notification without a page")
            }
        }

        private var sections: [(id: String, key: String, icon: String)] {
            var items = [("home", "home.title", "house")]
            if core.catalog is any ViewerExploring { items.append(("explore", "viewer.explore.title", "safari")) }
            if core.catalog is any ViewerSearching { items.append(("search", "viewer.search.title", "magnifyingglass")) }
            items.append(("more", "viewer.more.title", "ellipsis"))
            return items
        }

        /// iPad's sidebar row, selected in the theme's active-drawer colours. The system selection fills the row with
        /// the tint, which is gold in the dark themes, and writes white on it (about 1.6:1).
        private func sidebarRow(_ item: (id: String, key: String, icon: String)) -> some View {
            let selected = (section ?? "home") == item.id
            return Label(l10n(item.key), systemImage: item.icon)
                .foregroundStyle(selected ? AnyShapeStyle(Fanous.part(\.drawerActiveText)) : AnyShapeStyle(Fanous.textPrimary))
                .listRowBackground(
                    Rectangle().fill(selected ? AnyShapeStyle(Fanous.part(\.drawerActiveBg)) : AnyShapeStyle(Color.clear))
                )
                .tag(item.id)
                .accessibilityIdentifier("section-\(item.id)")
        }

        @ViewBuilder private func sectionStack(_ id: String) -> some View {
            NavigationStack(
                path: Binding(get: { section == id ? path : NavigationPath() }, set: { if section == id { path = $0 } })
            ) {
                Group {
                    switch id {
                    case "search":
                        if let service = core.catalog as? any ViewerSearching {
                            ViewerSearchView(service: service, environment: core.environment) {
                                path.append(ViewerDestination.video($0))
                            }
                        }
                    case "explore":
                        if let service = core.catalog as? any ViewerExploring {
                            ViewerExploreView(
                                live: core.live, openLive: { path.append(ViewerDestination.live($0)) }, service: service
                            ) {
                                path.append(ViewerDestination.video($0))
                            }
                        }
                    case "more":
                        ViewerMoreView(
                            core: core, signedIn: session.isSignedIn, features: features,
                            openLibrary: { route in
                                path.append(ViewerDestination.library)
                                if let route { path.append(route) }
                            }
                        ) { path.append($0) }
                        .id(session.generation)
                    default: HomeView(core: core) { path.append($0) }
                    }
                }
                .navigationTitle(l10n(sections.first { $0.id == id }?.key ?? "home.title"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if features.isOn(.eventCalendar) {
                            Button {
                                showEvents = true
                            } label: {
                                Image(systemName: "calendar")
                                    .font(.system(size: 17, weight: .medium))
                                    .foregroundStyle(Fanous.part(\.navIcon))
                                    .accessibilityLabel(l10n("events.title"))
                            }
                            .accessibilityIdentifier("events-button")
                        }
                        if session.isSignedIn {
                            NotificationBellButton(unseenCount: badge.unseenCount) {
                                showNotifications = true
                            }
                        }
                        SettingsMenu(environment: core.environment, telemetry: core.telemetry) { showingBlocked = true }
                        ViewerAccountButton(session: session, showingAccount: $showingAccount)
                    }
                }
                .fanousHeaderBar()
                .fanousBottomEdge(corner: Self.corner)
                .navigationDestination(for: ViewerDestination.self) { destination in
                    screen(destination)
                        .navigationBarTitleDisplayMode(.inline)
                        .fanousHeaderBar()
                        .fanousBottomEdge(corner: Self.corner)
                }
                .libraryDestinations(actions: actions) { path.append(ViewerDestination.video($0)) }
            }
            .onChange(of: section) { path = NavigationPath() }
        }

        @ViewBuilder private func screen(_ destination: ViewerDestination) -> some View {
            switch destination {
            case .video(let id):
                WatchView(
                    videoID: id, catalog: core.catalog, webBaseURL: core.environment.webBaseURL,
                    siteOrigin: core.environment.apiBaseURL, offlineDownloads: core.offlineDownloads, auth: core.auth,
                    openVideo: { path.append(ViewerDestination.video($0)) }
                )
                .toolbar(.hidden, for: .tabBar)
            case .live(let id): LiveWatchView(streamID: id, core: core)
            case .liveList: LiveListView(live: core.live) { path.append(ViewerDestination.live($0.id)) }
            case .library: ViewerLibraryView(actions: actions) { path.append(ViewerDestination.video($0)) }
            case .channel(let id): ViewerChannelScreen(id: id, core: core) { path.append(ViewerDestination.video($0)) }
            case .channelPosts(let id):
                ViewerChannelScreen(id: id, posts: true, core: core) { path.append(ViewerDestination.video($0)) }
            case .post(let id): ViewerPostScreen(id: id, actions: actions) { path.append(ViewerDestination.video($0)) }
            case .short(let queue):
                if let service = core.catalog as? any ShortsServing {
                    ViewerShortsView(
                        service: service, catalog: core.catalog, environment: core.environment, queue: queue,
                        openVideo: { path.append(ViewerDestination.video($0)) })
                }
            case .shortsList:
                if let service = core.catalog as? any ShortsServing { ShortsListView(service: service) { path.append($0) } }
            }
        }
    }
#endif
