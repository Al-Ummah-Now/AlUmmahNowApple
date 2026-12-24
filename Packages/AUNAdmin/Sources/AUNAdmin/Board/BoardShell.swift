import AUNCoreBridge
import AUNDesign
import AUNStudio
import AUNWidgetParts
import SwiftUI

/// The app after sign-in: five tabs on iPhone, a sidebar on iPad and Mac, and the settings.
struct BoardShell: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.fanous) private var theme
    let session: AdminSession
    let capture: CaptureMonitor
    let push: AdminPush
    @State private var model: BoardModel

    init(
        session: AdminSession, capture: CaptureMonitor, push: AdminPush, language: AppLanguage
    ) {
        self.session = session
        self.capture = capture
        self.push = push
        let model = BoardModel(
            services: session.services, language: language, profile: session.profile, toasts: ToastCenter()
        ) { [weak session] failure in
            switch failure {
            case .signedOut: Task { await session?.signInEnded() }
            case .passkey: session?.passkeyIsNeeded()
            default: break
            }
        }
        model.action.signInAgain = { [weak session] in await session?.requireRecentSignIn(force: true) ?? false }
        model.action.isOffline = { [weak session] in session?.isOffline ?? false }
        if let page = UserDefaults.standard.string(forKey: "AUNAdminPage").flatMap(AdminPage.init(path:)) { model.open(page) }
        _model = State(initialValue: model)
    }

    var body: some View {
        BoardFrame(model: model, session: session)
            .overlay(alignment: .bottom) { ToastView(center: model.toasts) }
            .environment(capture)
            .environment(push)
            .environment(\.widgetTheme, WidgetTheme(theme))
            .onChange(of: l10n.language) { _, language in Task { await model.reload(language) } }
            .onAppear {
                let review = session.services.review
                let install = session.installID
                capture.onEvent = { [model] event in
                    let id = model.openReviewID
                    Task { try? await review.recordCapture(event, reviewID: id, installID: install) }
                }
            }
            // Also when the shell appears: an alert for another brand is tapped before that brand's shell is there.
            .onChange(of: push.pendingReviewID, initial: true) { _, id in
                if let id {
                    model.open(.item("decision", "videos-\(id)"))
                    push.pendingReviewID = nil
                }
            }
            .onOpenURL { url in open(url) }
    }

    /// `<scheme>://page/<name>` opens a page (`AdminPage`), from a widget or a tile; `<scheme>://review/<id>` one item, in
    /// the brand `?tenant=<id>` names.
    private func open(_ url: URL) {
        guard url.scheme == AdminApp.urlScheme else { return }
        let path = url.pathComponents.filter { $0 != "/" }.joined(separator: "/")
        if url.host == "page", let page = AdminPage(path: path) {
            model.open(page)
        } else if url.host == "review", ReviewID.isValid(path) {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            push.open(reviewID: path, tenant: items.first { $0.name == "tenant" }?.value ?? push.brandID)
        }
    }
}

/// Holds no theme, so that nothing large lies on the stack under the pages.
private struct BoardFrame: View {
    @Environment(\.l10n) private var l10n
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var width
    #endif
    @Bindable var model: BoardModel
    let session: AdminSession

    var body: some View {
        #if os(iOS)
            Group { if width == .regular { split } else { tabs } }
                .onChange(of: width == .regular, initial: true) { _, isWide in model.isWide = isWide }
        #else
            split.frame(minWidth: 960, minHeight: 560)
                .onAppear { model.isWide = true }
                .background {
                    AutomationWindow.reviewPlacement(
                        height: AutomationWindow.height(800), rightToLeft: l10n.language == .ar)
                }
                .toggleStyle(FanousCheckboxStyle())
        #endif
    }

    // MARK: iPad and Mac

    private var split: some View {
        NavigationSplitView {
            List(model.access.sections) { section in
                FanousSidebarRow(l10n(section.titleKey), icon: section.icon, selected: section == model.section) {
                    model.section = section
                }
                .overlay(alignment: .trailing) { SidebarCount(waiting: badge(section)) }
                .accessibilityValue(badge(section) > 0 ? DisplayFormat.number(badge(section), l10n.language) : "")
                .accessibilityIdentifier("section-\(section.rawValue)")
            }
            .scrollContentBackground(.hidden)
            // To the end of the screen: the system's own colour showed below it on iPad.
            .background { Color.clear.fanousMaterial(.rail).ignoresSafeArea(edges: .bottom) }
            #if os(macOS)
                .toolbar(removing: .sidebarToggle)
            #else
                // The header across the whole window, as in the viewer: the clock is light over the sidebar too.
                .contentMargins(.top, FanousScale.spacingMd, for: .scrollContent)
                .fanousHeaderBar()
            #endif
            .navigationSplitViewColumnWidth(min: 210, ideal: 230)
        } detail: {
            stack(model.section, isWide: true).id(model.section)
        }
    }

    /// How many things wait there.
    private func badge(_ section: AdminSection) -> Int {
        switch section {
        case .decisions: model.decisionCount
        case .errors: model.brokenCount
        default: 0
        }
    }

    /// `close` puts Done in the bar of every page, for the settings over the tabs.
    private func stack(_ section: AdminSection, isWide: Bool, close: (() -> Void)? = nil) -> some View {
        NavigationStack(path: path(section)) {
            BoardSectionPage(section: section, model: model, session: session, isWide: isWide)
                .boardBar(l10n(section.titleKey), close: close)
                #if os(macOS)
                    .toolbar { FanousSidebarToggle() }
                #endif
                .navigationDestination(for: AdminRoute.self) { route in
                    BoardRoutePage(route: route, model: model, session: session).boardBar(l10n(route.titleKey), close: close)
                }
        }
    }

