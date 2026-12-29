#if os(macOS) || os(iOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    struct ViewerAccountLinks: View {
        @Environment(\.l10n) private var l10n
        @State private var hasChannels = false
        @State private var invites = 0
        @State private var choosesLook = false
        let core: CoreBridge

        var body: some View {
            let origin = core.environment.webBaseURL.appending(path: l10n.language.rawValue)
            // On the sheet's raised rows in the theme's link colour, like the identity and sign-out sections: the list's
            // own rows came out system grey on iOS dark, and bare in the system blue on the Mac.
            Section {
                themeAndLanguage
                link(l10n("viewer.more.settings"), origin.appending(path: "settings"))
                if hasChannels { link(l10n("viewer.more.studio"), origin.appending(path: "studio")) }
                if invites > 0 {
                    link(
                        l10n("viewer.more.invites", DisplayFormat.number(invites, l10n.language)),
                        origin.appending(path: "settings/channel-invites"))
                }
            }
            .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
            .task {
                guard let service = core.subscriptions as? any ViewerAccountMenuServing else { return }
                async let channels = try? service.hasChannels()
                async let count = try? service.invitations()
                (hasChannels, invites) = await (channels ?? false, count ?? 0)
            }
        }

        /// The app's own settings, one press from the picture; the rows below open the website.
        private var themeAndLanguage: some View {
            Button {
                choosesLook = true
            } label: {
                HStack {
                    Text(l10n("common.themeAndLanguage")).foregroundStyle(Fanous.textPrimary)
                    Spacer(minLength: FanousScale.spacingSm)
                    Text(l10n("language.\(l10n.language.rawValue)")).foregroundStyle(Fanous.textSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("account-theme-language")
            .sheet(isPresented: $choosesLook) { ThemeAndLanguageSheet() }
        }

        private func link(_ title: String, _ destination: URL) -> some View {
            Link(destination: destination) { Text(title).foregroundStyle(Fanous.link) }
        }
    }
#endif
