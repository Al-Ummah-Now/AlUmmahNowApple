import AUNCoreBridge
import AUNDesign
import SwiftUI

/// The team pages opened over Studio: Permissions (iPhone and iPad; the Mac has it in the sidebar), the person's own
/// invitations, and leaving the channel.
enum TeamSheet: Identifiable, Equatable {
    case permissions, invitations, collaborationSettings
    case leave(StudioChannel)

    var id: String {
        switch self {
        case .permissions: "permissions"
        case .invitations: "invitations"
        case .collaborationSettings: "collaborationSettings"
        case .leave(let channel): "leave-\(channel.id)"
        }
    }

    /// UI automation (`-AUNOpenTeamSheet permissions|invitations|leave`): the sheet to open once the channel is read. An
    /// open Mac menu is not in the accessibility tree, so its items cannot be chosen by a test.
    @MainActor static func requested(_ session: StudioSession) -> TeamSheet? {
        switch UserDefaults.standard.string(forKey: "AUNOpenTeamSheet") {
        case "permissions": session.showsPermissions ? .permissions : nil
        case "invitations": .invitations
        case "leave": session.channel.map { .leave($0) }
        default: nil
        }
    }
}

extension View {
    func teamSheets(session: StudioSession) -> some View { modifier(TeamSheets(session: session)) }
}

private struct TeamSheets: ViewModifier {
    @Environment(\.l10n) private var l10n
    @Environment(\.scenePhase) private var scenePhase
    @Environment(StudioWindowState.self) private var window
    let session: StudioSession
    @State private var openedRequest = false
    @State private var hasDraft = false
    @State private var asksToDiscard = false

    func body(content: Content) -> some View {
        @Bindable var window = window
        content
            .sheet(item: $window.teamSheet) { sheet in
                Group {
                    switch sheet {
                    case .permissions:
                        if let channel = session.channel, session.showsPermissions, let account = session.account?.id {
                            page("studio.permissions.title") {
                                TeamView(session: session, channel: channel, accountID: account).id(channel.id)
                            }
                        }
                    case .invitations:
                        page("studio.invitations.title") {
                            InvitationsView(session: session) { channel in
                                window.teamSheet = nil
                                Task { await session.select(channel) }
                            }
                        }
                    case .collaborationSettings:
                        if let channel = session.channel, session.showsCollaborationSettings {
                            page("studio.collab.settings.settingsTitle") {
                                CollaborationSettingsView(session: session, channelID: channel.id).id(channel.id)
                            }
                        }
                    case .leave(let channel): LeaveChannelSheet(session: session, channel: channel)
                    }
                }
                .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
            }
            .onChange(of: session.channel?.id, initial: true) { _, id in
                guard !openedRequest, id != nil, let sheet = TeamSheet.requested(session) else { return }
                openedRequest = true
                window.teamSheet = sheet
            }
            // Permissions closes with the right to see it: the person left, or their role changed. A channel that has just
            // been opened keeps it: a team link selects the channel and asks for the page in one go.
            .onChange(of: session.channel != nil && session.showsPermissions) { _, shown in
                if !shown, window.teamSheet == .permissions { window.teamSheet = nil }
            }
            .task(id: "\(session.account?.id ?? ""):\(scenePhase == .active)") {
                if scenePhase == .active || session.account == nil { await session.invitations.load(session) }
            }
    }

    private func page(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        NavigationStack {
            content()
                .hearsDraft($hasDraft)
                .interactiveDismissDisabled(hasDraft)
                .discardQuestion(isAsked: $asksToDiscard) { window.teamSheet = nil }
                .navigationTitle(l10n(title))
                #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    #if os(iOS)
                        ToolbarItem(placement: .principal) {
                            Text(l10n(title)).fanousFont(.headline).foregroundStyle(Fanous.textPrimary)
                        }
                    #endif
                    ToolbarItem(placement: .cancellationAction) {
                        Button(l10n("common.done")) {
                            if hasDraft { asksToDiscard = true } else { window.teamSheet = nil }
                        }
                        .accessibilityIdentifier("team-done")
                    }
                }
        }
        #if os(macOS)
            .frame(minWidth: 560, minHeight: 520)
        #endif
    }
}

