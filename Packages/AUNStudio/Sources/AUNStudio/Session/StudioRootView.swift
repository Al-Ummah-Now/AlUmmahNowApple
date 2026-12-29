import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Studio's window content on iPhone, iPad and Mac: sign-in until an account is active, then the Studio shell.
public struct StudioRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var window = StudioWindowState()
    let session: StudioSession
    private let onActiveAccountChanged: ((String) async -> Void)?
    private let onForeground: ((_ activeAccountID: String?) async -> Void)?

    public init(
        session: StudioSession,
        onActiveAccountChanged: ((String) async -> Void)? = nil,
        onForeground: ((_ activeAccountID: String?) async -> Void)? = nil
    ) {
        self.session = session
        self.onActiveAccountChanged = onActiveAccountChanged
        self.onForeground = onForeground
    }

    public var body: some View {
        Group {
            switch session.phase {
            case .loading: ThemeLoader().frame(maxWidth: .infinity, maxHeight: .infinity).fanousPage()
            case .signedOut: SignInView(session: session)
            case .signedIn: StudioShell(session: session).teamSheets(session: session).themeAndLanguageSheet()
            }
        }
        .passkeyDialog(session: session)
        .sheet(item: Binding(get: { session.profileGate.pendingAccount }, set: { _ in })) { account in
            CreateProfileSheet(
                account: account,
                gate: session.profileGate,
                onCreated: { accountID, displayName in
                    await session.didCreateVideosProfile(accountID: accountID, displayName: displayName)
                },
                onSignOut: { await session.signOut(account.id) }
            )
        }
        .environment(window)
        .task {
            await session.start()
            await session.services.telemetry.flush()
        }
        // Re-register APNs whenever the active account changes (initial sign-in, account switch, or fallback after sign-out).
        .task(id: session.account?.id) {
            if let accountID = session.account?.id {
                await onActiveAccountChanged?(accountID)
            }
        }
        // Back in the foreground: what became of a deletion whose answer was lost may be known now.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { session.services.telemetry.persist() }
            guard phase == .active else { return }
            let activeAccountID = session.account?.id
            Task {
                await session.services.telemetry.flush()
                await onForeground?(activeAccountID)
                if session.phase == .signedIn && session.firstChannel == nil {
                    await session.profileGate.check(account: session.account)
                }
            }
            if session.openDeletions.contains(where: { $0.stage == .deleteSent }) {
                Task { await session.checkDeletions() }
            }
        }
        // Universal links on the videos host (`/studio/…`, `/app/studio/…`); the viewer's links are not Studio's.
        .onOpenURL { url in
            guard case .studio(let link) = AppLink.parse(url) else { return }
            Task { await window.open(link, in: session) }
        }
        .opensSystemNotifications(session: session, window: window)
        .updatesStudioWidgets(session)
    }
}

