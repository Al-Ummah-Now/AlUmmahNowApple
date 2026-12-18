#if os(iOS)
    import AUNAccount
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// iPhone and iPad shell.
    public struct ViewerRootView: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.scenePhase) private var scenePhase
        @State private var path: [ViewerDestination] = []
        @State private var showingBlocked = false
        @State private var badge = NotificationBadge()
        @State private var features = UserFeatures.none
        @State private var showingAccount = false
        @State private var showNotifications = false
        @State private var showDuplicateLibrary = false
        @State private var duplicateCollections: [DuplicateLibraryCollection] = []
        @State private var showEvents = false
        @State private var showingSearch = ViewerBootstrap.reviewSearch
        @State private var showingExplore = ViewerBootstrap.reviewDestination == "explore"
        private let core: CoreBridge
        private let session: ViewerSession

        /// `initial` opens a page at launch (`-AUNOpenVideo <id>`, `-AUNOpenLive <id>`), for UI automation.
        public init(core: CoreBridge, session: ViewerSession, initial: ViewerDestination? = .launch()) {
            self.core = core
            self.session = session
            _path = State(initialValue: initial.map { [$0] } ?? [])
        }

        /// Room for iPadOS's window resize corner under scrolled content.
        private static var corner: CGFloat { UIDevice.current.userInterfaceIdiom == .pad ? 12 : 0 }

        public var body: some View {
            NavigationStack(path: $path) {
                HomeView(core: core) { path.append($0) }
                    .navigationTitle(l10n("app.name"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            if core.catalog is any ViewerExploring {
                                Button {
                                    showingExplore = true
                                } label: {
                                    Image(systemName: "safari").accessibilityLabel(l10n("viewer.explore.title"))
                                }
                            }
                            if core.catalog is any ViewerSearching {
                                Button {
                                    showingSearch = true
                                } label: {
                                    Image(systemName: "magnifyingglass").accessibilityLabel(l10n("viewer.search.title"))
                                }
                            }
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
                            if !duplicateCollections.isEmpty {
                                Button {
                                    showDuplicateLibrary = true
                                } label: {
                                    Image(systemName: "books.vertical")
                                        .accessibilityLabel(l10n("duplicates.library"))
                                }
                                .accessibilityIdentifier("viewer-duplicate-library")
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
                    .fanousNavigationBar()
                    .fanousBottomEdge(corner: Self.corner)
                    .navigationDestination(isPresented: $showingExplore) {
                        if let service = core.catalog as? any ViewerExploring {
                            ViewerExploreView(live: core.live, openLive: { path.append(.live($0)) }, service: service) {
                                path.append(.video($0))
                            }
                        }
                    }
                    .navigationDestination(isPresented: $showingSearch) {
                        if let search = core.catalog as? any ViewerSearching {
                            ViewerSearchView(service: search, environment: core.environment) { path.append(.video($0)) }
                        }
                    }
                    .navigationDestination(for: ViewerDestination.self) { destination in
                        screen(destination)
                            .navigationBarTitleDisplayMode(.inline)
                            .fanousNavigationBar()
                            .fanousBottomEdge(corner: Self.corner)
                    }
            }
            .fullScreenCover(isPresented: $showDuplicateLibrary) {
                if let service = core.duplicates {
                    ViewerDuplicateLibrary(service: service, collections: duplicateCollections) {
                        showDuplicateLibrary = false
                        duplicateCollections = []
                        duplicateCollections = (try? await core.loadDuplicateLibrary()) ?? []
                    }
                }
            }
            .sheet(isPresented: $showingBlocked) {
                BlockedListSheet(store: .shared)
            }
            .sheet(isPresented: $showingAccount) {
                ViewerAccountSheet(session: session)
            }
            .overlay(alignment: .bottom) { ViewerNoticeToast(session: session, hidden: showingAccount) }
            .sheet(isPresented: $showNotifications) {
                NotificationsSheetView(
                    service: core.notifications,
                    quietHoursEnabled: features.isOn(.quietHours)
                ) { badge = $0 }
            }
            .sheet(isPresented: $showEvents) {
                EventsCalendarSheetView(environment: core.environment, service: core.events)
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
                async let collections = try? core.loadDuplicateLibrary()
                badge = NotificationBadge()
                if session.isSignedIn, let loadedBadge = try? await core.notifications.badge() {
                    badge = loadedBadge
                }
                duplicateCollections = await collections ?? []
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { core.telemetry.persist() }
                if phase == .active { Task { await core.telemetry.flush() } }
            }
            .onOpenURL { url in
                if let destination = ViewerLinks.destination(for: url) { path = [destination] }
            }
        }

        @ViewBuilder private func screen(_ destination: ViewerDestination) -> some View {
            switch destination {
            case .video(let id):
                WatchView(
                    videoID: id, catalog: core.catalog, webBaseURL: core.environment.webBaseURL,
                    siteOrigin: core.environment.apiBaseURL, offlineDownloads: core.offlineDownloads, auth: core.auth,
                    openVideo: { path.append(.video($0)) })
            case .live(let id): LiveWatchView(streamID: id, core: core)
            case .liveList: LiveListView(live: core.live) { path.append(.live($0.id)) }
            }
        }
    }
#endif
