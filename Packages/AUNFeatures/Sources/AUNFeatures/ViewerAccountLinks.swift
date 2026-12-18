#if os(macOS) || os(iOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    struct ViewerAccountLinks: View {
        @Environment(\.l10n) private var l10n
        @State private var hasChannels = false
        @State private var invites = 0
        let core: CoreBridge

        var body: some View {
            let origin = core.environment.webBaseURL.appending(path: l10n.language.rawValue)
            Section {
                Link(l10n("viewer.more.settings"), destination: origin.appending(path: "settings"))
                if hasChannels { Link(l10n("viewer.more.studio"), destination: origin.appending(path: "studio")) }
                if invites > 0 {
                    Link(
                        l10n("viewer.more.invites", DisplayFormat.number(invites, l10n.language)),
                        destination: origin.appending(path: "settings/channel-invites"))
                }
            }
            .task {
                guard let service = core.subscriptions as? any ViewerAccountMenuServing else { return }
                async let channels = try? service.hasChannels()
                async let count = try? service.invitations()
                (hasChannels, invites) = await (channels ?? false, count ?? 0)
            }
        }
    }
#endif
