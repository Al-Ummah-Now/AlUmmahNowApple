#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// Opens a channel's page from a watch page or a card, when the catalog can show channels.
    struct ChannelLink<Label: View>: View {
        let channelID: String?
        let name: String
        let collections: (any ViewerCollectionsServing)?
        let openVideo: (String) -> Void
        @ViewBuilder let label: () -> Label

        var body: some View {
            if let channelID, let collections {
                NavigationLink {
                    ViewerCollectionView(
                        id: channelID, title: name, playlist: false, service: collections, openVideo: openVideo)
                } label: {
                    label().contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                label()
            }
        }
    }

    /// The web watch page's channel row under the title: the logo, the name over its subscriber count, and Subscribe.
    /// The logo and the name open the channel's page. Signed-in actions put their own Subscribe and bell in the row
    /// (`controls`), in place of the row's Subscribe, and their count in place of the profile's.
    struct WatchChannelRow<Controls: View>: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.viewerSubscriptionSession) private var session
        /// The watch page's, which lays this row out one way or another around an open list.
        @Environment(CreditedChannelsModel.self) private var credit: CreditedChannelsModel?
        @State private var profile: ViewerChannelProfile?
        @State private var count: Int?
        let video: Video
        let collections: (any ViewerCollectionsServing)?
        let openVideo: (String) -> Void
        /// The subscriber count the controls know, which follows the viewer's own Subscribe.
        var subscribers: Int?
        /// Off where the viewer's own actions hide Subscribe.
        var canFollow = true
        /// Replaces the row's Subscribe when given.
        let controls: Controls?

        init(
            video: Video, collections: (any ViewerCollectionsServing)?, openVideo: @escaping (String) -> Void,
            subscribers: Int?, canFollow: Bool = true, @ViewBuilder controls: () -> Controls
        ) {
            self.video = video
            self.collections = collections
            self.openVideo = openVideo
            self.subscribers = subscribers
            self.canFollow = canFollow
            self.controls = controls()
        }

        private var channelID: String? {
            let trimmed = video.channelID?.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed?.isEmpty == false ? trimmed : nil
        }

        var body: some View {
            let credits = video.credits(l10n.language)
            if credits.isEmpty {
                single
            } else if credit != nil {
                CreditedChannelsLine(canFollow: canFollow && collections != nil)
            } else {
                CreditedChannelsRow(
                    channels: credits, item: .video(video.id), namesOnly: video.madeForKids, service: collections,
                    canFollow: canFollow
                )
                .id(video.id)
            }
        }

        private var single: some View {
            let name = ChannelLabel.name(video, profile: profile, l10n.language)
            // One line where the name, the count and Subscribe (with its bell) fit; else Subscribe under the name. In the
            // Mac watch window's side column the name and the count were cut to «Al Um…» and «18.6K s…».
            return ViewThatFits(in: .horizontal) {
                HStack(spacing: FanousScale.spacingMd) {
                    identity(name).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: FanousScale.spacingSm)
                    if !video.madeForKids { trailing }
                }
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    identity(name)
                    if !video.madeForKids { trailing }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("watch-channel")
            .task(id: channelID) {
                guard let channelID, let collections else { return }
                profile = try? await collections.channelProfile(id: channelID)
            }
        }

        /// On a video made for kids the logo and the name are no links.
        private var linkedID: String? { video.madeForKids ? nil : channelID }

        /// The logo, and the name over the subscriber count: each opens the channel's page.
        private func identity(_ name: String) -> some View {
            HStack(spacing: FanousScale.spacingMd) {
                ChannelLink(channelID: linkedID, name: name, collections: collections, openVideo: openVideo) {
                    ChannelAvatar(url: video.channelAvatarURL ?? profile?.avatarUrl, name: name)
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    ChannelLink(channelID: linkedID, name: name, collections: collections, openVideo: openVideo) {
                        Text(name)
                            .fanousFont(.label)
                            .fontWeight(.semibold)
                            .foregroundStyle(Fanous.textPrimary)
                            .lineLimit(1)
                    }
                    .accessibilityIdentifier("watch-channel-link")
                    if let shown = subscribers ?? count ?? profile?.subscribersCount {
                        Text(DisplayFormat.subscribers(shown, l10n))
                            .fanousFont(.caption)
                            .foregroundStyle(Fanous.textSecondary)
                            .lineLimit(1)
                            .accessibilityIdentifier("watch-channel-subscribers")
                    }
                }
            }
        }

        /// Subscribe: the signed-in actions' own (`controls`), else the row's.
        @ViewBuilder private var trailing: some View {
            if let controls {
                if session.canSubscribe(to: channelID, ownerID: profile?.userId) {
                    controls.fixedSize()
                }
            } else if let channelID, let collections, let profile {
                ViewerChannelSubscribeButton(
                    id: channelID, profile: profile, service: collections, showsCount: false
                ) { count = $0 }
                .fixedSize()
            }
        }
    }

    extension WatchChannelRow where Controls == EmptyView {
        /// The row with its own Subscribe, where the page has no signed-in actions.
        init(video: Video, collections: (any ViewerCollectionsServing)?, openVideo: @escaping (String) -> Void) {
            self.video = video
            self.collections = collections
            self.openVideo = openVideo
            self.subscribers = nil
            self.controls = nil
        }
    }
#endif
