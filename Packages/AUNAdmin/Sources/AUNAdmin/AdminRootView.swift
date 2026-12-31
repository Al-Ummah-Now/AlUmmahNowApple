import AUNCoreBridge
import AUNDesign
import AUNStudio
import SwiftUI

/// The Admin app's window on iPhone, iPad and Mac: sign-in, device unlock, the staff check, then the queue.
public struct AdminRootView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(AppSettings.self) private var settings
    @State private var session: AdminSession
    let capture: CaptureMonitor
    let push: AdminPush

    public init(session: AdminSession, capture: CaptureMonitor, push: AdminPush) {
        _session = State(initialValue: session)
        self.capture = capture
        self.push = push
    }

    private var loggedPhase: AdminSession.Phase {
        let phase = session.phase
        LaunchClock.mark("root read session \(session.launchID) phase \(phase)")
        return phase
    }

    public var body: some View {
        let phase = loggedPhase
        Group {
            switch phase {
            case .loading, .checking:
                ThemeLoader().frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityIdentifier("loading")
            case .signedOut: AdminSignInView(session: session)
            case .locked: LockView(session: session)
            case .notStaff:
                GateView(
                    session: session, title: "admin.notStaff.title", message: "admin.notStaff.message",
                    identifier: "not-staff", retry: false)
            case .unverified:
                GateView(
                    session: session, title: "admin.unverified.title", message: "admin.unverified.message",
                    identifier: "unverified", retry: true)
            case .needsPasskey: PasskeyGate(session: session)
            case .ready:
                if session.services.isWhole {
                    BoardShell(session: session, capture: capture, push: push, language: l10n.language)
                } else {
                    AdminShell(session: session, capture: capture, push: push)
                }
            }
        }
        .fanousPage()
        .adminPrivacy(capture)
        .sheet(item: $session.passkeyDialog) { dialog in
            PasskeyDialogSheet(dialog: dialog) { action in Task { await session.perform(action) } }
                .adminPrivacy(capture)
        }
        .updatesAdminWidgets(session)
        .onOpenURL { url in if session.services.isWhole { push.open(url) } }
        .task {
            await session.start()
            await session.services.telemetry.flush()
        }
        .onAppear {
            LaunchClock.rootAppeared()
            // Light and Dark only: the first launch follows the device, then the last explicit choice.
            settings.adoptDeviceScheme(colorScheme)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                session.services.telemetry.persist()
                session.enteredBackground()
            case .active:
                Task { await session.services.telemetry.flush() }
                session.becameActive()
            default: break
            }
        }
        .onChange(of: phase) { _, phase in
            LaunchClock.mark("root applied session \(session.launchID) phase \(phase)")
            if phase == .ready { push.attach(session, language: settings.language) }
            if phase == .signedOut { push.clearAll() }
        }
        .onChange(of: settings.language) { _, language in
            if session.phase == .ready { push.attach(session, language: language) }
        }
    }
}

/// The first screen without an account.
struct AdminSignInView: View {
    @Environment(\.l10n) private var l10n
    let session: AdminSession

    var body: some View {
        CardPage {
            Text(l10n("admin.name")).fanousFont(.label).foregroundStyle(Fanous.accent)
            Text(l10n("admin.signIn.title")).fanousFont(.headline).foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(l10n("admin.signIn.message")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
            if session.isSigningIn {
                ProgressView(l10n("admin.signIn.progress")).accessibilityIdentifier("sign-in-progress")
            } else {
                PasskeySignInButtons {
                    Task { await session.signInWithPasskey() }
                } onAnotherWay: {
                    Task { await session.signIn() }
                }
            }
            NoticeLine(key: session.notice)
        }
    }
}

/// Face ID, Touch ID or the passcode before anything shows. Asks at once; the button asks again.
struct LockView: View {
    @Environment(\.l10n) private var l10n
    let session: AdminSession

    var body: some View {
        CardPage {
            Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(Fanous.accent).accessibilityHidden(true)
            Text(l10n("admin.lock.title")).fanousFont(.headline).foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Button {
                Task { await session.unlock(reason: l10n("admin.lock.reason")) }
            } label: {
                Label(l10n("admin.lock.button"), systemImage: "faceid").frame(maxWidth: 280)
            }
            .buttonStyle(FanousButtonStyle(.primary))
            .accessibilityIdentifier("unlock")
            NoticeLine(key: session.notice)
        }
        .task { await session.unlock(reason: l10n("admin.lock.reason")) }
    }
}

/// Not staff, or the staff check could not run: say so and offer sign-out (and a retry).
struct GateView: View {
    @Environment(\.l10n) private var l10n
    let session: AdminSession
    let title: String
    let message: String
    let identifier: String
    let retry: Bool

