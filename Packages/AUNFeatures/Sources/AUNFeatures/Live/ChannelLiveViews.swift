import AUNCoreBridge
import AUNDesign
import SwiftUI

extension EnvironmentValues {
    /// Reads a channel's live streams for its page. Each shell sets it, beside `openViewerDestination`.
    @Entry public var channelLive: (any LiveServicing)?
}

/// The channel is live now: at the top of its page, and opens the stream.
struct ChannelLiveCard: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let stream: LiveStream
    let open: () -> Void

    #if os(tvOS)
        private static let pictureWidth: CGFloat = 420
    #elseif os(macOS)
        private static let pictureWidth: CGFloat = 240
    #else
        private static let pictureWidth: CGFloat = 150
    #endif

    var body: some View {
        Button(action: open) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                        ThumbnailImage(url: stream.thumbnailURL)
                        words
                    }
                } else {
                    HStack(alignment: .center, spacing: FanousScale.spacingLg) {
                        ThumbnailImage(url: stream.thumbnailURL).frame(width: Self.pictureWidth)
                        words
                    }
                }
            }
            .padding(FanousScale.spacingMd)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            #if !os(tvOS)
                .fanousMaterial(.card) { .rounded($0.lg) }
            #endif
        }
        #if os(tvOS)
            .buttonStyle(.card)
        #else
            .buttonStyle(VideoCardButtonStyle())
        #endif
        .accessibilityHint(l10n("viewer.channel.live.open"))
        .accessibilityIdentifier("channel-live-now")
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 6) {
            LiveTags(kind: stream.kind, event: stream.eventType, isLive: true, nowLabel: "live.onAir")
            Text(stream.title)
                .liveFont(.title, tvRole: .tvHero).fontWeight(.semibold)
                .foregroundStyle(Fanous.part(\.cardVideoTitle))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .multilineTextAlignment(.leading)
            if let watching = stream.watching(l10n) {
                Text(watching).liveFont(.caption).foregroundStyle(Fanous.part(\.cardVideoMeta))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The Live tab of a channel's page: on air first, then coming, then past streams.
struct ChannelLiveTab: View {
    @Environment(\.l10n) private var l10n
    let onAir: [LiveStream]
    let upcoming: [LiveStream]
    let past: [LiveStream]
    var isLoadingMore = false
    let loadMore: (() -> Void)?
    let open: (LiveStream) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXl) {
            section("live.onAir", onAir)
            section("live.coming", upcoming)
            section("live.past", past)
            if isLoadingMore {
                ProgressView()
            } else if let loadMore {
                Button(l10n("playlistSuggest.loadMore"), action: loadMore)
                    .accessibilityIdentifier("channel-live-more")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("channel-live-tab")
    }

    @ViewBuilder private func section(_ title: String, _ streams: [LiveStream]) -> some View {
        if !streams.isEmpty {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                Text(l10n(title)).liveFont(.title, tvRole: .tvHero).fontWeight(.bold).foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                LiveStreamGrid(streams: streams, open: open)
            }
        }
    }
}

/// A channel's streams on its own page, as cards.
struct LiveStreamGrid: View {
    let streams: [LiveStream]
    let open: (LiveStream) -> Void

    var body: some View {
        if !streams.isEmpty {
            ViewerPosterGrid {
                ForEach(streams) { stream in
                    LiveStreamButton(stream: stream) { open(stream) }
                }
            }
        }
    }
}

/// A stream's card as a button.
struct LiveStreamButton: View {
    let stream: LiveStream
    /// Off where every stream is the page's own channel's.
    var showsChannel = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            LiveCardContent(stream: stream, showsChannel: showsChannel).tvCardInset()
        }
        #if os(tvOS)
            .buttonStyle(.card)
        #else
            .buttonStyle(VideoCardButtonStyle())
        #endif
        .accessibilityIdentifier("live-card-\(stream.id)")
    }
}

extension LiveStream {
    /// "Watching now: 12", nothing while nobody is counted.
    func watching(_ l10n: L10n) -> String? {
        guard let viewers, viewers > 0 else { return nil }
        return l10n("live.watching", DisplayFormat.number(viewers, l10n.language))
    }
}
