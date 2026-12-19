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
        let openVideo: (String) -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                Text(l10n("watch.upNext")).fanousFont(.title).fontWeight(.bold).foregroundStyle(Fanous.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 220), spacing: FanousScale.spacingLg, alignment: .top)],
                    alignment: .leading, spacing: FanousScale.spacingLg
                ) {
                    ForEach(videos) { video in
                        VStack(alignment: .leading, spacing: 3) {
                            Button {
                                openVideo(video.id)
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

    /// A card's meta line, the channel's name (a link to its page) then the views, as the card shows it elsewhere.
    private struct UpNextMeta: View {
        @Environment(\.l10n) private var l10n
        let video: Video
        let collections: (any ViewerCollectionsServing)?
        let openVideo: (String) -> Void

        var body: some View {
            let channel = ChannelLabel.name(video, l10n.language)
            let views = DisplayFormat.viewerViews(video.views, l10n)
            HStack(spacing: 0) {
                if !channel.isEmpty {
                    ChannelLink(channelID: video.channelID, name: channel, collections: collections, openVideo: openVideo) {
                        Text(DisplayFormat.meta([channel], l10n.language)).lineLimit(1)
                    }
                    .layoutPriority(-1)
                    // Not "up-next-…": the review frames read those as cards.
                    .accessibilityIdentifier("card-channel-\(video.id)")
                    // The separator's space is padding: a trailing space of its own was dropped in right-to-left rows
                    // («الأمة الآن،مليونا مشاهدة»).
                    Text(DisplayFormat.separator(l10n.language).trimmingCharacters(in: .whitespaces))
                        .fixedSize()
                        .padding(.leading, l10n.language == .ar ? 0 : 4)
                        .padding(.trailing, 4)
                }
                Text(DisplayFormat.meta([views], l10n.language)).lineLimit(1).fixedSize()
                Spacer(minLength: 0)
            }
            .fanousFont(.caption)
            .foregroundStyle(Fanous.part(\.cardVideoMeta))
        }
    }
#endif
