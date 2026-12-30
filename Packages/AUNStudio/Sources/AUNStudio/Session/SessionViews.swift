import AUNCoreBridge
import AUNDesign
import SwiftUI

/// The first screen when no account is signed in.
struct SignInView: View {
    @Environment(StudioWindowState.self) private var window
    @Environment(\.l10n) private var l10n
    let session: StudioSession

    var body: some View {
        ScrollView {
            VStack(spacing: FanousScale.spacingLg) {
                FanousMotif(.loader).frame(width: 64, height: 64).accessibilityHidden(true)
                Text(l10n("studio.name")).fanousFont(.label).foregroundStyle(Fanous.accent)
                Text(l10n("studio.signIn.title")).fanousFont(.headline).foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(l10n("studio.signIn.message")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                if session.isSigningIn {
                    ProgressView(l10n("studio.signIn.progress")).accessibilityIdentifier("sign-in-progress")
                } else {
                    PasskeySignInButtons {
                        Task { window.passkeyDialog = await session.signInWithPasskey() }
                    } onAnotherWay: {
                        Task { await session.signIn() }
                    }
                }
                NoticeView(session: session)
                SignedOutDeletions(session: session)
            }
            .multilineTextAlignment(.center)
            .padding(FanousScale.spacingXl)
            .frame(maxWidth: 460)
            .fanousMaterial(.raised) { .rounded($0.xl) }
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .languageSwitchOnTop()
        .fanousPage()
        #if os(iOS)
            // The status bar draws light content everywhere (the header is dark in every theme); with no header on
            // this screen, the header colour still sits behind it.
            .overlay(alignment: .top) {
                FanousHeaderSurface().frame(height: 0).ignoresSafeArea(edges: .top).allowsHitTesting(false)
            }
        #endif
    }
}

/// Signed-in accounts: switch, add, and sign out (each with an in-app confirmation).
struct AccountsView: View {
    @Environment(StudioWindowState.self) private var window
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    let session: StudioSession
    @State private var leaving: StudioAccount?
    @State private var deleting: StudioAccount?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(session.accounts) { account in row(account) }
                }
                .studioRows()
                // Under the accounts, in sight as the sheet opens.
                ThemeAndLanguageRow()
                    .studioRows()
                if session.canAddPasskey {
                    Section(l10n("passkey.heading")) {
                        AddPasskeyRow(isBusy: session.isAddingPasskey) {
                            Task { window.passkeyDialog = await session.addPasskey() }
                        }
                    }
                    .studioRows()
                }
                Section {
                    Button {
                        Task {
                            window.passkeyDialog = await session.signInWithPasskey(addingAccount: true)
                            if session.notice == nil, window.passkeyDialog == nil { dismiss() }
                        }
                    } label: {
                        Label(l10n("passkey.addAccount"), systemImage: "person.badge.key")
                    }
                    .disabled(session.accountLocked)
                    .accessibilityIdentifier("account-add-with-passkey")
                    Button {
                        Task {
                            await session.signIn(addingAccount: true)
                            if session.notice == nil { dismiss() }
                        }
                    } label: {
                        Label(l10n("studio.account.add"), systemImage: "person.badge.plus")
                    }
                    .disabled(session.accountLocked)
                    .accessibilityIdentifier("account-add")
                }
                .studioRows()
                WidgetUpdatesRow()
                    .studioRows()
                StudioDiagnosticsSection(telemetry: session.services.telemetry)
                    .studioRows()
                Section {
                    StudioSupportLinksSection(environment: session.environment, idPrefix: "accounts")
                }
                .foregroundStyle(Fanous.accent)
                .studioRows()
                if let active = session.account {
                    Section {
                        Button(role: .destructive) {
                            deleting = active
                        } label: {
                            Label(l10n("studio.deleteAccount.button"), systemImage: "trash")
                                .foregroundStyle(Fanous.errorText)
                        }
                        .disabled(session.accountLocked)
                        .accessibilityIdentifier("account-delete")
                    }
                    .studioRows()
                }
                if session.notice != nil {
                    Section { NoticeView(session: session) }
                        .listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden)
            .fanousPage()
            .navigationTitle(l10n("studio.account.title"))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                #if os(iOS)
                    ToolbarItem(placement: .principal) {
                        Text(l10n("studio.account.title")).fanousFont(.headline).foregroundStyle(Fanous.textPrimary)
                    }
                #endif
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n("common.dismiss")) { dismiss() }.accessibilityIdentifier("accounts-done")
                }
            }
        }
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        .passkeyDialog(session: session, host: .accounts)
        .onAppear { window.accountsOpen = true }
        .onDisappear { window.accountsOpen = false }
        .sheet(item: $leaving) { account in
            ConfirmSheet(
                title: l10n("studio.signOut.title", account.label), message: l10n("studio.signOut.message"),
                actionTitle: l10n("studio.account.signOut")
            ) {
                Task {
                    await session.signOut(account.id)
                    if session.phase == .signedOut { dismiss() }
                }
            }
        }
        .sheet(item: $deleting) { account in
            DeleteAccountSheet(account: account, session: session) {
                if session.phase == .signedOut { dismiss() }
            }
        }
        #if os(macOS)
            .frame(minWidth: 420, minHeight: 360)
        #endif
    }

    private func row(_ account: StudioAccount) -> some View {
        let isActive = account.id == session.account?.id
        return HStack(spacing: FanousScale.spacingMd) {
            Button {
                Task {
                    if account.needsReauth {
                        await session.signIn(addingAccount: true)
                    } else {
                        await session.switchAccount(to: account.id)
                    }
                }
            } label: {
                HStack(spacing: FanousScale.spacingMd) {
                    AvatarView(name: account.label, url: account.avatarURL)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(account.label).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                        if let email = account.email, email != account.label {
                            OneLineAddress(email).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                        }
                        if session.openDeletion(of: account.id) != nil {
                            Text(l10n("studio.deleteAccount.openAccount")).fanousFont(.caption)
                                .foregroundStyle(Fanous.errorText)
                        }
                        if account.needsReauth {
                            Text(l10n("studio.account.reauth")).fanousFont(.caption).foregroundStyle(Fanous.errorText)
                        }
                    }
                    Spacer(minLength: 0)
                    if isActive {
                        Image(systemName: "checkmark").foregroundStyle(Fanous.accent)
                            .accessibilityLabel(l10n("studio.account.active"))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(session.accountLocked)
            .accessibilityHint(isActive ? "" : l10n("studio.account.switch", account.label))
            .accessibilityIdentifier("account-\(account.id)")
            Button(l10n("studio.account.signOut")) { leaving = account }
                .buttonStyle(.borderless)
                .disabled(session.accountLocked)
                .foregroundStyle(Fanous.errorText)
                .accessibilityIdentifier("account-sign-out-\(account.id)")
        }
    }
}

/// The one identity control (owner rule: identity only in the navigation). Its label is the channel being acted as;
/// it opens one menu: the signed-in person, every channel they may upload to with their role (the pick is remembered
/// per account), then the theme and language, and Accounts (switch, add, sign in again, sign out).
struct IdentityMenu: View {
    @Environment(\.l10n) private var l10n
    let session: StudioSession
    @Binding var showingAccounts: Bool
    var style: Style = .avatar

    enum Style { case avatar, sidebar }

    var body: some View {
        FanousMenu {
            FanousMenuSection(session.account?.label ?? "", divided: false) {
                ForEach(session.channels) { channel in
                    FanousMenuButton(title(channel), isSelected: channel.id == session.channel?.id) {
                        Task { await session.select(channel) }
                    }
                    .accessibilityIdentifier("channel-\(channel.id)")
                }
                ChannelShareMenuItem(session: session)
            }
            if TeamMenuItems.isShown(session) {
                FanousMenuSection { TeamMenuItems(session: session) }
            }
            FanousMenuSection {
                StudioSupportLinksMenuItems(environment: session.environment)
            }
            FanousMenuSection {
                ThemeAndLanguageMenuItem()
                FanousMenuButton(l10n("studio.account.title"), symbol: "person.2") { showingAccounts = true }
                    .accessibilityIdentifier("accounts-manage")
            }
        } label: {
            label
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel(l10n("studio.identity.menu"))
        .accessibilityValue(value)
        .accessibilityIdentifier("account-button")
    }

    @ViewBuilder private var label: some View {
        let name = session.channel?.displayName(l10n.language) ?? session.account?.label ?? "?"
        let url = session.channel?.avatarURL ?? session.account?.avatarURL
        switch style {
        case .avatar:
            AvatarView(name: name, url: url, size: 32, ring: false)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        case .sidebar:
            HStack(spacing: FanousScale.spacingSm) {
                AvatarView(name: name, url: url, size: 32, ring: false)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).fanousFont(.label).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary).lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if let role = session.channel?.role {
                        Text(l10n("studio.role.\(role.rawValue)")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(Fanous.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(FanousScale.spacingSm)
            .fanousMaterial(.card) { .rounded($0.lg) }
            .contentShape(Rectangle())
            #if os(macOS)
                // One button for VoiceOver, as large as the card: the name and the role were sometimes a button each.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(name)
            #endif
        }
    }

    /// The channel, the role in it and who is signed in, for VoiceOver and tests.
    private var value: String {
        guard let channel = session.channel else { return session.account?.label ?? l10n("studio.channel.pick") }
        return DisplayFormat.meta(
            [channel.displayName(l10n.language), l10n("studio.role.\(channel.role.rawValue)"), session.account?.label ?? ""]
                .filter { !$0.isEmpty }, l10n.language)
    }

    private func title(_ channel: StudioChannel) -> String {
        DisplayFormat.meta([channel.displayName(l10n.language), l10n("studio.role.\(channel.role.rawValue)")], l10n.language)
    }
}

/// Dashboard: the channel being worked in and who is signed in, then what needs attention (recent uploads and their
/// processing, comments awaiting review, drafts and scheduled videos). A section whose feature is off is not shown.
struct StudioHomeView: View {
    let session: StudioSession

    var body: some View {
        if session.channelsState == .loaded, let channel = session.channel, let accountID = session.account?.id {
            DashboardContent(session: session, channel: channel, accountID: accountID)
                .id("\(accountID):\(channel.id)").fanousPage()
        } else {
            FirstChannelView(session: session)
        }
    }
}

/// One channel’s Dashboard for the signed-in account.
struct DashboardContent: View {
    @Environment(StudioWindowState.self) private var window
    @Environment(\.l10n) private var l10n
    let session: StudioSession
    let channel: StudioChannel
    @State private var model: DashboardModel
    @ScaledMetric(relativeTo: .caption) private var kpiWidth: CGFloat = 104

    init(session: StudioSession, channel: StudioChannel, accountID: String) {
        self.session = session
        self.channel = channel
        let model = DashboardModel(accountID: accountID, channel: channel, services: session.services)
        model.onHollow = { [weak session] in
            guard let session, session.account?.id == accountID, session.channel?.id == channel.id else { return }
            session.featureOff(.home)
        }
        model.onFeatureOff = { [weak session] in
            Task {
                guard let session, session.account?.id == accountID, session.channel?.id == channel.id else { return }
                await session.refreshFeatures()
            }
        }
        model.onAccountError = { [weak session] error in
            guard let session, session.account?.id == accountID else { return }
            session.note(error, forAccount: accountID)
        }
        _model = State(initialValue: model)
    }

    /// The sections' top edge (`-AUNScrollTo dashboard-sections`): the iPhone review frame starts there, so it ends
    /// between two cards above the tab bar instead of through a comment.
    private static let sections = "dashboard-sections"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                    if session.notice?.isAboutDeletion != true { NoticeView(session: session) }
                    if !model.counts.isEmpty { kpis }
                    // The full width (no reading cap): one column on iPhone, two on iPad and Mac.
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 360), spacing: FanousScale.spacingLg, alignment: .top)],
                        alignment: .leading, spacing: FanousScale.spacingLg
                    ) {
                        recentSection
                        HeldCommentsSection(model: model)
                        queueSection
                    }
                    .scrollSection(Self.sections)
                    ScrollTargetRoom(among: [Self.sections])
                }
                .padding(FanousScale.spacingLg)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollsToRequestedSection(
                proxy, among: [Self.sections], ready: model.recentPhase != .idle && !model.recentPhase.isLoading)
        }
        .refreshable { await model.load() }
        .overlay(alignment: .bottom) {
            @Bindable var model = model
            MessageBanner(message: $model.heldMessage)
        }
        .task { if model.recentPhase == .idle { await model.load() } }
        .keepsCurrent(after: session.uploads.videoChanges, isProcessing: { model.isProcessing }) { await model.refresh() }
    }

    @ViewBuilder private var recentSection: some View {
        DashboardSection(
            title: l10n("studio.home.recent"), phase: model.recentPhase, empty: l10n("studio.home.recentEmpty"),
            identifier: "dashboard-recent", links: [DashboardLink(id: "all", title: l10n("studio.home.seeAll")) { open(.all) }],
            retry: { Task { await model.loadRecent() } }
        ) {
            ForEach(model.recent) { DashboardVideoRow(video: $0, open: open) }
        }
    }

    @ViewBuilder private var queueSection: some View {
        DashboardSection(
            title: l10n("studio.home.queue"), phase: model.queuePhase, empty: l10n("studio.home.queueEmpty"),
            identifier: "dashboard-queue", links: queueLinks, retry: { Task { await model.loadQueue() } }
        ) {
            ForEach(model.scheduled + model.drafts) { DashboardVideoRow(video: $0, open: open) }
        }
    }

    /// The channel's videos by status, as tiles; Failed turns red when there are any. As many per row as fit (three
    /// on a phone, all five on iPad and Mac), wrapping instead of running off the edge, in either language.
    /// Fewer at larger text sizes, so no status breaks inside a word.
    private var kpis: some View {
        let statuses = StudioStatus.allCases.filter { !$0.isReviewStatus || (model.counts[$0] ?? 0) > 0 }
        return LazyVGrid(
            columns: [GridItem(.adaptive(minimum: kpiWidth), spacing: FanousScale.spacingMd, alignment: .top)],
            spacing: FanousScale.spacingMd
        ) {
            ForEach(statuses, id: \.self) { status in
                KPITile(
                    label: l10n("studio.tab.\(status.rawValue)"), value: model.counts[status] ?? 0, alert: status == .failed
                ) { open(.status(status)) }
                .accessibilityIdentifier("dashboard-count-\(status.rawValue)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dashboard-counts")
    }

    /// Drafts and Scheduled, each with its count, to its own list.
    private var queueLinks: [DashboardLink] {
        [(StudioStatus.drafts, model.drafts.count), (.scheduled, model.scheduled.count)].map { status, loaded in
            DashboardLink(
                id: status.rawValue, title: l10n("studio.tab.\(status.rawValue)"),
                count: DisplayFormat.count(model.counts[status] ?? loaded, l10n.language)
            ) { open(.status(status)) }
        }
    }

    /// The channel's Videos on one list, and one video's editor for a row.
    private func open(_ list: ContentList) { open(list, video: nil) }

    private func open(_ video: StudioVideo) { open(video.studioStatus.map(ContentList.status) ?? .all, video: video) }

    private func open(_ list: ContentList, video: StudioVideo?) {
        Task { await window.openContent(list, video: video, of: channel.id, in: session) }
    }
}

/// A video on the Dashboard: a tap opens it in Videos.
private struct DashboardVideoRow: View {
    let video: StudioVideo
    let open: (StudioVideo) -> Void

    var body: some View {
        Button {
            open(video)
        } label: {
            HStack(spacing: FanousScale.spacingSm) {
                VideoRow(video: video, showsStatus: true)
                OpensChevron()
            }
            // Its own height, so large text never squeezes the thumbnail.
            .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(OpensButtonStyle(material: nil))
        .accessibilityIdentifier("dashboard-video-\(video.id)")
    }
}

/// A link in a Dashboard card's footer: See all, or a list with its count.
struct DashboardLink: Identifiable {
    let id: String
    let title: String
    var count: String?
    let open: () -> Void
}

/// One Dashboard card: its title, then a spinner while it loads, its rows, a plain empty line, or Retry. Hidden
/// sections draw nothing.
struct DashboardSection<Rows: View>: View {
    @Environment(\.l10n) private var l10n
    let title: String
    let phase: LoadPhase
    let empty: String
    let identifier: String
    var links: [DashboardLink] = []
    let retry: () -> Void
    @ViewBuilder let rows: () -> Rows

    var body: some View {
        if phase != .hidden {
            Group {
                if !links.isEmpty, phase == .ready {
                    // Owner rule: a card's buttons sit in its footer, at the trailing end.
                    FanousCard {
                        content
                    } actions: {
                        // One under the other when large text leaves no room side by side.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 0) { footer }
                            VStack(alignment: .trailing, spacing: 0) { footer }
                        }
                    }
                } else {
                    FanousCard { content }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(identifier)
        }
    }

    private var footer: some View {
        ForEach(links) { link in
            Button(action: link.open) {
                HStack(spacing: FanousScale.spacingXs) {
                    Text([link.title, link.count].compactMap(\.self).joined(separator: " "))
                    OpensChevron()
                }
            }
            .buttonStyle(FanousButtonStyle(.ghost))
            .accessibilityLabel(link.title)
            .accessibilityValue(link.count ?? "")
            .accessibilityIdentifier("\(identifier)-\(link.id)")
        }
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
            Text(title).fanousFont(.title).foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
            switch phase {
            case .loading:
                ProgressView().accessibilityLabel(l10n("common.loading")).frame(maxWidth: .infinity)
            case .ready:
                rows()
            case .empty:
                Text(empty).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                    .accessibilityIdentifier("\(identifier)-empty")
            case .failed:
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    Text(l10n("common.error.load")).fanousFont(.body).foregroundStyle(Fanous.errorText)
                    Button(l10n("common.retry"), action: retry)
                }
            case .idle, .hidden:
                EmptyView()
            }
        }
    }
}
