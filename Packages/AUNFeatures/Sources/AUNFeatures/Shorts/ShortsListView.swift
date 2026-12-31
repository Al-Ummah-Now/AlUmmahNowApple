import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Every Short, newest first, as tall cards: two in a row on a phone, as many as fit elsewhere. More come while scrolling.
struct ShortsListView: View {
    @Environment(\.l10n) private var l10n
    @State private var feed: ShortsFeedModel

    init(service: any ShortsServing) {
        _feed = State(initialValue: ShortsFeedModel(service: service))
    }

    var body: some View {
        let videos = feed.visible
        ScrollView {
            VStack(alignment: .leading, spacing: FanousScale.spacingXl) {
                #if os(tvOS)
                    TVPageTitle(l10n("viewer.search.short"))
                #endif
                ShortsGrid(videos: videos, placeholders: videos.isEmpty && !feed.failed && feed.hasMore && !feed.isPaused ? 6 : 0)
                if feed.failed {
                    ErrorStateView { Task { await feed.loadMore() } }
                } else if videos.isEmpty, !feed.hasMore {
                    EmptyStateView(title: l10n("viewer.search.empty"), message: nil)
                } else if feed.isPaused {
                    Button(l10n("playlistSuggest.loadMore")) { Task { await feed.loadOn() } }
                        .buttonStyle(FanousButtonStyle(.secondary))
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("shorts-load-more")
                }
            }
            .padding()
            // In a lazy stack the last line exists only once it is reached.
            LazyVStack {
                if feed.hasMore, !feed.failed, !feed.isPaused {
                    ProgressView().opacity(videos.isEmpty ? 0 : 1).padding(.bottom)
                        .task(id: feed.pages) { await feed.loadMore() }
                }
            }
        }
        // The first page without waiting for the last line: on Apple TV nothing takes the remote there before it is read.
        .task { if feed.videos.isEmpty { await feed.loadMore() } }
        #if !os(tvOS)
            .refreshable { await feed.reload() }
        #endif
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fanousPage()
        .barTitle(l10n("viewer.search.short"))
        #if os(iOS) || os(macOS)
            .fanousHeaderBar()
        #endif
        .accessibilityIdentifier("shorts-list")
    }
}

/// Tall cards in lines: two in a line on a phone, as many as fit elsewhere. A card opens the player in this list.
struct ShortsGrid: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openViewerDestination) private var openDestination
    let videos: [Video]
    var source = ShortsQueue.Source.newest
    var placeholders = 0

    private var columns: [GridItem] {
        let size = ShortCardSize.device
        #if os(tvOS)
            // Five in a line: four grow so tall that the focused card is cut at the top of the screen.
            let column = GridItem(.flexible(), spacing: size.gap - 2 * ShortCardSize.plate, alignment: .top)
            return Array(repeating: column, count: 5)
        #else
            if sizeClass == .compact {
                return Array(repeating: GridItem(.flexible(), spacing: size.gap, alignment: .top), count: 2)
            }
            return [GridItem(.adaptive(minimum: size.width), spacing: size.gap, alignment: .top)]
        #endif
    }

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: FanousScale.spacingXl) {
            ForEach(videos) { video in
                ShortCardButton(video: video) {
                    if let queue = ShortsQueue(videos, openedID: video.id, source: source) { openDestination?(.short(queue)) }
                }
            }
            ForEach(0..<placeholders, id: \.self) { _ in ShortCardPlaceholder() }
        }
    }
}