/// Leaving from the menu: most roles have no Permissions page to leave from. Stays open with what went wrong.
struct LeaveChannelSheet: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    let session: StudioSession
    let channel: StudioChannel
    @State private var leaving = false
    @State private var failed = false
    @State private var contentHeight: CGFloat = 240

    var body: some View {
        ScrollView {
            VStack(spacing: FanousScale.spacingLg) {
                Image(systemName: "rectangle.portrait.and.arrow.right").font(.title).foregroundStyle(Fanous.errorText)
                    .accessibilityHidden(true)
                Text(l10n("studio.leave.title", DisplayFormat.isolate(channel.displayName(l10n.language)))).fanousFont(.title)
                    .foregroundStyle(Fanous.textPrimary).accessibilityAddTraits(.isHeader)
                Text(l10n("studio.leave.body")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                if failed {
                    Text(l10n("studio.leave.failed")).fanousFont(.body).foregroundStyle(Fanous.errorText)
                        .accessibilityIdentifier("leave-error")
                        .onAppear { AccessibilityNotification.Announcement(l10n("studio.leave.failed")).post() }
                }
                ViewThatFits {
                    HStack(spacing: FanousScale.spacingMd) { buttons }
                    VStack(spacing: FanousScale.spacingMd) { buttons }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.center)
            .padding(FanousScale.spacingXl)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: { height in
                if height > 0 { contentHeight = ceil(height) }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .fanousPage()
        .interactiveDismissDisabled(leaving)
        // As tall as its words, like every other confirmation (Apple #264).
        #if os(iOS)
            .presentationDetents([.height(contentHeight)])
            .presentationBackground { FanousSurfaceKind(kind: .page, shape: .rect) }
        #else
            .frame(width: 480, height: contentHeight)
        #endif
    }

    @ViewBuilder private var buttons: some View {
        Button(l10n("common.cancel")) { dismiss() }
            .buttonStyle(FanousButtonStyle(.primary))
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("confirm-cancel")
        Button(role: .destructive) {
            leaving = true
            failed = false
            Task {
                failed = await !session.leave(channel)
                leaving = false
                if !failed { dismiss() }
            }
        } label: {
            Text(l10n("studio.leave.confirm")).foregroundStyle(Fanous.errorText)
        }
        .buttonStyle(FanousButtonStyle(.secondary))
        .accessibilityIdentifier("confirm-action")
        .disabled(leaving)
    }
}

/// The menu's team entries: the channel's Permissions, the person's own invitations, and leaving someone else's channel.
struct TeamMenuItems: View {
    @Environment(\.l10n) private var l10n
    @Environment(StudioWindowState.self) private var window
    let session: StudioSession

    /// Whether any row is shown, so the menu draws no empty group.
    static func isShown(_ session: StudioSession) -> Bool {
        #if os(iOS)
            if session.showsPermissions { return true }
        #endif
        return session.showsCollaborationSettings || !session.invitations.isEmpty || leavable(session) != nil
    }

    /// The channel the person can leave: any but their own.
    private static func leavable(_ session: StudioSession) -> StudioChannel? {
        guard let channel = session.channel, channel.role != .owner else { return nil }
        return channel
    }

    var body: some View {
        #if os(iOS)
            if session.showsPermissions {
                FanousMenuButton(l10n("studio.permissions.title"), symbol: "person.badge.key") {
                    window.teamSheet = .permissions
                }
                .accessibilityIdentifier("channel-permissions")
            }
        #endif
        if session.showsCollaborationSettings {
            FanousMenuButton(l10n("studio.collab.settings.settingsTitle"), symbol: "person.2") {
                window.teamSheet = .collaborationSettings
            }
            .accessibilityIdentifier("channel-collaborations")
        }
        if !session.invitations.isEmpty {
            FanousMenuButton(invitationsTitle(session, l10n), symbol: "envelope") { window.teamSheet = .invitations }
                .accessibilityIdentifier("channel-invitations")
        }
        if let channel = Self.leavable(session) {
            FanousMenuButton(
                l10n("studio.team.leave"), symbol: "rectangle.portrait.and.arrow.right", role: .destructive
            ) { window.teamSheet = .leave(channel) }
            .accessibilityIdentifier("channel-leave")
        }
    }
}

/// "Channel invitations (2)".
@MainActor func invitationsTitle(_ session: StudioSession, _ l10n: L10n) -> String {
    l10n("studio.invitations.count", DisplayFormat.number(session.invitations.count, l10n.language))
}

/// For someone who has no channel yet: an invitation may be how they get one.
struct FirstInvitations: View {
    @Environment(\.l10n) private var l10n
    @Environment(StudioWindowState.self) private var window
    let session: StudioSession

    var body: some View {
        if !session.invitations.isEmpty {
            Button {
                window.teamSheet = .invitations
            } label: {
                Label(invitationsTitle(session, l10n), systemImage: "envelope").frame(maxWidth: .infinity)
            }
            .buttonStyle(FanousButtonStyle(.secondary))
            .accessibilityIdentifier("first-channel-invitations")
        }
    }
}
