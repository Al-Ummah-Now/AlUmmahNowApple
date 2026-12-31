import AUNCoreBridge
import AUNDesign
import SwiftUI

/// The Mac's Permissions section, rebuilt for another channel or account.
struct PermissionsSection: View {
    let session: StudioSession

    var body: some View {
        if let channel = session.channel, let account = session.account?.id {
            TeamView(session: session, channel: channel, accountID: account).id("\(account):\(channel.id)")
        } else {
            FirstChannelView(session: session)
        }
    }
}

/// Studio → Permissions for one channel: who helps run it and with which role, open invitations, and the activity log.
/// Shown to roles that may see the team; what the role may not do is not shown. Ownership moves only by a super admin.
struct TeamView: View {
    private enum Page: Hashable { case team, activity }

    @Environment(\.l10n) private var l10n
    let session: StudioSession
    let channel: StudioChannel
    @State private var model: TeamModel
    @State private var page = Page.team
    @State private var removing: TeamMember?
    @State private var leaving = false

    init(session: StudioSession, channel: StudioChannel, accountID: String) {
        self.session = session
        self.channel = channel
        let model = TeamModel(channelID: channel.id, accountID: accountID, service: session.services.team)
        model.onChange = { [weak session] in
            guard let session, session.account?.id == accountID else { return }
            await session.refreshChannels()
        }
        model.onLeft = { [weak session] in
            guard let session, session.account?.id == accountID else { return }
            await session.didLeave(channel.id)
        }
        model.onError = { [weak session] in session?.note($0, forAccount: accountID) }
        _model = State(initialValue: model)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                    Text(l10n("studio.team.teamDescription")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Picker(l10n("studio.permissions.title"), selection: $page) {
                        Text(l10n("studio.team.tabTeam")).tag(Page.team)
                        Text(l10n("studio.team.tabActivity")).tag(Page.activity)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityIdentifier("team-tabs")
                    switch page {
                    case .team: team(proxy)
                    case .activity: TeamActivityView(model: model)
                    }
                }
                .padding(FanousScale.spacingLg)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            #if os(iOS)
                .scrollDismissesKeyboard(.interactively)
            #endif
        }
        .refreshable { await reload() }
        .fanousPage()
        .holdsDraft(!model.invitee.isEmpty && model.busy != .form)
        .task { await model.refresh() }
        .onChange(of: channel.grantableRoles, initial: true) { _, roles in
            if !roles.contains(model.role), let first = roles.first { model.role = first }
        }
        .sheet(item: $removing) { member in
            ConfirmSheet(
                title: l10n("studio.team.remove"),
                message: l10n("studio.team.removeConfirm", DisplayFormat.isolate(TeamText.name(member, l10n))),
                actionTitle: l10n("studio.team.remove")
            ) { Task { await model.remove(member) } }
        }
        .sheet(isPresented: $leaving) {
            ConfirmSheet(
                title: l10n("studio.team.leave"), message: l10n("studio.team.leaveConfirm"),
                actionTitle: l10n("studio.team.leave")
            ) { Task { await model.leave() } }
        }
    }

    private func reload() async {
        switch page {
        case .team: await model.refresh()
        case .activity: await model.loadActivity()
        }
    }

    @ViewBuilder private func team(_ proxy: ScrollViewProxy) -> some View {
        people
        if let invites = model.team?.invites, !invites.isEmpty { pending(invites) }
        if channel.role != .owner { leave }
        // Inviting is this page's one form: it ends the page, as on the web.
        if !channel.grantableRoles.isEmpty, model.team != nil {
            TeamInviteForm(model: model, channel: channel) {
                withAnimation { proxy.scrollTo(TeamInviteForm.fieldID, anchor: .top) }
            }
        }
    }

