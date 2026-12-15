import AUNCoreBridge
import AUNDesign
import SwiftUI

/// "Share channel" in the identity menu: the channel being acted as, by the link the web's channel Share copies.
/// tvOS has no share sheet, so it shows nothing there.
struct ChannelShareMenuItem: View {
    @Environment(\.l10n) private var l10n
    let session: StudioSession

    var body: some View {
        #if !os(tvOS)
            if let channel = session.channel,
                let url = StudioShareLinks.channel(channel, environment: session.environment, language: l10n.language)
            {
                ShareLink(item: url) {
                    Label(l10n("studio.channel.share"), systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("channel-share")
            }
        #endif
    }
}
