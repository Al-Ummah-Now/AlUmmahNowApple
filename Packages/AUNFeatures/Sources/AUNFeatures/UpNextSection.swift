#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// "Up next": other videos as cards, as many columns as fit, each opening its own watch page. A card's channel name
    /// opens the channel's page.
    struct UpNextSection: View {
        @Environment(\.l10n) private var l10n
        let videos: [Video]
        var collections: (any ViewerCollectionsServing)?
        @Environment(\.openViewerDestination) private var openDestination
        let openVideo: (String) -> Void
        /// Set to move VoiceOver to the heading.
        var headingFocus: AccessibilityFocusState<Bool>.Binding?

        var body: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                Text(l10n("watch.upNext")).fanousFont(.title).fontWeight(.bold).foregroundStyle(Fanous.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused(optional: headingFocus)
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 220), spacing: FanousScale.spacingLg, alignment: .top)],
                    alignment: .leading, spacing: FanousScale.spacingLg
                ) {
                    ForEach(videos) { video in
                        VStack(alignment: .leading, spacing: 3) {
                            Button {
                                openDestination(video, video: openVideo)
                            } label: {
                                VideoCardContent(video: video, showsMeta: false)
                            }
                            .buttonStyle(VideoCardButtonStyle())
                            .accessibilityIdentifier("up-next-\(video.id)")
                            UpNextMeta(video: video, collections: collections, openVideo: openVideo)
                                .padding(.horizontal, 2)
                        }
                    }
                }
            }
            .accessibilityIdentifier("watch-up-next")
        }
    }

    /// A card's meta lines, the channel's name (a link to its page) then the views and date, as the card shows them
    /// elsewhere.
    private struct UpNextMeta: View {
        @Environment(\.l10n) private var l10n
        let video: Video
        let collections: (any ViewerCollectionsServing)?
        @Environment(\.openViewerDestination) private var openDestination
        let openVideo: (String) -> Void

        var body: some View {
            let channel = ChannelLabel.name(video, l10n.language)
            VStack(alignment: .leading, spacing: 0) {
                let credits = video.credits(l10n.language)
                if !credits.isEmpty {
                    CardCredit(channels: credits)
                } else if !channel.isEmpty {
                    ChannelLink(channelID: video.channelID, name: channel, collections: collections, openVideo: openVideo) {
                        Text(DisplayFormat.meta([channel], l10n.language)).lineLimit(1)
                    }
                    // Not "up-next-…": the review frames read those as cards.
                    .accessibilityIdentifier("card-channel-\(video.id)")
                }
                VideoStatsText(video: video).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fanousFont(.caption)
            .foregroundStyle(Fanous.part(\.cardVideoMeta))
        }
    }
#endif
