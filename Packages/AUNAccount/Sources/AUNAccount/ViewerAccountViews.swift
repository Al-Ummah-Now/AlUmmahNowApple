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
                        Text(l10n("viewer.account.signIn")).fanousFont(.label).fontWeight(.semibold)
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
                        name: session.account?.label ?? "?", url: session.profilePhotoURL,
                        size: 30, ring: false, inHeader: true
                    )
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l10n("viewer.account.title"))
                .accessibilityValue(session.account?.label ?? "")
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
        @State private var leaving = false
        @State private var deleting: StudioAccount?

        public init(session: ViewerSession, @ViewBuilder extra: () -> Extra) {
            self.session = session
            self.extra = extra()
        }

        public var body: some View {
            NavigationStack {
                List {
                    if let account = session.account {
                        Section { identity(account) }
                            .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                        if let record = session.openDeletion(of: account.id), !session.isDeletingAccount {
                            Section { pendingDeletion(record, account) }
                                .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                        }
                    }
                    extra
                    if let account = session.account {
                        Section {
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
                .navigationTitle(l10n("viewer.account.title"))
                .fanousHeaderBar()
                #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                #endif
                .task { await session.refreshProfilePhoto() }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(l10n("common.dismiss")) { dismiss() }.accessibilityIdentifier("account-done")
                    }
                }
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
                .frame(minWidth: 420, minHeight: 420)
            #endif
        }

        private func identity(_ account: StudioAccount) -> some View {
            HStack(spacing: FanousScale.spacingMd) {
                AvatarView(name: account.label, url: session.profilePhotoURL, size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.label).fanousFont(.title).foregroundStyle(Fanous.textPrimary)
                        .accessibilityIdentifier("account-name")
                    if let email = account.email, email != account.label {
                        OneLineAddress(email).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, FanousScale.spacingXs)
            .accessibilityElement(children: .combine)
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
#endif