    var body: some View {
        CardPage {
            Text(l10n(title)).fanousFont(.headline).foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier(identifier)
            Text(l10n(message)).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
            if retry {
                Button(l10n("common.retry")) { Task { await session.checkStaff() } }
                    .buttonStyle(FanousButtonStyle(.primary))
                    .accessibilityIdentifier("retry")
            }
            Button(l10n("admin.signOut")) { Task { await session.signOut() } }
                .buttonStyle(FanousButtonStyle(.secondary))
                .accessibilityIdentifier("sign-out")
        }
    }
}

/// Staff whose account needs a passkey: adding one, then signing in with it.
struct PasskeyGate: View {
    @Environment(\.l10n) private var l10n
    let session: AdminSession

    var body: some View {
        CardPage {
            Text(l10n("admin.needsPasskey.title")).fanousFont(.headline).foregroundStyle(Fanous.textPrimary)
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("needs-passkey")
            Text(l10n("admin.needsPasskey.message")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
            Button(l10n("passkey.signIn")) { Task { await session.signInWithPasskey() } }
                .buttonStyle(FanousButtonStyle(.primary)).disabled(session.isSigningIn)
            if session.canAddPasskey {
                Button(l10n("passkey.add")) { Task { await session.addPasskey() } }
                    .buttonStyle(FanousButtonStyle(.secondary)).disabled(session.isAddingPasskey)
            }
            Button(l10n("admin.signOut")) { Task { await session.signOut() } }
                .buttonStyle(FanousButtonStyle(.secondary)).accessibilityIdentifier("sign-out")
            NoticeLine(key: session.notice)
        }
    }
}

struct CardPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: FanousScale.spacingLg) {
                FanousMotif(.loader).frame(width: 64, height: 64).accessibilityHidden(true)
                content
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
    }
}

struct NoticeLine: View {
    @Environment(\.l10n) private var l10n
    let key: String?

    var body: some View {
        if let key {
            Text(l10n(key)).fanousFont(.label).foregroundStyle(Fanous.errorText).accessibilityIdentifier("notice")
        }
    }
}

/// The queue beside the open item (split view on iPad and Mac, a stack on iPhone).
struct AdminShell: View {
    @Environment(\.l10n) private var l10n
    let session: AdminSession
    let capture: CaptureMonitor
    let push: AdminPush
    @State private var queue: QueueModel
    @State private var toasts = ToastCenter()
    @State private var selection: String?

    init(session: AdminSession, capture: CaptureMonitor, push: AdminPush) {
        self.session = session
        self.capture = capture
        self.push = push
        _queue = State(initialValue: session.queue ?? QueueModel(service: session.services.review, senior: session.isSenior))
    }

    var body: some View {
        TurningSplitView {
            QueueColumn(model: queue, selection: $selection, session: session)
                .toolbar { toolbar }
                .onAppear { LaunchClock.mark("queue column appeared") }
                #if os(macOS)
                    .toolbar(removing: .sidebarToggle)
                    // The system's own width breaks a title's words in two. Last: a toolbar change after it undoes it.
                    .sidebarWidth(min: 280, ideal: 320)
                #endif
        } detail: {
            Group {
                if let selection {
                    ReviewScreen(model: reviewModel(selection), capture: capture, isOffline: session.isOffline)
                        .id(selection)
                } else {
                    // In a scroll view: the card's text keeps its height, and the Mac's window grew past the screen for it.
                    ScrollView {
                        NothingCard(
                            icon: "hand.point.up.left", title: l10n("admin.review.pick"),
                            message: l10n("admin.review.pickMessage")
                        )
                        .frame(maxWidth: 460).padding(FanousScale.spacingLg)
                        .frame(maxWidth: .infinity)
                    }
                    .defaultScrollAnchor(.center)
                    .scrollBounceBehavior(.basedOnSize)
                    .fanousPage()
                }
            }
            .fanousHeaderBar()
            #if os(macOS)
                .toolbar {
                    FanousSidebarToggle()
                    FanousWindowTitle(l10n("admin.name"))
                }
                .fanousWindowTitleHidden()
            #endif
        }
        .overlay(alignment: .bottom) { ToastView(center: toasts) }
        .onAppear { LaunchClock.mark("shell appeared for session \(session.launchID)") }
        .onAppear {
            let review = session.services.review
            let install = session.installID
            capture.onEvent = { event in
                let id = selection
                Task { try? await review.recordCapture(event, reviewID: id, installID: install) }
            }
        }
        // Also when the shell appears: an alert for another brand is tapped before that brand's shell is there.
        .onChange(of: push.pendingReviewID, initial: true) { _, id in
            if let id {
                selection = id
                push.pendingReviewID = nil
            }
        }
        .onOpenURL { url in open(url) }
    }

