import AUNCoreBridge
import AUNDesign
import SwiftUI

/// The sizes of the tall cards on each device (design 2026-12-31).
struct ShortCardSize: Equatable {
    /// The picture's height; its width is 9/16 of it.
    let height: CGFloat
    /// Between two pictures.
    let gap: CGFloat
    let heading: CGFloat
    let title: CGFloat

    var width: CGFloat { (height * 9 / 16).rounded() }
    /// The line of views, two points smaller than the title.
    var views: CGFloat { title - 2 }

    static let phone = Self(height: 268, gap: 12, heading: 19, title: 13)
    static let pad = Self(height: 290, gap: 11, heading: 20, title: 14)
    static let mac = Self(height: 262, gap: 14, heading: 17, title: 13)
    static let tv = Self(height: 588, gap: 40, heading: 40, title: 30)

    /// Room around a card's label on Apple TV, where the card style draws a plate behind it.
    static let plate: CGFloat = 12

    @MainActor static var device: Self {
        #if os(tvOS)
            tv
        #elseif os(macOS)
            mac
        #else
            UIDevice.current.userInterfaceIdiom == .pad ? pad : phone
        #endif
    }

    /// The gap at which the row ends inside a card, so it is seen to go on: closer where only whole cards would show.
    func gap(across width: CGFloat) -> CGFloat {
        let peek: CGFloat = 24
        let whole = ((width + gap) / (self.width + gap)).rounded(.down)
        let left = width - whole * (self.width + gap)
        guard whole >= 2, left < peek else { return gap }
        return max(2, (width - peek) / whole - self.width)
    }
}

/// The whole picture of a Short in a 9:16 frame: one of another shape stands on a soft copy of itself, never cut.
struct ShortPicture: View {
    @Environment(\.fanous) private var theme
    let url: URL?

    var body: some View {
        let shape = FanousShape.rounded(theme.radius.lg)
        Color.clear
            .aspectRatio(9 / 16, contentMode: .fit)
            .background(Fanous.surfaceRaised)
            .overlay { FanousMotif(.loader).frame(width: 40, height: 40).opacity(0.35) }
            .overlay {
                if let local = LocalImage.load(url) {
                    whole(local)
                } else if let url {
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase { whole(image) }
                    }
                }
            }
            .clipShape(shape)
            .overlay { shape.stroke(Color(theme.colors.divider).opacity(0.6), lineWidth: 1) }
            // The soft copy is wider than the card, and clipping only cuts what is drawn: it took clicks beside the card.
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func whole(_ image: Image) -> some View {
        ZStack {
            Color.clear.overlay { image.resizable().scaledToFill().blur(radius: 24, opaque: true).opacity(0.7) }.clipped()
            image.resizable().scaledToFit()
        }
    }
}

/// A Short as a tall card: the picture, up to two lines of title, and the views once there are any. Every card of a row is
/// the same height.
struct ShortCard: View {
    @Environment(\.l10n) private var l10n
    let video: Video
    var size: ShortCardSize = .device

    private var views: String { video.views > 0 ? DisplayFormat.viewerViews(video.views, l10n) : "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ShortPicture(url: video.thumbnailURL)
            VStack(alignment: .leading, spacing: 2) {
                Text(video.displayTitle(l10n.language))
                    .foregroundStyle(Fanous.part(\.cardVideoTitle))
                    .fanousSizedText(size.title, weight: .semibold, relativeTo: .subheadline, lines: 2)
                Text(views)
                    .foregroundStyle(Fanous.part(\.cardVideoMeta))
                    .fanousSizedText(size.views, relativeTo: .caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .contentShape(.accessibility, Rectangle())
    }

    private var spoken: String {
        let credits = video.credits(l10n.language).map(\.name)
        let channels = credits.isEmpty ? [video.displayChannelName(l10n.language) ?? ""] : credits
        return ([video.displayTitle(l10n.language), views] + channels).filter { !$0.isEmpty }
            .joined(separator: l10n.language == .ar ? "، " : ", ")
    }
}

struct ShortCardButton: View {
    let video: Video
    let action: () -> Void

    var body: some View {
        Button(action: action) { ShortCard(video: video).tvCardInset() }
            #if os(tvOS)
                .buttonStyle(.card)
            #else
                .buttonStyle(VideoCardButtonStyle())
            #endif
            .accessibilityIdentifier("short-card-\(video.id)")
    }
}

/// A card's place while its Short loads, the same size.
struct ShortCardPlaceholder: View {
    var size: ShortCardSize = .device

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SkeletonBlock(radius: \.lg).aspectRatio(9 / 16, contentMode: .fit)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: " ").fanousSizedText(size.title, weight: .semibold, relativeTo: .subheadline, lines: 2)
                Text(verbatim: " ").fanousSizedText(size.views, relativeTo: .caption)
            }
            .overlay(alignment: .topLeading) { SkeletonBlock(radius: \.sm).frame(width: size.width * 0.7, height: size.title) }
        }
        .tvCardInset()
        .accessibilityHidden(true)
    }
}