    private var people: some View {
        TeamCard(title: l10n("studio.team.team")) {
            notice(at: .people)
            switch model.load {
            case .loading: TeamLoading(text: l10n("studio.team.teamLoading"))
            case .failed(let key): TeamLoadFailure(key: key) { Task { await model.refresh() } }
            case .loaded:
                let members = model.team?.members ?? []
                ForEach(members) { member in
                    if member.id != members.first?.id { Divider().overlay(Fanous.divider) }
                    row(member)
                }
                if members.count == 1 {
                    Text(l10n("studio.team.noMembers")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                        .accessibilityIdentifier("team-empty")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("team-people")
    }

    private func row(_ member: TeamMember) -> some View {
        let name = TeamText.name(member, l10n)
        let manageable = !member.isYou && channel.canManage(member.role)
        return VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            TeamRow {
                HStack(spacing: FanousScale.spacingMd) {
                    AvatarView(name: member.displayName ?? name, url: member.avatarURL, size: 40)
                        .accessibilityHidden(true)
                    Text(TeamText.fullName(member, l10n)).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
                }
            } controls: {
                if model.busy == .member(member.userID) {
                    ProgressView().controlSize(.small).accessibilityLabel(l10n("common.loading"))
                }
                if manageable {
                    RoleMenu(
                        label: l10n("studio.team.changeRole", name), roles: channel.grantableRoles, role: member.role,
                        identifier: "team-role-\(member.userID)"
                    ) { role in Task { await model.change(member, to: role) } }
                    Button {
                        removing = member
                    } label: {
                        Text(l10n("studio.team.remove")).foregroundStyle(Fanous.errorText)
                    }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .accessibilityLabel("\(l10n("studio.team.remove")), \(name)")
                    .accessibilityIdentifier("team-remove-\(member.userID)")
                } else {
                    CaptionStatusBadge(text: TeamText.role(member.role, l10n), emphasised: false)
                }
            }
            .disabled(model.busy != nil)
            notice(at: .member(member.userID))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("team-member-\(member.userID)")
    }

    private func pending(_ invites: [TeamInvite]) -> some View {
        TeamCard(title: l10n("studio.team.pendingTitle")) {
            ForEach(invites) { invite in
                if invite.id != invites.first?.id { Divider().overlay(Fanous.divider) }
                pendingRow(invite)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("team-pending")
    }

    private func pendingRow(_ invite: TeamInvite) -> some View {
        let name = TeamText.name(invite, l10n)
        return VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            TeamRow {
                VStack(alignment: .leading, spacing: 2) {
                    Text(DisplayFormat.isolate(name)).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
                    Text(TeamText.pending(invite, l10n)).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                }
                .accessibilityElement(children: .combine)
            } controls: {
                if channel.canManage(invite.role) {
                    Button(l10n("studio.team.cancelInvite")) { Task { await model.cancel(invite) } }
                        .buttonStyle(FanousButtonStyle(.secondary))
                        .disabled(model.busy != nil)
                        .accessibilityLabel(l10n("studio.team.cancelInviteLabel", name))
                        .accessibilityIdentifier("team-cancel-\(invite.id)")
                }
            }
            notice(at: .invitation(invite.id))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("team-invite-\(invite.id)")
    }

    private var leave: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            Button {
                leaving = true
            } label: {
                Text(l10n("studio.team.leave")).foregroundStyle(Fanous.errorText)
            }
            .buttonStyle(FanousButtonStyle(.secondary))
            .disabled(model.busy != nil)
            .accessibilityIdentifier("team-leave")
            notice(at: .leave)
        }
    }

    @ViewBuilder private func notice(at place: TeamModel.Place) -> some View {
        if let message = model.message(at: place) {
            TeamNotice(text: l10n(message.key), isError: message.isError, identifier: "team-message")
        }
    }
}

/// Invite by @handle, with suggestions, or by an email typed in full.
struct TeamInviteForm: View {
    static let fieldID = "team-invite-field"

    @Environment(\.l10n) private var l10n
    @FocusState private var editing: Bool
    @Bindable var model: TeamModel
    let channel: StudioChannel
    /// Brings the field to the top of the page.
    let showField: () -> Void

    var body: some View {
        TeamCard(title: l10n("studio.team.inviteTitle")) {
            VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                Text(l10n("studio.team.inviteLabel")).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                    .accessibilityHidden(true)
                TextField(
                    l10n("studio.team.inviteLabel"), text: $model.invitee,
                    prompt: fanousPrompt(l10n("studio.team.invitePlaceholder"))
                )
                .textFieldStyle(.plain).fanousFieldFont(.body).foregroundStyle(Fanous.part(\.formInputText))
                .autocorrectionDisabled().fanousFieldAlignment().focused($editing)
                #if os(iOS)
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never)
                #endif
                .submitLabel(.done).onSubmit { editing = false }
                .fanousFieldBox()
                .disabled(model.busy == .form)
                .fanousHandleField("team-invitee")
                .task(id: model.invitee) { await model.suggest() }
                if editing || !model.people.isEmpty { suggestions }
            }
            .id(Self.fieldID)
            #if os(iOS)
                // iOS keeps only the field above the keyboard, and the suggestions under it stayed hidden.
                .onChange(of: model.people.isEmpty) { _, none in
                    if editing, !none { showField() }
                }
            #endif
            VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                Text(l10n("studio.team.roleLabel")).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                    .accessibilityHidden(true)
                RoleMenu(
                    label: l10n("studio.team.roleLabel"), roles: channel.grantableRoles, role: model.role,
                    identifier: "team-invite-role"
                ) { model.role = $0 }
                .disabled(model.busy == .form)
            }
            VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                Text(l10n("studio.team.roleHelp.\(model.role.rawValue)")).fanousFont(.body)
                    .foregroundStyle(Fanous.textSecondary)
                    .accessibilityIdentifier("team-role-help")
                if let limit = model.team?.maxMembers {
                    Text(DisplayFormat.counted(limit, "studio.team.limit", l10n)).fanousFont(.caption)
                        .foregroundStyle(Fanous.textSecondary)
                        .accessibilityIdentifier("team-limit")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if let message = model.message(at: .form) {
                TeamNotice(text: l10n(message.key), isError: message.isError, identifier: "team-invite-message")
            }
            Button(l10n(model.busy == .form ? "studio.team.inviting" : "studio.team.invite")) {
                editing = false
                Task { await model.invite() }
            }
            .buttonStyle(FanousButtonStyle(.primary))
            .disabled(!model.canInvite)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityIdentifier("team-invite-send")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("team-invite-form")
    }

    @ViewBuilder private var suggestions: some View {
        ForEach(model.people) { person in
            Button {
                model.pick(person)
            } label: {
                HStack(spacing: FanousScale.spacingMd) {
                    AvatarView(name: person.name, url: person.avatarURL, size: 32).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(DisplayFormat.isolate(person.name)).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
                        Text(verbatim: "@\(person.handle)").fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, FanousScale.spacingSm)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("team-suggestion-\(person.handle)")
        }
    }
}

/// Who changed what on the channel, newest first.
struct TeamActivityView: View {
    @Environment(\.l10n) private var l10n
    let model: TeamModel

    var body: some View {
        TeamCard(title: l10n("studio.team.tabActivity")) {
            let entries = model.activity ?? []
            ForEach(entries) { entry in
                if entry.id != entries.first?.id { Divider().overlay(Fanous.divider) }
                row(entry)
            }
            if model.activity?.isEmpty == true, !model.activityLoading {
                Text(l10n("studio.team.noActivity")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                    .accessibilityIdentifier("team-activity-empty")
            }
            if model.activityLoading {
                TeamLoading(text: l10n("studio.team.activityLoading"))
            } else if model.activityFailed {
                TeamLoadFailure(key: "studio.team.error.activityLoadFailed") {
                    Task { await model.loadActivity(more: !entries.isEmpty && model.cursor != nil) }
                }
            } else if model.cursor != nil {
                Button(l10n("studio.team.loadMore")) { Task { await model.loadActivity(more: true) } }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .accessibilityIdentifier("team-activity-more")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("team-activity")
        .task { await model.loadActivity() }
    }

    private func row(_ entry: TeamActivity) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(TeamText.activity(entry, l10n)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(
                DisplayFormat.meta(
                    [DisplayFormat.notificationTime(entry.createdAt, l10n), TeamText.via(entry.via, l10n)], l10n.language)
            )
            .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("team-activity-\(entry.id)")
    }
}