    private func reviewModel(_ id: String) -> ReviewModel {
        ReviewModel(
            id: id, service: session.services.review, session: session, toasts: toasts, l10n: l10n,
            onUnavailable: { [queue] in queue.remove($0) },
            onChange: { [queue] in queue.apply($0) })
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        #if os(macOS)
            // No glass behind them, as the sidebar button: in light mode it was white circles on the dark header.
            if #available(macOS 26, *) {
                buttons.sharedBackgroundVisibility(.hidden)
            } else {
                buttons
            }
        #else
            buttons
        #endif
    }

    private var buttons: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Group {
                Button {
                    selection = queue.item(after: selection, step: -1)?.id ?? selection
                } label: {
                    HeaderIcon(title: l10n("admin.queue.previous"), symbol: "chevron.up")
                }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                Button {
                    selection = queue.item(after: selection, step: 1)?.id ?? selection
                } label: {
                    HeaderIcon(title: l10n("admin.queue.next"), symbol: "chevron.down")
                }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                Button {
                    Task { await queue.load() }
                } label: {
                    HeaderIcon(title: l10n("admin.queue.refresh"), symbol: "arrow.clockwise")
                }
                .keyboardShortcut("r", modifiers: .command)
                AccountMenu(session: session, capture: capture)
            }
            #if os(macOS)
                .buttonStyle(.plain)
            #endif
        }
    }

    /// `<scheme>://review/<id>` opens an item, in the brand `?tenant=<id>` names; `<scheme>://queue?tab=history&q=…` sets
    /// the filters.
    private func open(_ url: URL) {
        guard url.scheme == AdminApp.urlScheme, url.host != "auth" else { return }
        let parts = url.pathComponents.filter { $0 != "/" }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if url.host == "review", let id = parts.first, ReviewID.isValid(id) {
            push.open(reviewID: id, tenant: items.first(where: { $0.name == "tenant" })?.value ?? push.brandID)
        } else if url.host == "queue" {
            if let tab = items.first(where: { $0.name == "tab" })?.value.flatMap(ReviewTab.init(rawValue:)) { queue.tab = tab }
            if let q = items.first(where: { $0.name == "q" })?.value { queue.search(q) }
        }
    }
}

/// A button's icon in the window's header: in the header's own icon colour on the Mac.
private struct HeaderIcon: View {
    @Environment(\.fanous) private var theme
    let title: String
    let symbol: String

    var body: some View {
        #if os(macOS)
            Label(title, systemImage: symbol).labelStyle(.iconOnly)
                .foregroundStyle(Color(theme.parts.navIcon))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
                .help(title)
        #else
            Label(title, systemImage: symbol)
        #endif
    }
}

/// The signed-in reviewer, language, appearance, diagnostics and sign-out.
struct AccountMenu: View {
    @Environment(\.l10n) private var l10n
    @Environment(AppSettings.self) private var settings
    @State private var showingSettings = false
    @State private var confirmSignOut = false
    let session: AdminSession
    let capture: CaptureMonitor

