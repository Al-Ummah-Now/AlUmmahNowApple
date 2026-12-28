import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Subscriptions: the viewer's channels, then their videos. Each is read on its own.
struct SubscriptionFeedView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var widthClass
    #endif
    @State private var row: SubscribedChannelsRowModel
    @State private var feed: SubscriptionFeedModel
    private let changes = SubscriptionChanges.shared
    private let catalog: (any ViewerCollectionsServing)?
    private let open: (String) -> Void

    init(
        service: any SubscriptionFeedServing, catalog: (any ViewerCollectionsServing)?, open: @escaping (String) -> Void
    ) {
        _row = State(initialValue: SubscribedChannelsRowModel(service: service))
        _feed = State(initialValue: SubscriptionFeedModel(service: service))
        self.catalog = catalog
        self.open = open
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                #if os(tvOS)
                    TVPageTitle(l10n("viewer.more.subscriptions")).padding(.horizontal, inset)
                #endif
                SubscribedChannelsRow(model: row, inset: inset) { channel in
                    SubscribedChannelPage(channel: channel, open: open)
                } allPage: {
                    AllSubscriptionsView(open: open)
                }
                videos
            }
            .padding(.top, FanousScale.spacingSm)
        }
        .fanousPage()
        .barTitle(l10n("viewer.more.subscriptions"))
        #if os(iOS) || os(macOS)
            .fanousHeaderBar()
        #endif
        .refreshable {
            async let channels: Void = row.load()
            async let videos: Void = feed.load()
            _ = await (channels, videos)
        }
        .task { await row.load() }
        .task { await feed.open() }
        .task(id: changes.log.count) {
            if await row.followChanges() { await feed.load() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await row.refreshIfStale() } }
        }
    }

    @ViewBuilder private var videos: some View {
        let shown = feed.videos
        if !shown.isEmpty {
            ViewerPosterGrid {
                ForEach(shown) { video in
                    ViewerPosterButton(video: video) { open(video.id) }
                }
            }
            .padding(.horizontal, inset)
        }
        Group {
            if feed.failed {
                if shown.isEmpty {
                    ErrorStateView { Task { await feed.load() } }
                } else {
                    Button(l10n("common.retry")) { Task { await feed.loadMore() } }
                        .buttonStyle(FanousButtonStyle(.secondary, size: .tenFoot))
                }
            } else if feed.isLoading {
                if shown.isEmpty || feed.hasMore { ProgressView().padding(.vertical, FanousScale.spacingXl) }
            } else if feed.hasMore {
                Button(l10n("viewer.search.more")) { Task { await feed.loadMore() } }
                    .buttonStyle(FanousButtonStyle(.secondary, size: .tenFoot))
            } else if feed.isEmpty {
                if let empty = SubscriptionFeedEmpty.of(row) {
                    EmptyStateView(
                        title: l10n(empty.key), message: empty == .notSubscribed ? l10n("viewer.library.subscriptionsEmpty") : nil
                    )
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("subscriptions-feed-\(empty.rawValue)")
                } else {
                    ProgressView().padding(.vertical, FanousScale.spacingXl)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, FanousScale.spacingXl)
    }

    private var inset: CGFloat {
        #if os(iOS)
            if widthClass == .compact { return 24 }
        #endif
        return 16
    }
}

/// A subscribed channel's page.
struct SubscribedChannelPage: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.viewerSubscriptions) private var services
    let channel: SubscribedChannel
    let open: (String) -> Void

    var body: some View {
        if let catalog = services.catalog {
            ViewerCollectionView(
                id: channel.id, title: channel.displayName(l10n.language), playlist: false, service: catalog, openVideo: open)
        }
    }
}