    private func path(_ section: AdminSection) -> Binding<[AdminRoute]> {
        Binding(get: { model.path(section) }) { model.paths[section] = $0 }
    }

    // MARK: iPhone

    #if os(iOS)
        @ViewBuilder private var tabs: some View {
            let sections = model.access.sections.filter { $0 != .settings }
            Group {
                if sections.count > 1 {
                    TabView(selection: tab) {
                        ForEach(sections) { section in
                            phoneStack(section)
                                .tabItem { Label(l10n(section.titleKey), systemImage: section.icon) }
                                .badge(DisplayFormat.badgeCap(badge(section), upTo: 99, l10n.language).map { Text($0) })
                                .tag(section)
                        }
                    }
                    .tint(Fanous.accent)
                } else {
                    phoneStack(.decisions)
                }
            }
            .sheet(isPresented: showsSettings) {
                SettingsSheet(model: model) { stack(.settings, isWide: false) { model.section = model.tab } }
            }
        }

        private func phoneStack(_ section: AdminSection) -> some View {
            NavigationStack(path: path(section)) {
                BoardSectionPage(section: section, model: model, session: session, isWide: false)
                    .boardBar(l10n(section.titleKey))
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                model.section = .settings
                            } label: {
                                Label(l10n("admin.section.settings"), systemImage: "gearshape")
                            }
                            .accessibilityIdentifier("open-settings")
                        }
                    }
                    .navigationDestination(for: AdminRoute.self) { route in
                        BoardRoutePage(route: route, model: model, session: session).boardBar(l10n(route.titleKey))
                    }
            }
        }

        private var tab: Binding<AdminSection> {
            Binding(get: { model.tab }) { model.section = $0 }
        }

        private var showsSettings: Binding<Bool> {
            Binding(get: { model.section == .settings }) { shown in
                if !shown { model.section = model.tab }
            }
        }
    #endif
}

#if os(iOS)
    /// The settings over the tabs. A page opened from here (a check's own queue) closes them.
    private struct SettingsSheet<Content: View>: View {
        @Environment(CaptureMonitor.self) private var capture
        let model: BoardModel
        @ViewBuilder let content: Content

        var body: some View {
            content
                .overlay(alignment: .bottom) { ToastView(center: model.toasts) }
                .adminPrivacy(capture)
        }
    }
#endif

/// A section's first page.
private struct BoardSectionPage: View {
    let section: AdminSection
    let model: BoardModel
    let session: AdminSession
    let isWide: Bool

    var body: some View {
        switch section {
        case .overview: OverviewPage(model: model)
        case .decisions: DecisionsPage(model: model, session: session, isWide: isWide)
        case .errors: ErrorsPage(model: model)
        case .people: PeoplePage(model: model)
        case .figures: FiguresPage(model: model)
        case .settings: SettingsPage(model: model, session: session)
        }
    }
}

/// A page over a section's first one. An item that is gone closes its page (`BoardModel.close`).
private struct BoardRoutePage: View {
    let route: AdminRoute
    let model: BoardModel
    let session: AdminSession

    var body: some View {
        switch route {
        case .decision(let id): DecisionPage(id: id, model: model, session: session)
        case .cause(let id): CausePage(id: id, work: model.work)
        case .job(let id): JobPage(id: id, work: model.work)
        case .person(let id): PersonPage(id: id, model: model)
        case .channel(let id): ChannelPage(id: id, model: model)
        case .site: SitePage(model: model)
        case .live: LivePage(model: model)
        case .checks: ChecksPage(model: model)
        case .alerts: AlertsPage(model: model)
        case .widgets: WidgetsPage(model: model)
        }
    }
}

extension AdminRoute {
    var titleKey: String {
        switch self {
        case .decision: "admin.section.decisions"
        case .cause: "admin.causes.title"
        case .job: "admin.jobs.title"
        case .person: "admin.people.title"
        case .channel: "admin.channels.title"
        case .site: "admin.site.title"
        case .live: "admin.live.title"
        case .checks: "admin.checks.title"
        case .alerts: "admin.alerts.title"
        case .widgets: "widget.updates.title"
        }
    }
}

extension View {
    fileprivate func boardBar(_ title: String, close: (() -> Void)? = nil) -> some View {
        navigationTitle(title)
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .fanousHeaderBar(title: title)
            .toolbar {
                if let close { ToolbarItem(placement: .confirmationAction) { DoneButton(close: close) } }
            }
    }
}

private struct DoneButton: View {
    @Environment(\.l10n) private var l10n
    let close: () -> Void

    var body: some View { Button(l10n("common.done"), action: close).accessibilityIdentifier("settings-done") }
}

/// How many things wait in a section, at the end of its row: the system's own badge is too faint on the dark rail.
private struct SidebarCount: View {
    @Environment(\.l10n) private var l10n
    let waiting: Int

    var body: some View {
        if let count = DisplayFormat.badgeCap(waiting, upTo: 99, l10n.language) {
            Text(count).fanousFont(.caption).fontWeight(.semibold).monospacedDigit()
                .foregroundStyle(Fanous.accent).padding(.trailing, 10)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
