#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// "Up next": other videos as cards, as many columns as fit, each opening its own watch page.
    struct UpNextSection: View {
        @Environment(\.l10n) private var l10n
        let videos: [Video]
        let open: (Video) -> Void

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
                        Button {
                            open(video)
                        } label: {
                            VideoCardContent(video: video)
                        }
                        .buttonStyle(VideoCardButtonStyle())
                        .accessibilityIdentifier("up-next-\(video.id)")
                    }
                }
            }
            .accessibilityIdentifier("watch-up-next")
        }
    }
#endif
