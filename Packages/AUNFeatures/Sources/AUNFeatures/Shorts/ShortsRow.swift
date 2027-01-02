import AUNCoreBridge
import AUNDesign
import SwiftUI

/// The row of tall Shorts on Home.
struct ShortsRow: View {
    @Environment(\.l10n) private var l10n
    @State private var width: CGFloat = 0
    let state: ShortsRowState
    var size: ShortCardSize = .device
    /// Set to move VoiceOver to the heading.
    var headingFocus: AccessibilityFocusState<Bool>.Binding?
    let open: (ShortsQueue) -> Void
    let seeAll: () -> Void

    #if os(tvOS)
        /// The page keeps its own edges there, and the plates take part of the gap.
        private var spacing: CGFloat { size.gap - 2 * ShortCardSize.plate }
        private let cardWidth = ShortCardSize.tv.width + 2 * ShortCardSize.plate
        private let edge: CGFloat = 0
        private let headingSpace: CGFloat = 20
        private let focusRoom: CGFloat = 24
    #else
        private var spacing: CGFloat { width > 0 ? size.gap(across: width - edge) : size.gap }
        private var cardWidth: CGFloat { size.width }
        private let edge: CGFloat = FanousScale.spacingLg
        private let headingSpace: CGFloat = FanousScale.spacingMd
        private let focusRoom: CGFloat = 4
    #endif

    var body: some View {
        if state != .hidden {
            VStack(alignment: .leading, spacing: headingSpace) {
                heading.padding(.horizontal, edge)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: spacing) {
                        if case .loaded(let videos) = state {
                            ForEach(videos) { video in
                                ShortCardButton(video: video) {
                                    if let queue = ShortsQueue(videos, openedID: video.id) { open(queue) }
                                }
                                .frame(width: cardWidth)
                            }
                        } else {
                            ForEach(0..<6, id: \.self) { _ in ShortCardPlaceholder(size: size).frame(width: cardWidth) }
                        }
                    }
                    .padding(.horizontal, edge)
                    .padding(.vertical, focusRoom)
                }
                #if os(tvOS)
                    .scrollClipDisabled()
                    .focusSection()
                #endif
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                width = $0
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(l10n("viewer.search.short"))
            .accessibilityIdentifier("rail-shorts")
        }
    }

    private var heading: some View {
        HStack {
            Text(l10n("viewer.search.short"))
                .foregroundStyle(Fanous.textPrimary)
                .fanousSizedText(size.heading, weight: .bold, relativeTo: .title3)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused(optional: headingFocus)
            Spacer()
            if case .loaded = state {
                Button(action: seeAll) {
                    Text(l10n("live.seeAll"))
                        #if !os(tvOS)
                            .fanousFont(.label)
                            .foregroundStyle(Fanous.link)
                            .contentShape(Rectangle().inset(by: -12))
                        #endif
                }
                #if os(tvOS)
                    .font(.callout.weight(.semibold))
                    .buttonStyle(FanousButtonStyle(.secondary))
                #else
                    .buttonStyle(.plain)
                #endif
                .accessibilityLabel(l10n("viewer.shorts.seeAll"))
                .accessibilityIdentifier("shorts-see-all")
            }
        }
        #if os(tvOS)
            // From any card up to "See all", which is far to the side.
            .focusSection()
        #endif
    }
}
