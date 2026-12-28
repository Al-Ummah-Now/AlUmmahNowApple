#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// The featured video at the top of home: the web's `.home-hero`, a hero card with a gilded border.
    struct HomeHero: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.fanous) private var theme
        let video: Video
        let open: () -> Void

        var body: some View {
            let shape = FanousShape.rounded(theme.radius.xl)
            // The art beside the text where there is room (iPad landscape, Mac), above it on a phone. The art keeps its
            // own colours to its edge: no fade into the page, which in light themes washed it out to a white band.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 0) {
                    art.frame(minWidth: 440, maxWidth: 720)
                    details.frame(minWidth: 280, maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 0) {
                    art
                    details
                }
            }
            .clipShape(FanousShape.rounded(theme.radius.xl - 1))
            .padding(1)
            .fanousMaterial(.hero, shape)
            .accessibilityIdentifier("home-hero")
        }

        private var art: some View {
            Button(action: open) {
                ThumbnailImage(url: video.thumbnailURL, corners: 0)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(video.displayTitle(l10n.language))
        }

        private var details: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                // Fixed line boxes: the hero is the same height in English and Arabic, so the rails under it start at
                // the same place in both.
                Text(l10n("home.featured")).fanousFont(.caption).fontWeight(.semibold).foregroundStyle(Fanous.link)
                    .fanousLineBox(.caption)
                Text(video.displayTitle(l10n.language))
                    .fanousFont(.headline)
                    .foregroundStyle(Fanous.textPrimary)
                    .fanousLineBox(.headline, lines: 2)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 0) {
                    let credits = video.credits(l10n.language)
                    if !credits.isEmpty {
                        CardCredit(channels: credits).fanousFont(.body).fanousLineBox(.body)
                    } else if let channel = video.displayChannelName(l10n.language), !channel.isEmpty {
                        Text(DisplayFormat.meta([channel], l10n.language)).fanousFont(.body).fanousLineBox(.body)
                    }
                    if let stats = DisplayFormat.viewerStats(video, l10n) {
                        Text(stats).fanousFont(.body).fanousLineBox(.body)
                    }
                }
                .foregroundStyle(Fanous.textSecondary)
                Button(action: open) { Label(l10n("home.watchNow"), systemImage: "play.fill") }
                    .buttonStyle(FanousButtonStyle(.primary))
                    .padding(.top, FanousScale.spacingSm)
                    .accessibilityIdentifier("hero-watch")
            }
            .padding(FanousScale.spacingLg)
        }
    }

    /// Pure rail list; separate from loading so it can be snapshot-tested.
    struct HomeRailsContent: View {
        let rails: [HomeRail]
        var live: [LiveStream] = []
        var cardWidth: CGFloat = 260
        var openLive: (LiveStream) -> Void = { _ in }
        var seeAllLive: (() -> Void)?
        let open: (Video) -> Void

        /// Where `-AUNScrollTo` can land: the hero and each rail.
        private var sections: [String] { ["home-hero"] + rails.map { "rail-\($0.id)" } }

        var body: some View {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: FanousScale.spacingXl) {
                        if let featured = rails.first?.videos.first {
                            HomeHero(video: featured) { open(featured) }.padding(.horizontal)
                                // The top of home, for a review frame that starts a set distance down it
                                // (`-AUNScrollTo home-hero+<points>`). Always built, so the lazy stack knows the id.
                                .scrollSection("home-hero")
                        }
                        if !live.isEmpty {
                            LiveRail(streams: live, cardWidth: cardWidth, open: openLive, seeAll: seeAllLive)
                        }
                        // Each rail as a grid of whole cards: one full-width column on a phone, as many as fit on iPad and
                        // Mac. No card is ever cut by the screen or window edge, in either reading direction.
                        ForEach(rails) { rail in
                            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                                RailHeader(rail: rail)
                                LazyVGrid(
                                    columns: [
                                        GridItem(.adaptive(minimum: cardWidth), spacing: FanousScale.spacingLg, alignment: .top)
                                    ],
                                    alignment: .leading, spacing: FanousScale.spacingLg
                                ) {
                                    ForEach(rails.cards(of: rail)) { video in
                                        Button {
                                            open(video)
                                        } label: {
                                            VideoCardContent(video: video)
                                        }
                                        .buttonStyle(VideoCardButtonStyle())
                                        .accessibilityIdentifier("video-card-\(rail.id)-\(video.id)")
                                    }
                                }
                            }
                            .padding(.horizontal)
                            .id("rail-\(rail.id)")
                            .accessibilityIdentifier("rail-\(rail.id)")
                        }
                        ScrollTargetRoom(among: sections)
                    }
                    .padding(.vertical)
                    .clickCheckRow()
                }
                .scrollsToRequestedSection(proxy, among: sections, ready: !rails.isEmpty)
            }
            .fanousPage()
        }
    }

    /// Skeleton of the hero and one rail, while home loads.
    struct HomeSkeleton: View {
        var body: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingXl) {
                SkeletonBlock(radius: \.xl).aspectRatio(16 / 12, contentMode: .fit)
                SkeletonBlock(radius: \.sm).frame(width: 140, height: 20)
                HStack(spacing: FanousScale.spacingLg) {
                    ForEach(0..<2, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 8) {
                            SkeletonBlock(radius: \.lg).aspectRatio(16 / 9, contentMode: .fit)
                            SkeletonBlock(radius: \.sm).frame(height: 14)
                            SkeletonBlock(radius: \.sm).frame(width: 90, height: 12)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding()
            .accessibilityElement()
            .accessibilityIdentifier("home-loading")
        }
    }

    public struct HomeView: View {
        @Environment(\.l10n) private var l10n
        @State private var model: HomeViewModel
        @State private var live: LiveListModel
        @Binding private var hasLive: Bool
        private let open: (ViewerDestination) -> Void

        public init(core: CoreBridge, hasLive: Binding<Bool> = .constant(false), open: @escaping (ViewerDestination) -> Void) {
            _model = State(initialValue: HomeViewModel(catalog: core.catalog))
            _live = State(initialValue: LiveListModel(live: core.live))
            _hasLive = hasLive
            self.open = open
        }

        public var body: some View {
            Group {
                switch model.state {
                case .loading:
                    HomeSkeleton().accessibilityLabel(l10n("common.loading"))
                case .failed:
                    ErrorStateView { Task { await model.load(language: l10n.language) } }
                case .loaded(let rails):
                    let blockStore = ViewerBlockStore.shared
                    let visibleRails = blockStore.filterRails(rails)
                    let visibleLive = blockStore.filterLiveStreams(live.onAir + live.coming)
                    if visibleRails.isEmpty && visibleLive.isEmpty {
                        ScrollView {
                            EmptyStateView(
                                title: l10n("home.empty"),
                                message: rails.isEmpty ? nil : l10n("safety.blocked.homeEmpty")
                            )
                            .padding(.top, 80)
                        }
                        .refreshable {
                            await model.load(language: l10n.language)
                            await live.load()
                        }
                    } else {
                        HomeRailsContent(
                            rails: visibleRails,
                            live: visibleLive,
                            openLive: { open(.live($0.id)) },
                            seeAllLive: { open(.liveList) }, open: { open(.video($0.id)) }
                        )
                        .refreshable {
                            await model.load(language: l10n.language)
                            await live.load()
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .fanousPage()
            .task(id: l10n.language) { await model.load(language: l10n.language) }
            .task {
                await live.load()
                updateHasLive()
            }
            .onChange(of: ViewerBlockStore.shared.entries) { _, _ in
                updateHasLive()
            }
        }

        private func updateHasLive() {
            hasLive = !ViewerBlockStore.shared.filterLiveStreams(live.onAir + live.coming).isEmpty
        }
    }
#endif
