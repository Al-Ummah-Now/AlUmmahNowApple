#if os(iOS) || os(macOS)
    import AUNAccount
    import AUNDesign
    import SwiftUI

    /// The acting identity's avatar beside a comment, reply, chat or post input. The identity is chosen only in the
    /// account sheet's "Acting as" row; inputs show it and never offer their own picker (owner, 2026-12-16).
    struct ActingAvatar: View {
        @Environment(\.l10n) private var l10n
        let actions: ViewerActions
        var size: Double = 32

        var body: some View {
            if actions.isSignedIn {
                let name = actions.actingName(l10n.language)
                ZStack {
                    AvatarView(name: name ?? l10n("viewer.identity.personal"), url: actions.authorPhoto, size: size, ring: false)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    l10n(
                        "viewer.identity.as",
                        IdentityName.spoken(name, isPersonal: !actions.isActingAsChannel, l10n))
                )
                .accessibilityAddTraits(.isImage)
                .accessibilityIdentifier("acting-avatar")
            }
        }
    }
#endif
