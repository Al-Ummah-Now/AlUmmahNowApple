import AUNCoreBridge
import AUNDesign
import SwiftUI

/// The channel of the Short on screen, or its several channels, for each place of the tall player. On a Short made for kids
/// the names are text, without a link or Subscribe.
struct ShortChannel: View {
    @Environment(\.l10n) private var l10n
    enum Place { case overVideo, line, buttons }
    let place: Place
    let video: Video
    let profile: ViewerChannelProfile?
    let service: (any ViewerCollectionsServing)?
    let openVideo: (String) -> Void

    var body: some View {
        switch place {
        case .overVideo:
            #if !os(tvOS)
                overVideo
            #endif
        case .line:
            #if os(tvOS)
                line
            #else
                if video.credits(l10n.language).isEmpty, !video.madeForKids, let id = video.channelID, let service,
                    profile != nil
                {
                    name(id: id, service).foregroundStyle(Fanous.textSecondary)
                } else {
                    line
                }
            #endif
        case .buttons: buttons
        }
    }

    #if !os(tvOS)
        /// The channel's name, which opens its page, with Subscribe: in one line where both fit.
        @ViewBuilder private var overVideo: some View {
            if !video.credits(l10n.language).isEmpty || video.madeForKids {
                line
            } else if let id = video.channelID, let service, let profile {
                let name = name(id: id, service)
                let subscribe = ViewerChannelSubscribeButton(
                    id: id, profile: profile, service: service, showsCount: false)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: FanousScale.spacingMd) {
                        name.fixedSize()
                        subscribe.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                        name
                        subscribe
                    }
                }
            } else {
                line
            }
        }

        /// The channel's name, which opens its page.
        private func name(id: String, _ service: any ViewerCollectionsServing) -> some View {
            NavigationLink {
                page(id: id, service)
            } label: {
                Text(video.displayChannelName(l10n.language) ?? l10n("viewer.search.channel"))
                    .fanousSizedText(15, relativeTo: .subheadline)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("viewer-short-channel")
        }
    #endif

    /// Subscribe, and on Apple TV a button for the channel's page, as nothing under the video takes the remote. The channel's
    /// picture is only on the normal page. A Short of several channels has them under its title, with the list that holds
    /// each one's Subscribe.
    @ViewBuilder private var buttons: some View {
        if !video.credits(l10n.language).isEmpty {
            #if os(tvOS)
                line
            #endif
        } else if !video.madeForKids, let id = video.channelID, let service, let profile {
            #if os(tvOS)
                NavigationLink {
                    page(id: id, service)
                } label: {
                    ShortButtonLabel(
                        icon: "person.crop.circle",
                        title: video.displayChannelName(l10n.language) ?? l10n("viewer.search.channel"), isOverVideo: false)
                }
                .shortColumnButton()
                .accessibilityIdentifier("viewer-short-channel")
            #endif
            ViewerChannelSubscribeButton(id: id, profile: profile, service: service, showsCount: false)
                .font(.caption)
        }
    }

    private func page(id: String, _ service: any ViewerCollectionsServing) -> some View {
        ViewerCollectionView(
            id: id, title: video.displayChannelName(l10n.language) ?? l10n("viewer.search.channel"),
            playlist: false, service: service, openVideo: openVideo)
    }

    @ViewBuilder private var line: some View {
        let credits = video.credits(l10n.language)
        if !credits.isEmpty {
            #if os(tvOS)
                TVCreditRow(channels: credits, item: .video(video.id), namesOnly: video.madeForKids, service: service)
                    .id(video.id)
            #else
                CreditedChannelsRow(channels: credits, item: .video(video.id), namesOnly: video.madeForKids, service: service)
                    .id(video.id)
            #endif
        } else if let channel = video.displayChannelName(l10n.language) {
            Text(channel).foregroundStyle(Fanous.textMuted)
        }
    }
}