/// The account's state, once, above every Studio screen: writes are refused until an admin acts. The app reads
/// `GET /api/me/creator` again when it comes to the foreground, so a restore lifts it.
struct AccountStateBanner: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.scenePhase) private var scenePhase
    let session: StudioSession

    var body: some View {
        Group {
            if let state = session.accountState, session.firstChannel == nil {
                Label {
                    VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                        Text(l10n("studio.account.stateTitle")).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
                        Text(l10n(StudioFailure.refusalMessage(state) ?? "studio.error.generic")).fanousFont(.body)
                            .foregroundStyle(Fanous.textSecondary)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Fanous.errorText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(FanousScale.spacingMd)
                .fanousMaterial(.raised) { .rounded($0.md) }
                .padding(.horizontal, FanousScale.spacingLg)
                .padding(.vertical, FanousScale.spacingSm)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("account-state")
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            if let model = session.firstChannel {
                Task { await model.refresh(session, quiet: true) }
            } else {
                Task { await session.refreshCreatorAccess() }
            }
            Task { await session.refreshFeatures() }
        }
    }
}

/// Shows a channel's screen, rebuilt when the channel changes, or the "no channel" state.
struct ChannelGate<Content: View>: View {
    let session: StudioSession
    @ViewBuilder let content: (String) -> Content

    var body: some View {
        if let channel = session.channel {
            content(channel.id).id(channel.id)
        } else {
            FirstChannelView(session: session)
        }
    }
}

#if os(iOS)
    struct StudioShell: View {
        @Environment(StudioWindowState.self) private var window
        enum Tab: Hashable { case home, content, create, analytics, editor }

        @Environment(\.l10n) private var l10n
        @Environment(\.fanous) private var theme
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
        let session: StudioSession
        @State private var tab: Tab = .home
        @State private var history = StudioNavigationHistory<Tab>(.home)

        /// iPad shows the tabs on the header as `HeaderTabs`, in the header's own colours. The system's floating bar
        /// there took a light or a dark glass screen by screen (only the screen with a search field came out dark), with
        /// the selected label at 2.5–3:1 on the light themes, and no public setting reached it. iPhone keeps the
        /// system tab bar, which sits on the page.
        private var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

        var body: some View {
            tabs
                .safeAreaInset(edge: .top, spacing: 0) { AccountStateBanner(session: session) }
                .sheet(isPresented: window.accountsBinding) { AccountsView(session: session) }
                .studioInbox(session: session)
                .task(id: window.linkSerial) {
                    guard let section = window.linkedSection else { return }
                    if section == .permissions {
                        window.linkedSection = nil
                        if session.showsPermissions { window.teamSheet = .permissions }
                        return
                    }
                    let linked = Self.tab(for: section)
                    let target =
                        session.channelsState == .loaded
                        ? (visible.contains(linked) ? linked : Self.first(visible))
                        : linked
                    navigate(to: target)
                    window.linkedSection = nil
                }
                // A tab that disappears (a feature switched off) never stays selected once channels have loaded.
                .onChange(of: visible) { _, shown in
                    reconcileVisibility(shown: shown)
                }
                .onChange(of: session.channelsState) { _, _ in
                    reconcileVisibility(shown: visible)
                }
                .onChange(of: session.account?.id) { _, _ in
                    history.reset(tab)
                }
                .onAppear {
                    reconcileVisibility(shown: visible)
                }
        }

        private var tabBinding: Binding<Tab> {
            Binding(
                get: { tab },
                set: { navigate(to: $0) }
            )
        }

        private func navigate(to target: Tab) {
            tab = target
            history.visit(target)
        }

        private func reconcileVisibility(shown: Set<Tab>) {
            guard session.channelsState == .loaded, !shown.contains(tab) else { return }
            let fallback = Self.first(shown)
            tab = fallback
            history.replaceCurrent(fallback)
        }

        private func goBack() {
            let shown = visible
            if let previous = history.goBack(isVisible: shown.contains) {
                tab = previous
            }
        }

        private func goForward() {
            let shown = visible
            if let next = history.goForward(isVisible: shown.contains) {
                tab = next
            }
        }

        private var navigationActions: StudioNavigationActions {
            let shown = visible
            return StudioNavigationActions(
                canGoBack: history.canGoBack(isVisible: shown.contains),
                canGoForward: history.canGoForward(isVisible: shown.contains),
                goBack: goBack,
                goForward: goForward
            )
        }

        private var visible: Set<Tab> { Self.visibleTabs(for: session) }

        /// Dashboard while it has something to show; Content/Create/Analytics gated on capabilities and features.
        static func visibleTabs(for session: StudioSession) -> Set<Tab> {
            var tabs: Set<Tab> = [.editor]
            if session.showsDashboard { tabs.insert(.home) }
            if session.showsContent { tabs.insert(.content) }
            if session.showsCreate { tabs.insert(.create) }
            if session.showsAnalytics { tabs.insert(.analytics) }
            return tabs
        }

        /// Where Studio opens: the Dashboard, or Content when the Dashboard has nothing left.
        static func first(_ visible: Set<Tab>) -> Tab {
            if visible.contains(.home) { return .home }
            if visible.contains(.content) { return .content }
            return [.create, .analytics, .editor].first(where: visible.contains) ?? .editor
        }

        /// iPhone and iPad have no Recently deleted tab; it lives under Content.
        static func tab(for section: StudioLink.Section) -> Tab {
            switch section {
            case .home: .home
            case .content, .deleted: .content
            case .analytics: .analytics
            case .live, .upload: .create
            // A page of its own over the tabs (`TeamSheet`).
            case .permissions: .home
            }
        }

        private func screen(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
            NavigationStack {
                // Below the header, so the identity menu stays in reach.
                content()
                    .safeAreaInset(edge: .top, spacing: 0) { DeletionBanner(session: session) }
                    .navigationTitle(title)
                    .toolbarTitleDisplayMode(pad ? .inline : .inlineLarge)
                    .toolbar {
                        StudioToolbar(
                            title: title, session: session, showingAccounts: window.accountsBinding,
                            navigation: navigationActions)
                    }
                    .studioNavigationBar(large: !pad)
                    .fanousBottomEdge(corner: pad ? 12 : 0)
                    .toolbar(pad ? .hidden : .automatic, for: .tabBar)
                    .toolbar {
                        if pad {
                            HeaderTabsItem(
                                tabs: HeaderTabs(
                                    tabs: ordered.map { HeaderTabs.Item(id: $0, title: self.title($0)) },
                                    selection: tabBinding, badged: .create, badge: activeUploads))
                        }
                    }
            }
        }

        /// The visible tabs in their order.
        private var ordered: [Tab] { [.home, .content, .create, .analytics, .editor].filter(visible.contains) }

        private func title(_ tab: Tab) -> String {
            switch tab {
            case .home: l10n("studio.home.title")
            case .content: l10n("studio.content.title")
            case .create: l10n(session.showsLive ? "studio.create.title" : "studio.upload.title")
            case .analytics: l10n("studio.analytics.title")
            case .editor: l10n("studio.editor.title")
            }
        }

        private func icon(_ tab: Tab) -> String {
            switch tab {
            case .home: "square.grid.2x2"
            case .content: "film.stack"
            case .create: session.showsLive ? "plus" : "square.and.arrow.up"
            case .analytics: "chart.bar"
            case .editor: "scissors"
            }
        }

        private var activeUploads: Int {
            session.uploads.jobs.filter { $0.isActive && $0.accountID == session.account?.id }.count
        }

        /// Create's badge in the app's language (١ in Arabic): `.badge(Int)` would count in the system's digits.
        private func tabBadge(_ tab: Tab) -> Text? {
            tab == .create && activeUploads > 0 ? Text(DisplayFormat.number(activeUploads, l10n.language)) : nil
        }

        @ViewBuilder private func page(_ tab: Tab) -> some View {
            switch tab {
            case .home: screen(title(tab)) { StudioHomeView(session: session) }
            case .content:
                screen(title(tab)) {
                    ChannelGate(session: session) { channel in ContentTabs(session: session, channelID: channel) }
                }
            case .create:
                screen(title(tab)) {
                    // Without live streams there is one thing to create, so the tab is the upload page itself.
                    if session.showsLive {
                        CreateView(session: session, activeUploads: activeUploads)
                    } else {
                        UploadView(session: session)
                    }
                }
            case .analytics:
                screen(title(tab)) {
                    ChannelGate(session: session) { channel in AnalyticsView(session: session, channelID: channel) }
                }
            case .editor: screen(title(tab)) { MobileEditorView() }
            }
        }

        /// iOS 18+: iPhone gets the (Liquid Glass) tab bar, always at full size so every tab stays labelled in both
        /// languages; iPad only switches pages, its tabs being `HeaderTabs` on the header. iOS 17 keeps the classic tab
        /// view, its bar hidden on iPad the same way.
        @ViewBuilder private var tabs: some View {
            if #available(iOS 18, *) {
                let view = TabView(selection: tabBinding) {
                    ForEach(ordered, id: \.self) { item in
                        SwiftUI.Tab(title(item), systemImage: icon(item), value: item) {
                            page(item).tint(Fanous.link)
                        }
                        .badge(tabBadge(item))
                        .accessibilityIdentifier("tab-\(item)")
                    }
                }
                if pad { view.tabViewStyle(.tabBarOnly) } else { view.tabViewStyle(.sidebarAdaptable) }
            } else {
                TabView(selection: tabBinding) {
                    ForEach(ordered, id: \.self) { item in
                        page(item)
                            .tabItem { Label(title(item), systemImage: icon(item)) }
                            .badge(tabBadge(item))
                            .tag(item)
                    }
                }
            }
        }
    }
