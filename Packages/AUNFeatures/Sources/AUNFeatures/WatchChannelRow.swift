#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// The channel of a video in the viewer's language: the video's own name in that language, else the channel
    /// profile's, else the default name (the web's `channelLabel`). An English default never shows over an Arabic name.
    enum ChannelLabel {
        static func name(_ video: Video, profile: ViewerChannelProfile? = nil, _ language: AppLanguage) -> String {
            if let own = video.channelNameLocalized?.text(for: language) { return own }
            if let own = profile?.nameLocalized?.text(for: language) { return own }
            let fallback = video.displayChannelName(language)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let fallback, !fallback.isEmpty { return fallback }
            return profile?.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }

        /// The first character of the name, for a channel without a logo; "?" when it has no name.
        static func initial(_ name: String) -> String {
            name.first.map { String($0).uppercased() } ?? "?"
        }
    }

    /// The channel's logo in a circle, or its initial when it has none (never a stock silhouette).
    struct ChannelAvatar: View {
        let url: URL?
        let name: String
        var size: CGFloat = 40

        var body: some View {
            Group {
                if let url {
                    ThumbnailImage(url: url, corners: 0, aspectRatio: 1)
                } else {
                    Text(ChannelLabel.initial(name))
                        .font(.system(size: size * 0.45, weight: .semibold))
                        .foregroundStyle(Fanous.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Fanous.surfaceRaised)
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
        }
    }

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
        @State private var profile: ViewerChannelProfile?
        @State private var count: Int?
        let video: Video
        let collections: (any ViewerCollectionsServing)?
        let openVideo: (String) -> Void
        /// The subscriber count the controls know, which follows the viewer's own Subscribe.
        var subscribers: Int?
        /// Replaces the row's Subscribe when given.
        let controls: Controls?

        init(
            video: Video, collections: (any ViewerCollectionsServing)?, openVideo: @escaping (String) -> Void,
            subscribers: Int?, @ViewBuilder controls: () -> Controls
        ) {
            self.video = video
            self.collections = collections
            self.openVideo = openVideo
            self.subscribers = subscribers
            self.controls = controls()
        }

        private var channelID: String? {
            let trimmed = video.channelID?.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed?.isEmpty == false ? trimmed : nil
        }

        var body: some View {
            let name = ChannelLabel.name(video, profile: profile, l10n.language)
            // One line where the name, the count and Subscribe (with its bell) fit; else Subscribe under the name. In the
            // Mac watch window's side column the name and the count were cut to «Al Um…» and «18.6K s…».
            ViewThatFits(in: .horizontal) {
                HStack(spacing: FanousScale.spacingMd) {
                    identity(name).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: FanousScale.spacingSm)
                    trailing
                }
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    identity(name)
                    trailing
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

        /// The logo, and the name over the subscriber count: each opens the channel's page.
        private func identity(_ name: String) -> some View {
            HStack(spacing: FanousScale.spacingMd) {
                ChannelLink(channelID: channelID, name: name, collections: collections, openVideo: openVideo) {
                    ChannelAvatar(url: video.channelAvatarURL ?? profile?.avatarUrl, name: name)
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    ChannelLink(channelID: channelID, name: name, collections: collections, openVideo: openVideo) {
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
