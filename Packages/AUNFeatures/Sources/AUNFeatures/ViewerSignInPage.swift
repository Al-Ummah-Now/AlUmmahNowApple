#if os(iOS)
    import AUNAccount
    import AUNDesign
    import SwiftUI

    /// Subscriptions and You for a guest: what the page would hold, and sign-in on the page itself.
    struct ViewerSignInPage: View {
        @Environment(\.l10n) private var l10n
        let section: ViewerSection
        let session: ViewerSession

        var body: some View {
            ScrollView {
                VStack(spacing: FanousScale.spacingLg) {
                    Image(systemName: section.icon)
                        .font(.system(size: 44))
                        .foregroundStyle(Fanous.accent)
                        .accessibilityHidden(true)
                    Text(l10n("viewer.signIn.\(section.id)"))
                        .fanousFont(.body)
                        .foregroundStyle(Fanous.textPrimary)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("sign-in-page")
                    Button {
                        Task { await session.signIn() }
                    } label: {
                        if session.isSigningIn {
                            ProgressView().accessibilityLabel(l10n("studio.signIn.progress"))
                        } else {
                            Text(l10n("viewer.account.signIn"))
                        }
                    }
                    .buttonStyle(FanousButtonStyle(.primary))
                    .disabled(session.isSigningIn)
                    .accessibilityIdentifier("page-sign-in")
                }
                .frame(maxWidth: 420)
                .padding(FanousScale.spacingXl)
                .padding(.top, 60)
                .frame(maxWidth: .infinity)
            }
            .fanousPage()
        }
    }
#endif
