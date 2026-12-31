import AUNCoreBridge
import AUNDesign
import SwiftUI

struct ViewerPosterGrid<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        #if os(tvOS)
            let minimum: CGFloat = 330
        #else
            let minimum: CGFloat = 220
        #endif
        let column = GridItem(.adaptive(minimum: minimum), spacing: 16, alignment: .top)
        LazyVGrid(columns: [column], alignment: .leading, spacing: 20) {
            content()
        }
        .padding(.vertical, 8)
    }
}

/// A video's card. A Short opens in the tall player, whatever the list.
struct ViewerPosterButton: View {
    @Environment(\.openViewerDestination) private var openDestination
    let video: Video
    var matchesLiveCards = false
    let action: () -> Void
    /// A list that knows which Shorts come next.
    var openShort: ((Video) -> Void)?

    var body: some View {
        Button {
            if video.isShort, let openShort {
                openShort(video)
            } else {
                openDestination(video) { _ in action() }
            }
        } label: {
            VideoCardContent(video: video, matchesLiveCards: matchesLiveCards).tvCardInset()
        }
        #if os(tvOS)
            .buttonStyle(.card)
        #else
            .buttonStyle(VideoCardButtonStyle())
        #endif
        .accessibilityIdentifier("video-card-\(video.id)")
    }
}

struct ViewerCollectionPoster: View {
    let title: String
    let thumbnail: URL?
    let icon: String
    var roundArtwork = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let thumbnail, !roundArtwork {
                ThumbnailImage(url: thumbnail)
            } else {
                Rectangle()
                    .fill(Fanous.surfaceRaised)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        if let thumbnail {
                            ThumbnailImage(url: thumbnail, corners: 0, aspectRatio: 1)
                                .frame(width: 76, height: 76)
                                .clipShape(Circle())
                        } else {
                            Image(systemName: icon).font(.largeTitle).foregroundStyle(Fanous.textSecondary)
                        }
                    }
                    .clipShape(FanousShape.rounded(12))
                    .accessibilityHidden(true)
            }
            Text(title).font(.headline).foregroundStyle(Fanous.textPrimary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tvCardInset()
    }
}

extension View {
    /// The Apple TV card style draws a plate around the label: keep the artwork and text off its edges, as on Home.
    func tvCardInset() -> some View {
        #if os(tvOS)
            padding(12)
        #else
            self
        #endif
    }
}