    var body: some View {
        #if os(iOS)
            Button {
                confirmSignOut = false
                showingSettings = true
            } label: {
                accountLabel
            }
            .accessibilityIdentifier("account-menu")
            .popover(isPresented: $showingSettings) {
                if confirmSignOut {
                    signOutConfirmation
                        .frame(idealWidth: 320, maxWidth: 320, idealHeight: 280, maxHeight: 280)
                        .presentationCompactAdaptation(.popover)
                        .fanousMenuPanel()
                } else {
                    SettingsPopover {
                        if let name = session.profile?.displayName ?? session.account?.label {
                            SettingsPopoverRow(name)
                                .fontWeight(.semibold)
                                .foregroundStyle(Fanous.textSecondary)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("admin-account-name")
                            Divider()
                        }
                        ForEach(LanguageChoice.allCases, id: \.self) { choice in
                            Button {
                                settings.languageChoice = choice
                                showingSettings = false
                            } label: {
                                SettingsPopoverRow(
                                    choice.title(device: settings.deviceLanguage, l10n),
                                    symbol: settings.languageChoice == choice ? "checkmark" : nil)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(settings.languageChoice == choice ? .isSelected : [])
                            .accessibilityIdentifier("language-\(choice.rawValue)")
                        }
                        Divider()
                        ForEach(AppTheme.allCases, id: \.self) { theme in
                            Button {
                                settings.theme = theme
                                showingSettings = false
                            } label: {
                                SettingsPopoverRow(
                                    l10n("theme.\(theme.rawValue)"),
                                    symbol: settings.theme == theme ? "checkmark" : nil)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(settings.theme == theme ? .isSelected : [])
                        }
                        Divider()
                        DiagnosticsConsentView(telemetry: session.services.telemetry, identifier: "admin-diagnostics")
                            .padding(.vertical, FanousScale.spacingSm)
                        Divider()
                        // Below Diagnostics, with the other account action, so the rows above keep their place.
                        if session.canAddPasskey {
                            Button {
                                showingSettings = false
                                Task { await session.addPasskey() }
                            } label: {
                                SettingsPopoverRow(l10n("passkey.add"), symbol: "person.badge.key")
                            }
                            .buttonStyle(.plain)
                            .disabled(session.isAddingPasskey)
                            .accessibilityIdentifier("account-add-passkey")
                            Divider()
                        }
                        Button(role: .destructive) {
                            confirmSignOut = true
                        } label: {
                            SettingsPopoverRow(l10n("admin.signOut"), symbol: "rectangle.portrait.and.arrow.right")
                                .foregroundStyle(Fanous.errorText)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("sign-out")
                    }
                    .fanousMenuPanel()
                }
            }
        #else
            @Bindable var settings = settings
            Menu {
                if let name = session.profile?.displayName ?? session.account?.label { Text(name) }
                Picker(l10n("common.language"), selection: $settings.languageChoice) {
                    ForEach(LanguageChoice.allCases, id: \.self) { choice in
                        Text(choice.title(device: settings.deviceLanguage, l10n)).tag(choice)
                    }
                }
                Picker(l10n("common.theme"), selection: $settings.theme) {
                    Text(l10n("theme.light")).tag(AppTheme.light)
                    Text(l10n("theme.dark")).tag(AppTheme.dark)
                }
                if session.canAddPasskey {
                    Divider()
                    Button {
                        Task { await session.addPasskey() }
                    } label: {
                        Label(l10n("passkey.add"), systemImage: "person.badge.key")
                    }
                    .disabled(session.isAddingPasskey)
                    .accessibilityIdentifier("account-add-passkey")
                }
                Divider()
                Button(l10n("diagnostics.toggle") + ": " + l10n(settings.telemetryEnabled ? "diagnostics.on" : "diagnostics.off"))
                {
                    showingSettings = true
                }
                Divider()
                Button(l10n("admin.signOut"), role: .destructive) { confirmSignOut = true }
                    .accessibilityIdentifier("sign-out")
            } label: {
                accountLabel
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .accessibilityIdentifier("account-menu")
            .sheet(isPresented: $showingSettings) {
                DiagnosticsConsentSheet(telemetry: session.services.telemetry, identifier: "admin-diagnostics")
                    #if os(macOS)
                        .toggleStyle(FanousCheckboxStyle())
                    #endif
            }
            .sheet(isPresented: $confirmSignOut) { signOutConfirmation }
        #endif
    }

    private var signOutConfirmation: some View {
        ConfirmSheet(
            title: l10n("admin.signOut.title"), message: l10n("admin.signOut.message"),
            actionTitle: l10n("admin.signOut")
        ) { Task { await session.signOut() } }
        .adminPrivacy(capture)
    }

    private var accountLabel: some View {
        HeaderIcon(title: l10n("admin.account"), symbol: "person.crop.circle")
    }
}
