import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Every Short, newest first, as tall cards: two in a row on a phone, as many as fit elsewhere. More come while scrolling.
struct ShortsListView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var feed: ShortsFeedModel
    let open: (ViewerDestination) -> Void

    init(service: any ShortsServing, open: @escaping (ViewerDestination) -> Void) {
        _feed = State(initialValue: ShortsFeedModel(service: service))
        self.open = open
    }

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
        let videos = feed.visible
        ScrollView {
            VStack(alignment: .leading, spacing: FanousScale.spacingXl) {
                #if os(tvOS)
                    TVPageTitle(l10n("viewer.search.short"))
                #endif
                LazyVGrid(columns: columns, alignment: .leading, spacing: FanousScale.spacingXl) {
                    ForEach(videos) { video in
                        ShortCardButton(video: video) {
                            if let queue = ShortsQueue(videos, openedID: video.id) { open(.short(queue)) }
                        }
                    }
                    if videos.isEmpty, !feed.failed, feed.hasMore {
                        ForEach(0..<6, id: \.self) { _ in ShortCardPlaceholder() }
                    }
                }
                if feed.failed {
                    ErrorStateView { Task { await feed.loadMore() } }
                } else if videos.isEmpty, !feed.hasMore {
                    EmptyStateView(title: l10n("viewer.search.empty"), message: nil)
                }
            }
            .padding()
            // In a lazy stack the last line exists only once it is reached.
            LazyVStack {
                if feed.hasMore, !feed.failed {
                    ProgressView().opacity(videos.isEmpty ? 0 : 1).padding(.bottom)
                        .task(id: feed.videos.count) { await feed.loadMore() }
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
