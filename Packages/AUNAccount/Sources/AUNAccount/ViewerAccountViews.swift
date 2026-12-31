// The account sheets are on iPhone, iPad and Mac; Apple TV has no sign-in in the app.
#if !os(tvOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// The header's account control, as on the website: "Sign in" while signed out, the avatar once signed in, which opens
    /// the account sheet (name, email, sign out, delete account).
    public struct ViewerAccountButton: View {
        @Environment(\.l10n) private var l10n
        let session: ViewerSession
        @Binding var showingAccount: Bool

        public init(session: ViewerSession, showingAccount: Binding<Bool>) {
            self.session = session
            _showingAccount = showingAccount
        }

        public var body: some View {
            switch session.phase {
            case .loading:
                EmptyView()
            case .signedOut:
                Button {
                    Task { await session.signIn() }
                } label: {
                    if session.isSigningIn {
                        ProgressView().accessibilityLabel(l10n("studio.signIn.progress"))
                    } else {
                        Text(l10n("viewer.account.signIn")).fanousToolbarFont(.label).fontWeight(.semibold)
                            .foregroundStyle(Fanous.part(\.navIcon))
                    }
                }
                .disabled(session.isSigningIn)
                .accessibilityIdentifier("sign-in")
            case .signedIn:
                Button {
                    showingAccount = true
                } label: {
                    AvatarView(
                        name: session.actingChannel?.displayName(l10n.language) ?? session.personalName
                            ?? l10n("viewer.identity.personal"),
                        url: session.actingChannel.map(\.avatarURL) ?? session.profilePhotoURL,
                        size: 30, ring: false, inHeader: true
                    )
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l10n("viewer.account.title"))
                .accessibilityValue(
                    IdentityName.spoken(
                        session.actingChannel?.displayName(l10n.language) ?? session.personalName,
                        isPersonal: session.actingChannel == nil, l10n)
                )
                .accessibilityIdentifier("account-button")
                .task(id: session.account?.id) { await session.refreshProfilePhoto() }
            }
        }
    }

    /// The signed-in account: who it is, sign out and delete account (App Store 5.1.1(v)), each confirmed in the app.
    /// `extra` puts the app's own rows (blocked channels, settings links) between the identity and the account actions.
    public struct ViewerAccountSheet<Extra: View>: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.dismiss) private var dismiss
        let session: ViewerSession
        let extra: Extra
        /// Opens a channel's page in the app, once the sheet has closed.
        let openChannel: ((String) -> Void)?
        @State private var leaving = false
        @State private var deleting: StudioAccount?
        /// The "Act as" list stays folded under the "Acting as" row until it is opened.
        @State private var choosing = false

        public init(
            session: ViewerSession, openChannel: ((String) -> Void)? = nil, @ViewBuilder extra: () -> Extra
        ) {
            self.session = session
            self.openChannel = openChannel
            self.extra = extra()
        }

        public var body: some View {
            SheetStack {
                sections
                    .task { await session.refreshChannels() }
                    #if os(macOS)
                        .macSheetTitle(l10n("viewer.account.title"))
                        .macSheetDone(l10n("common.dismiss"), id: "account-done") { dismiss() }
                    #else
                        .navigationTitle(l10n("viewer.account.title"))
                        .fanousHeaderBar()
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button(l10n("common.dismiss")) { dismiss() }.accessibilityIdentifier("account-done")
                            }
                        }
                    #endif
            }
            .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
            .sheet(isPresented: $leaving) {
                ConfirmSheet(
                    title: l10n("viewer.account.signOutTitle"), message: l10n("viewer.account.signOutMessage"),
                    actionTitle: l10n("studio.account.signOut")
                ) {
                    Task {
                        await session.signOut()
                        dismiss()
                    }
                }
            }
            .sheet(item: $deleting) { account in
                DeleteAccountSheet(account: account, session: session) { dismiss() }
            }
            .onChange(of: session.phase) { _, phase in if phase == .signedOut { dismiss() } }
            #if os(macOS)
                // As wide as before, and only as tall as its cards (`sections`) or the screen.
                .frame(width: 420)
            #endif
        }

        @ViewBuilder private var sections: some View {
            #if os(macOS)
                // A Mac sheet takes its content's height. A List filled the old fixed height, which left a dead gap under
                // the last section, and drew each section as a full-width strip on the page: the sections are the raised
                // cards the iOS list draws instead.
                VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                    if let account = session.account {
                        card { identity }
                        if let record = session.openDeletion(of: account.id), !session.isDeletingAccount {
                            card { pendingDeletion(record, account) }
                        }
                        ForEach(channelGroups, id: \.title) { group in
                            card {
                                Text(l10n(group.title)).fanousFont(.caption).fontWeight(.semibold)
                                    .foregroundStyle(Fanous.textSecondary).accessibilityAddTraits(.isHeader)
                                ForEach(group.channels) { channelRow($0) }
                            }
                        }
                        card { extra }
                        card { accountActions(account) }.buttonStyle(.plain)
                    }
                    if let notice = session.notice {
                        Text(l10n(notice)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                            .accessibilityIdentifier("notice")
                    }
                }
                .padding(FanousScale.spacingLg)
                .frame(maxWidth: .infinity, alignment: .top)
                .fanousSheetHeight()
                .fanousPage()
            #else
                List {
                    if let account = session.account {
                        Section { identity }
                            .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                        if let record = session.openDeletion(of: account.id), !session.isDeletingAccount {
                            Section { pendingDeletion(record, account) }
                                .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                        }
                    }
                    ForEach(channelGroups, id: \.title) { group in
                        Section {
                            ForEach(group.channels) { channelRow($0) }
                        } header: {
                            Text(l10n(group.title)).foregroundStyle(Fanous.textSecondary)
                        }
                        .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                    }
                    extra
                    if let account = session.account {
                        Section { accountActions(account) }
                            .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                    }
                    if let notice = session.notice {
                        Section {
                            Text(l10n(notice)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                                .accessibilityIdentifier("notice")
                        }
                        .listRowBackground(Color.clear)
                    }
                }
                .scrollContentBackground(.hidden)
                .fanousPage()
            #endif
        }

        #if os(macOS)
            private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) { content() }
                    .padding(FanousScale.spacingMd)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Fanous.surfaceRaised, in: FanousShape.rounded(10))
            }
        #endif

        @ViewBuilder private func accountActions(_ account: StudioAccount) -> some View {
            Button {
                leaving = true
            } label: {
                Label(l10n("studio.account.signOut"), systemImage: "rectangle.portrait.and.arrow.right")
                    .foregroundStyle(Fanous.textPrimary)
            }
            .disabled(session.isDeletingAccount)
            .accessibilityIdentifier("account-sign-out")
            Button(role: .destructive) {
                deleting = account
            } label: {
                Label(l10n("studio.deleteAccount.button"), systemImage: "trash")
                    .foregroundStyle(Fanous.errorText)
            }
            .disabled(session.isSigningIn || session.isDeletingAccount)
            .accessibilityIdentifier("account-delete")
        }

        private var channelGroups: [ViewerChannelGroup] {
            openChannel == nil ? [] : ViewerChannelGroup.groups(session.channels)
        }

        /// Opens the channel's page. "Acting as" above is the one place that chooses the identity.
        private func channelRow(_ channel: StudioChannel) -> some View {
            let name = channel.displayName(l10n.language)
            let role = channel.role == .owner ? nil : l10n("studio.team.role.\(channel.role.rawValue)")
            return Button {
                dismiss()
                openChannel?(channel.id)
            } label: {
                HStack(spacing: FanousScale.spacingMd) {
                    AvatarView(name: name, url: channel.avatarURL)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).fanousFont(.body).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary).lineLimit(1)
                        if let role { Text(role).fanousFont(.caption).foregroundStyle(Fanous.textSecondary) }
                    }
                    Spacer(minLength: FanousScale.spacingSm)
                    Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                        .foregroundStyle(Fanous.textSecondary).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(DisplayFormat.meta([name, role], l10n.language))
            .accessibilityHint(l10n("viewer.channel.open"))
            .accessibilityIdentifier("your-channel-\(channel.id)")
        }

        /// The "Acting as" row, and the "Act as" list under it while it is open.
        @ViewBuilder private var identity: some View {
            actingAs
            if choosing {
                choice(session.personalName, photo: session.profilePhotoURL, channel: nil)
                ForEach(session.channels) { channel in
                    choice(channel.displayName(l10n.language), photo: channel.avatarURL, channel: channel)
                }
            }
        }

        /// The identity everything is done as: the acting channel, or the person's own name with a "Personal" tag. It
        /// opens the "Act as" list; nothing else in the app chooses the identity (owner, 2026-12-16).
        private var actingAs: some View {
            let channel = session.actingChannel
            let name = channel?.displayName(l10n.language) ?? session.personalName
            return Button {
                withAnimation(.snappy) { choosing.toggle() }
            } label: {
                HStack(spacing: FanousScale.spacingMd) {
                    AvatarView(
                        name: name ?? l10n("viewer.identity.personal"),
                        url: channel.map(\.avatarURL) ?? session.profilePhotoURL, size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l10n("viewer.identity.actingAs")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                        IdentityName(name: name, isPersonal: channel == nil)
                    }
                    Spacer(minLength: FanousScale.spacingSm)
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Fanous.textSecondary)
                        .rotationEffect(.degrees(choosing ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .padding(.vertical, FanousScale.spacingXs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            // Combining the row's children drops the button trait: VoiceOver and UI tests must still see a button.
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(l10n("viewer.identity.actingAs"))
            .accessibilityValue(IdentityName.spoken(name, isPersonal: channel == nil, l10n))
            .accessibilityHint(l10n(choosing ? "viewer.identity.close" : "viewer.identity.open"))
            .accessibilityIdentifier("acting-as")
        }

        private func choice(_ name: String?, photo: URL?, channel: StudioChannel?) -> some View {
            let selected = session.actingChannel?.id == channel?.id
            return Button {
                Task {
                    await session.actAs(channel)
                    withAnimation(.snappy) { choosing = false }
                }
            } label: {
                HStack(spacing: FanousScale.spacingMd) {
                    AvatarView(name: name ?? l10n("viewer.identity.personal"), url: photo)
                    IdentityName(name: name, isPersonal: channel == nil)
                    Spacer(minLength: FanousScale.spacingSm)
                    if selected {
                        Image(systemName: "checkmark").foregroundStyle(Fanous.accent).accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, FanousScale.spacingLg)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(IdentityName.spoken(name, isPersonal: channel == nil, l10n))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("identity-" + (channel?.id ?? "personal"))
        }

        @ViewBuilder private func pendingDeletion(_ record: DeletionRecord, _ account: StudioAccount) -> some View {
            Text(l10n(DeletionText.open(record))).fanousFont(.body).foregroundStyle(Fanous.errorText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("deletion-banner")
            let asks = record.stage == .deleteSent && !record.unsettled
            Button(l10n(asks ? "studio.deleteAccount.check" : "studio.deleteAccount.finish")) {
                if asks {
                    Task { await session.checkDeletions() }
                } else {
                    deleting = account
                }
            }
            .disabled(session.isSigningIn)
            .accessibilityIdentifier("deletion-finish")
        }
    }

    extension ViewerAccountSheet where Extra == EmptyView {
        public init(session: ViewerSession) { self.init(session: session) { EmptyView() } }
    }

    /// The session's message on the home screen (a sign-in that failed, an account that was deleted), until dismissed.
    public struct ViewerNoticeToast: View {
        @Environment(\.l10n) private var l10n
        let session: ViewerSession
        /// The account sheet is open and says it there.
        let hidden: Bool

        public init(session: ViewerSession, hidden: Bool = false) {
            self.session = session
            self.hidden = hidden
        }

        public var body: some View {
            if let notice = session.notice, !hidden {
                HStack(spacing: FanousScale.spacingMd) {
                    Text(l10n(notice)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("notice")
                    Button(l10n("common.dismiss")) { session.notice = nil }
                        .buttonStyle(FanousButtonStyle(.secondary))
                        .accessibilityIdentifier("notice-dismiss")
                }
                .padding(FanousScale.spacingMd)
                .fanousMaterial(.raised) { .rounded($0.md) }
                .padding(FanousScale.spacingLg)
                .frame(maxWidth: 560)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    /// An identity's name; the person's own identity carries a "Personal" tag, or is called "Personal" with no name.
    public struct IdentityName: View {
        @Environment(\.l10n) private var l10n
        let name: String?
        let isPersonal: Bool

        public init(name: String?, isPersonal: Bool) {
            self.name = name
            self.isPersonal = isPersonal
        }

        public var body: some View {
            HStack(spacing: FanousScale.spacingSm) {
                Text(name ?? l10n("viewer.identity.personal")).fanousFont(.body).fontWeight(.semibold)
                    .foregroundStyle(Fanous.textPrimary).lineLimit(1).truncationMode(.tail)
                    .layoutPriority(1)
                if isPersonal && name != nil {
                    Text(l10n("viewer.identity.personal")).fanousFont(.caption).fontWeight(.medium)
                        .foregroundStyle(Fanous.textSecondary).lineLimit(1).fixedSize()
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .overlay { Capsule().strokeBorder(Fanous.outline, lineWidth: 1) }
                        .accessibilityIdentifier("identity-personal-tag")
                }
            }
        }

        /// "Maryam Siddiqui, Personal" for VoiceOver.
        public static func spoken(_ name: String?, isPersonal: Bool, _ l10n: L10n) -> String {
            let personal = l10n("viewer.identity.personal")
            guard let name else { return personal }
            return isPersonal ? name + (l10n.language.isRTL ? "، " : ", ") + personal : name
        }
    }
#endif
