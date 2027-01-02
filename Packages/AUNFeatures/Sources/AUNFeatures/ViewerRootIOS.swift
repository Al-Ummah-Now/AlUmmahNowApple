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
        @Environment(\.fanous) private var theme
        /// The layout on screen, a step behind `sizeClass`: what is open is handed over first.
        @State private var isWide: Bool?
        @State private var section = ViewerBootstrap.reviewDestination
        /// One more each time Shorts is pressed.
        @State private var shortsVisit = 0
        /// The Short opened in the phone's Shorts tab, and the page Back returns to. Without them the tab was pressed.
        @State private var shortsQueue: ShortsQueue?
        @State private var origin: Origin?
        /// What plays in the Shorts section, and in each Short opened over a page.
        @State private var shortsStage: ShortsStage?
        @State private var openShorts: [OpenShort] = []
        @State private var shortSheets = ShortSheets()
        @State private var actions: ViewerActions
        private let core: CoreBridge
        private let session: ViewerSession
        private let initialShort: ShortsQueue?

        /// A page as it was left, to come back to.
        private struct Origin {
            let section: String
            var path: NavigationPath
        }

        /// A Short over a page, and how deep it is in the path.
        private struct OpenShort {
            let depth: Int
            let queue: ShortsQueue
            let stage: ShortsStage?
        }

        /// `initial` opens a page at launch (`-AUNOpenVideo <id>`, `-AUNOpenLive <id>`), for UI automation.
        public init(core: CoreBridge, session: ViewerSession, initial: ViewerDestination? = .launch()) {
            self.core = core
            self.session = session
            _actions = State(initialValue: ViewerActions(core: core, session: session))
            _shortsStage = State(initialValue: Self.stage(core, queue: nil))
            if case .short(let queue) = initial {
                initialShort = queue
            } else {
                initialShort = nil
                _path = State(initialValue: NavigationPath(initial.map { [$0] } ?? []))
            }
        }

        /// Room for iPadOS's window resize corner under scrolled content.
        private static var corner: CGFloat { UIDevice.current.userInterfaceIdiom == .pad ? 12 : 0 }

        public var body: some View {
            // Not a group: what stands around it, as an open sheet, stays when the layout changes.
            ZStack {
                if !hasPhoneBar {
                    NavigationSplitView {
                        List(selection: menuChoice) {
                            ForEach(sections, id: \.id) { item in
                                sidebarRow(item)
                            }
                        }
                        // The selected row's outline is drawn in the tint: in its fill's colour it is part of the fill.
                        .tint(marked == section ? AnyShapeStyle(Fanous.part(\.drawerActiveBg)) : AnyShapeStyle(Color.clear))
                        .contentMargins(.top, FanousScale.spacingMd, for: .scrollContent)
                        // The header across the whole window. The status bar has one look for all of it, taken from the
                        // sidebar: in light mode the battery was black on the dark header beside it, 1.43:1.
                        .fanousHeaderBar()
                    } detail: {
                        sectionStack(section)
                    }
                } else {
                    TabView(selection: Binding(get: { section }, set: { select($0) })) {
                        ForEach(sections, id: \.id) { item in
                            sectionStack(item.id)
                                .tint(Fanous.link)
                                .tabItem {
                                    Label {
                                        Text(l10n(item.key))
                                    } icon: {
                                        FanousIcon.image(item.icon)
                                    }
                                }
                                .tag(item.id)
                        }
                    }
                    // The chosen section's name, which is on black while a Short plays.
                    .tint(barColor)
                }
            }
            .environment(\.hasPhoneBar, hasPhoneBar)
            .shortSheets(shortSheets, actions: actions)
            .environment(\.viewerSubscriptionSession, .init(session) { showingAccount = true })
            .environment(actions)
            .environment(\.openViewerDestination, OpenViewerDestination { open($0) })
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
                    onOpenItem: { open(notification: $0.action) { open($0) } }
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
            // Signing out closes the library and every page under it.
            .onChange(of: session.isSignedIn) { _, signedIn in
                guard !signedIn else { return }
                let personal = [ViewerSection.more, .you, .subscriptions].map(\.id)
                if personal.contains(section) { path = NavigationPath() }
                if let origin, personal.contains(origin.section) { self.origin?.path = NavigationPath() }
            }
            .onChange(of: path.count) { _, count in
                openShorts.removeAll { $0.depth > count }
            }
            .onChange(of: sizeClass, initial: true) { adapt() }
            .onOpenURL { url in
                if let destination = ViewerLinks.destination(for: url) { show(destination) }
            }
            .task { if let initialShort { openShort(initialShort) } }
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
            shortSheets.open = nil
            if case .short(let queue) = destination { return openShort(queue) }
            path = NavigationPath([destination])
        }

        /// Every page a card, a list or a notification leads to.
        private func open(_ destination: ViewerDestination) {
            if case .short(let queue) = destination { openShort(queue) } else { path.append(destination) }
        }

        /// On a phone the player is the Shorts tab, with the way back to the page it was opened from. With a side menu, and
        /// from a page inside Shorts, it opens over that page.
        private func openShort(_ queue: ShortsQueue) {
            let stage = Self.stage(core, queue: queue)
            if hasPhoneBar, section != ViewerSection.shorts.id {
                playInBar(queue, stage)
            } else {
                openShorts.append(OpenShort(depth: path.count + 1, queue: queue, stage: stage))
                path.append(ViewerDestination.short(queue))
            }
        }

        private func playInBar(_ queue: ShortsQueue, _ stage: ShortsStage?) {
            origin = Origin(section: section, path: path)
            (shortsQueue, shortsStage) = (queue, stage)
            shortsVisit += 1
            path = NavigationPath()
            section = ViewerSection.shorts.id
        }

        private static func stage(_ core: CoreBridge, queue: ShortsQueue?) -> ShortsStage? {
            (core.catalog as? any ShortsServing).map { ShortsStage(service: $0, queue: queue) }
        }

        /// The window has become wide or narrow: what is open goes on in the other layout.
        private func adapt() {
            let wide = Self.isWide(sizeClass)
            guard wide != isWide else { return }
            if isWide != nil { ([shortsStage] + openShorts.map(\.stage)).forEach { $0?.move() } }
            isWide = wide
            let short = openShorts.last { $0.depth == path.count }
            guard !wide, let short, section != ViewerSection.shorts.id else { return fitSections() }
            // On a phone the Short over a page is the Shorts section, with the way back to that page.
            path.removeLast()
            openShorts.removeLast()
            fitSections()
            playInBar(short.queue, short.stage)
        }

        /// A phone on its side is as wide as some of these, and keeps its bar.
        private static func isWide(_ sizeClass: UserInterfaceSizeClass?) -> Bool {
            sizeClass == .regular && UIDevice.current.userInterfaceIdiom != .phone
        }

        /// From the player back to the page the Short was opened from, as it was.
        private func leaveShorts() {
            guard let origin else { return }
            (section, path) = (origin.section, origin.path)
            self.origin = nil
            fitSections()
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

        /// The phone's bar; a window with room has the side menu instead.
        private var hasPhoneBar: Bool { !(isWide ?? Self.isWide(sizeClass)) }

        private var sections: [ViewerSection] { hasPhoneBar ? ViewerSection.phoneBar : ViewerSection.menu }

        /// Shorts starts at the newest every time it is pressed, in place of what is open over it.
        private func select(_ id: String) {
            if id == ViewerSection.shorts.id {
                shortsVisit += 1
                shortsQueue = nil
                shortsStage = Self.stage(core, queue: nil)
            }
            if id != section || id == ViewerSection.shorts.id || !openShorts.isEmpty { path = NavigationPath() }
            (origin, openShorts) = (nil, [])
            section = id
        }

        /// The section the page beside the menu belongs to. It stays as a Short opens over that page, though the menu then marks
        /// Shorts: a change here makes the system empty the page's stack, and the Short was gone before it was seen.
        private var menuChoice: Binding<String?> {
            Binding {
                section
            } set: { id in
                if let id, id != section { select(id) }
            }
        }

        /// The section the side menu marks: Shorts while a Short is on screen, wherever it was opened.
        private var marked: String { hasShortOnTop ? ViewerSection.shorts.id : section }

        private var hasShortOnTop: Bool { openShorts.contains { $0.depth == path.count } }

        private var barColor: Color {
            let isPlaying = hasShortOnTop || (section == ViewerSection.shorts.id && path.isEmpty)
            return Color((isPlaying ? FanousTheme(theme.id, dark: true) : theme).colors.link)
        }

        /// Moves the open page to where this layout has it.
        private func fitSections() {
            let place = ViewerSection.place(section, inPhoneBar: hasPhoneBar)
            section = place.section
            if let page = place.page, path.isEmpty { path = NavigationPath([page]) }
        }

        /// iPad's sidebar row, selected in the theme's active-drawer colours. The system selection fills the row with
        /// the tint, which is gold in the dark themes, and writes white on it (about 1.6:1).
        private func sidebarRow(_ item: ViewerSection) -> some View {
            let selected = marked == item.id
            return Label {
                Text(l10n(item.key))
            } icon: {
                FanousIcon(item.icon)
            }
            .foregroundStyle(selected ? AnyShapeStyle(Fanous.part(\.drawerActiveText)) : AnyShapeStyle(Fanous.textPrimary))
            .listRowBackground(
                Rectangle().fill(selected ? AnyShapeStyle(Fanous.part(\.drawerActiveBg)) : AnyShapeStyle(Color.clear))
            )
            .tag(item.id)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            // The list tells nothing when its chosen row is pressed again, and nothing of a row that hears taps itself.
            .simultaneousGesture(TapGesture().onEnded { select(item.id) })
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityRemoveTraits(selected ? [] : .isSelected)
            .accessibilityIdentifier("section-\(item.id)")
        }

        /// The player on a phone has only its own two buttons.
        private func hasHeader(_ id: String) -> Bool { !hasPhoneBar || id != ViewerSection.shorts.id }

        private var wayBack: (() -> Void)? { origin == nil ? nil : { leaveShorts() } }

        /// The page behind the player stays as it was, down to its scroll position.
        private func stackPath(_ id: String) -> Binding<NavigationPath> {
            Binding {
                if section == id { return path }
                guard let origin, origin.section == id else { return NavigationPath() }
                return origin.path
            } set: {
                if section == id { path = $0 }
            }
        }
    }

    // MARK: Its pages

    extension ViewerRootView {
        @ToolbarContentBuilder private var headerButtons: some ToolbarContent {
            if hasPhoneBar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        path.append(ViewerDestination.search)
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(Fanous.part(\.navIcon))
                            .accessibilityLabel(l10n("viewer.search.title"))
                    }
                    .accessibilityIdentifier("search-button")
                }
                if #available(iOS 26.0, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
            }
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

        @ViewBuilder private func sectionStack(_ id: String) -> some View {
            NavigationStack(path: stackPath(id)) {
                Group {
                    switch id {
                    case "search": search
                    case "explore": explore
                    case "shorts": shorts(shortsQueue, stage: shortsStage, back: wayBack).id(shortsVisit)
                    case "subscriptions": account(.subscriptions) { subscriptions }
                    case "you":
                        account(.you) {
                            ViewerLibraryView(actions: actions) { path.append(ViewerDestination.video($0)) }
                        }
                    case "more":
                        ViewerMoreView(
                            core: core, signedIn: session.isSignedIn, features: features,
                            openLibrary: { route in
                                path.append(ViewerDestination.library)
                                if let route { path.append(route) }
                            },
                            openExplore: hasPhoneBar ? { path.append(ViewerDestination.explore) } : nil
                        ) { open($0) }
                        .id(session.generation)
                    default:
                        HomeView(
                            core: core, openExplore: hasPhoneBar ? { path.append(ViewerDestination.explore) } : nil
                        ) { open($0) }
                    }
                }
                .navigationTitle(l10n(sections.first { $0.id == id }?.key ?? "home.title"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { if hasHeader(id) { headerButtons } }
                .modifier(HeaderBar(isShown: hasHeader(id)))
                .fanousBottomEdge(corner: Self.corner)
                .navigationDestination(for: ViewerDestination.self) { destination in
                    screen(destination)
                        .navigationBarTitleDisplayMode(.inline)
                        .modifier(HeaderBar(isShown: !hasPhoneBar || !destination.isShort))
                        .fanousBottomEdge(corner: Self.corner)
                }
                .libraryDestinations(actions: actions) { path.append(ViewerDestination.video($0)) }
            }
        }

        @ViewBuilder private var search: some View {
            if let service = core.catalog as? any ViewerSearching {
                ViewerSearchView(
                    service: service, environment: core.environment,
                    openExplore: hasPhoneBar ? { path.append(ViewerDestination.explore) } : nil
                ) { path.append(ViewerDestination.video($0)) }
            }
        }

        @ViewBuilder private var explore: some View {
            if let service = core.catalog as? any ViewerExploring {
                ViewerExploreView(
                    live: core.live, openLive: { path.append(ViewerDestination.live($0)) }, service: service
                ) { path.append(ViewerDestination.video($0)) }
            }
        }

        @ViewBuilder private func shorts(_ queue: ShortsQueue?, stage: ShortsStage?, back: (() -> Void)? = nil) -> some View {
            if let service = core.catalog as? any ShortsServing {
                ViewerShortsView(
                    service: service, catalog: core.catalog, environment: core.environment, queue: queue,
                    stage: stage, back: back, search: hasPhoneBar ? { path.append(ViewerDestination.search) } : nil,
                    openVideo: { path.append(ViewerDestination.video($0)) })
            }
        }

        @ViewBuilder private var subscriptions: some View {
            if let service = core.subscriptions {
                SubscriptionFeedView(service: service, catalog: core.catalog as? any ViewerCollectionsServing) {
                    path.append(ViewerDestination.video($0))
                }
            }
        }

        /// A page of the signed-in viewer; a guest signs in on it.
        @ViewBuilder private func account(_ section: ViewerSection, @ViewBuilder page: () -> some View) -> some View {
            if session.isSignedIn {
                page().id(session.generation)
            } else if session.phase == .loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).fanousPage()
            } else {
                ViewerSignInPage(section: section, session: session)
            }
        }

        @ViewBuilder private func screen(_ destination: ViewerDestination) -> some View {
            switch destination {
            case .video(let id):
                WatchView(
                    videoID: id, catalog: core.catalog, webBaseURL: core.environment.webBaseURL,
                    siteOrigin: core.environment.apiBaseURL, offlineDownloads: core.offlineDownloads, auth: core.auth,
                    ads: core.ads,
                    openVideo: { path.append(ViewerDestination.video($0)) },
                    openShort: { video in
                        if !path.isEmpty { path.removeLast() }
                        openShort(ShortsQueue(video))
                    }
                )
                .toolbar(.hidden, for: .tabBar)
            case .live(let id): LiveWatchView(streamID: id, core: core)
            case .liveList: LiveListView(live: core.live) { path.append(ViewerDestination.live($0.id)) }
            case .library: ViewerLibraryView(actions: actions) { path.append(ViewerDestination.video($0)) }
            case .channel(let id): ViewerChannelScreen(id: id, core: core) { path.append(ViewerDestination.video($0)) }
            case .channelPosts(let id):
                ViewerChannelScreen(id: id, posts: true, core: core) { path.append(ViewerDestination.video($0)) }
            case .post(let id): ViewerPostScreen(id: id, actions: actions) { path.append(ViewerDestination.video($0)) }
            case .short(let queue): shorts(queue, stage: openShorts.last { $0.queue == queue }?.stage)
            case .explore: explore
            case .search: search
            case .subscriptions: account(.subscriptions) { subscriptions }
            case .shortsList:
                if let service = core.catalog as? any ShortsServing { ShortsListView(service: service) }
            }
        }
    }

    /// The app's header, which the phone's player goes without.
    private struct HeaderBar: ViewModifier {
        let isShown: Bool

        func body(content: Content) -> some View { if isShown { content.fanousHeaderBar() } else { content } }
    }
#endif