#elseif os(macOS)
    struct StudioShell: View {
        @Environment(StudioWindowState.self) private var window
        @Environment(\.l10n) private var l10n
        let session: StudioSession
        @State private var section: StudioSection? = StudioSection.initial()
        @State private var history = StudioNavigationHistory<StudioSection>(StudioSection.initial())
        @State private var confirmsLiveEnd = false
        @State private var encodes = EncodeQueue(
            outputDirectory: URL.moviesDirectory.appending(path: "\(AppBrand.current.name.en) Studio"))

        var body: some View {
            NavigationSplitView {
                // Identity at the head of the sidebar, the only identity control on the Mac, then the sections. A plain
                // stack, not a list inset: the inset drew a scroll-edge divider under the card in one language only, and
                // put the card against the title bar. Here it has the same gap above as at its sides, in every language.
                VStack(spacing: 0) {
                    IdentityMenu(session: session, showingAccounts: window.accountsBinding, style: .sidebar)
                        .padding([.horizontal, .top], FanousScale.spacingSm)
                        .padding(.bottom, FanousScale.spacingSm)
                    List(sections) { item in
                        FanousSidebarRow(l10n(item.titleKey), icon: item.icon, selected: item == (section ?? .home)) {
                            navigate(to: item)
                        }
                        .accessibilityIdentifier("section-\(item.rawValue)")
                    }
                    // A list that fits never scrolls, so no section slides under the card.
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollEdgeEffectHiddenIfAvailable()
                }
                .toolbar(removing: .sidebarToggle)
                // Wide enough for the longest section and the channel name, so none is cut short.
                .navigationSplitViewColumnWidth(min: 240, ideal: 240)
            } detail: {
                NavigationStack {
                    Group {
                        switch section ?? .home {
                        case .home: StudioHomeView(session: session)
                        case .channels: AllChannelsView(session: session)
                        case .content:
                            ChannelGate(session: session) { ContentTabs(session: session, channelID: $0) }
                        case .deleted:
                            ChannelGate(session: session) {
                                RecentlyDeletedView(services: session.services, channelID: $0, accountID: session.account?.id)
                            }
                        case .upload: UploadView(session: session)
                        case .live:
                            ChannelGate(session: session) {
                                LiveMacView(session: session, channelID: $0, confirmsEnd: $confirmsLiveEnd)
                            }
                        case .captions:
                            ChannelGate(session: session) {
                                CaptionsView(services: session.services, channelID: $0, accountID: session.account?.id)
                            }
                        case .analytics:
                            ChannelGate(session: session) { AnalyticsView(session: session, channelID: $0) }
                        case .brand:
                            ChannelGate(session: session) { BrandKitView(services: session.services, channelID: $0) }
                        case .assets:
                            ChannelGate(session: session) { AssetLibraryView(services: session.services, channelID: $0) }
                        case .permissions: PermissionsSection(session: session)
                        case .encode: EncodeQueueView(queue: encodes)
                        case .editor:
                            let generation = session.composer.pickGeneration
                            EditorView(services: session.services, channelID: session.channel?.id) { exported in
                                guard generation == session.composer.pickGeneration,
                                    let file = try? UploadView.importFile(exported)
                                else { return }
                                session.composer.add([file], from: generation)
                                navigate(to: .upload)
                            }
                            .id(generation)
                        }
                    }
                    .toolbar {
                        FanousSidebarToggle()
                        StudioToolbar(
                            title: l10n((section ?? .home).titleKey), session: session, showingAccounts: window.accountsBinding,
                            navigation: navigationActions)
                    }
                    .modifier(HidesWindowTitle())
                    .safeAreaInset(edge: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            DeletionBanner(session: session)
                            AccountStateBanner(session: session)
                        }
                    }
                    // The web header as an opaque title bar: scrolled content never shows through the traffic lights.
                    // It resolves concrete colours here, because the window toolbar does not see the theme environment.
                    .fanousHeaderBar()
                }
            }
            // The content's minimum, under the 52-point toolbar: low enough for the review frames' 592-point window
            // (AutomationWindow), which a higher minimum would stretch.
            .frame(minWidth: 960, minHeight: 520)
            .guardsLiveStream(of: session, confirmsEnd: $confirmsLiveEnd) { navigate(to: .live) }
            .sheet(isPresented: window.accountsBinding) { AccountsView(session: session) }
            .studioInbox(session: session)
            .task(id: window.linkSerial) {
                guard let linked = window.linkedSection else { return }
                let target = Self.section(for: linked)
                let resolved =
                    session.channelsState == .loaded
                    ? (sections.contains(target) ? target : Self.first(sections))
                    : target
                navigate(to: resolved)
                window.linkedSection = nil
            }
            // A section that disappears (a feature switched off) never stays selected once channels have loaded.
            .onChange(of: sections) { _, shown in
                reconcileVisibility(shown: shown)
            }
            .onChange(of: session.channelsState) { _, _ in
                reconcileVisibility(shown: sections)
            }
            .onChange(of: session.account?.id) { _, _ in
                history.reset(section ?? .home)
            }
            // Pause new uploads holds the Encode page too
            .onChange(of: session.account.map { session.uploads.uploadHold(for: $0.id) } ?? .off, initial: true) { _, hold in
                encodes.follow(hold)
            }
            .onAppear {
                FixtureSnapshots.installIfFixtures()
                reconcileVisibility(shown: sections)
            }
        }

        private func navigate(to target: StudioSection) {
            section = target
            history.visit(target)
        }

        private func reconcileVisibility(shown: [StudioSection]) {
            guard session.channelsState == .loaded, let current = section, !shown.contains(current) else { return }
            let fallback = Self.first(shown)
            section = fallback
            history.replaceCurrent(fallback)
        }

        private func goBack() {
            let shown = Set(sections)
            if let previous = history.goBack(isVisible: shown.contains) {
                section = previous
            }
        }

        private func goForward() {
            let shown = Set(sections)
            if let next = history.goForward(isVisible: shown.contains) {
                section = next
            }
        }

        private var navigationActions: StudioNavigationActions {
            let shown = Set(sections)
            return StudioNavigationActions(
                canGoBack: history.canGoBack(isVisible: shown.contains),
                canGoForward: history.canGoForward(isVisible: shown.contains),
                goBack: goBack,
                goForward: goForward
            )
        }

        /// Upload only with the `upload` feature; Analytics until its API answers `feature_off`.
        private var sections: [StudioSection] { Self.sections(for: session) }

        /// The sidebar's sections for the session's capabilities and features; the same in every language.
        static func sections(for session: StudioSession) -> [StudioSection] {
            StudioSection.allCases.filter { item in
                switch item {
                case .home: session.showsDashboard
                case .content: session.showsContent
                case .deleted: session.showsDeleted
                case .upload: session.showsUpload
                // A stream on air stays in reach whatever channel is chosen meanwhile.
                case .live: session.showsLive || session.live?.isOnAir == true
                case .analytics: session.showsAnalytics
                case .permissions: session.showsPermissions
                default: true
                }
            }
        }

        /// Where Studio opens: the Dashboard, or Content when the Dashboard has nothing left.
        static func first(_ sections: [StudioSection]) -> StudioSection {
            if sections.contains(.home) { return .home }
            if sections.contains(.content) { return .content }
            return sections.first ?? .channels
        }

        static func section(for link: StudioLink.Section) -> StudioSection {
            switch link {
            case .home: .home
            case .content: .content
            case .deleted: .deleted
            case .analytics: .analytics
            case .live: .live
            case .permissions: .permissions
            case .upload: .upload
            }
        }
    }
#endif

#if os(macOS)
    /// The section title is drawn in the header's text colour; the system window title (white) is hidden where macOS
    /// allows it (15+).
    private struct HidesWindowTitle: ViewModifier {
        func body(content: Content) -> some View {
            if #available(macOS 15, *) {
                content.toolbar(removing: .title)
            } else {
                content
            }
        }
    }
#endif

#if os(macOS)
    extension View {
        /// No scroll-edge line at the top of the sidebar list (macOS 26 draws one under whatever sits above a list).
        @ViewBuilder
        fileprivate func scrollEdgeEffectHiddenIfAvailable() -> some View {
            if #available(macOS 26, *) {
                scrollEdgeEffectHidden(true, for: .top)
            } else {
                self
            }
        }
    }
#endif
