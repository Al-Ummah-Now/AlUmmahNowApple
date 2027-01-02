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
        var shorts: ShortsRowState = .hidden
        var openShort: (ShortsQueue) -> Void = { _ in }
        var seeAllShorts: () -> Void = {}
        /// Our own ad, after the Shorts.
        var ad: PageAdModel?
        var webBaseURL: URL = AppEnvironment.qa.webBaseURL
        /// Explore, at the end of Home on a phone, whose bar has no button for it.
        var openExplore: (() -> Void)?
        let open: (Video) -> Void
        @Environment(\.l10n) private var l10n
        /// The width of a row: how many of its cards are in one line.
        @State private var gridWidth: CGFloat?
        @AccessibilityFocusState private var contentFocused: Bool

        /// Where `-AUNScrollTo` can land: the hero and each rail.
        private var sections: [String] { ["home-hero"] + rails.map { "rail-\($0.id)" } }

        private var place: ShortsPlacement? {
            guard shorts != .hidden else { return nil }
            let columns = ShortsPlacement.columns(width: gridWidth ?? 0, card: cardWidth, spacing: FanousScale.spacingLg)
            return ShortsPlacement(rails: rails, columns: columns)
        }

        private var shortsRow: some View {
            VStack(spacing: 0) {
                ShortsRow(state: shorts, headingFocus: $contentFocused, open: openShort, seeAll: seeAllShorts)
                adPlace
            }
        }

        /// After the Shorts, or after the first row of videos where there are none.
        @ViewBuilder private var adPlace: some View {
            if let ad {
                AdPlace(
                    model: ad, layout: (gridWidth ?? 0) >= AdCard.wideFrom ? .wide : .compact, webBaseURL: webBaseURL,
                    gapAbove: FanousScale.spacingXl, sides: FanousScale.spacingLg
                ) { _contentFocused.takeAfterHide() }
            }
        }

        private func grid(_ videos: [Video], of rail: HomeRail) -> some View {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: cardWidth), spacing: FanousScale.spacingLg, alignment: .top)],
                alignment: .leading, spacing: FanousScale.spacingLg
            ) {
                ForEach(videos) { video in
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

        private func section(
            _ rail: HomeRail, _ videos: [Video], focus: AccessibilityFocusState<Bool>.Binding? = nil
        ) -> some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                RailHeader(rail: rail).accessibilityFocused(optional: focus)
                grid(videos, of: rail)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.width
                    } action: {
                        gridWidth = $0
                    }
            }
            .padding(.horizontal)
            .accessibilityIdentifier("rail-\(rail.id)")
        }

        /// One row of videos; the one the Shorts follow goes on under them.
        @ViewBuilder private func row(_ rail: HomeRail, _ place: ShortsPlacement?) -> some View {
            let videos = rails.cards(of: rail)
            if let place, place.railID == rail.id {
                VStack(alignment: .leading, spacing: FanousScale.spacingXl) {
                    section(rail, Array(videos.prefix(place.cards)))
                    shortsRow
                    if videos.count > place.cards {
                        grid(Array(videos.dropFirst(place.cards)), of: rail).padding(.horizontal)
                    }
                }
            } else if place == nil, shorts == .hidden, rail.id == rails.first(where: { !rails.cards(of: $0).isEmpty })?.id {
                VStack(spacing: 0) {
                    section(rail, videos, focus: $contentFocused)
                    adPlace
                }
            } else {
                section(rail, videos)
            }
        }

        var body: some View {
            let place = place
            ScrollViewReader { proxy in
                AdScrollArea {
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
                            // No row of videos: the Shorts are right after the featured one.
                            if place == nil, shorts != .hidden, !rails.isEmpty { shortsRow }
                            // Each rail as a grid of whole cards: one full-width column on a phone, as many as fit on iPad and
                            // Mac. No card is ever cut by the screen or window edge, in either reading direction.
                            ForEach(rails) { rail in
                                row(rail, place).id("rail-\(rail.id)")
                            }
                            if let openExplore {
                                Button(action: openExplore) { Label(l10n("viewer.explore.title"), systemImage: "safari") }
                                    .buttonStyle(FanousButtonStyle(.secondary))
                                    .frame(maxWidth: .infinity)
                                    .accessibilityIdentifier("home-explore")
                            }
                            ScrollTargetRoom(among: sections)
                        }
                        .padding(.vertical)
                        .clickCheckRow()
                    }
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
        @State private var shorts: ShortsRowModel
        @State private var ad: PageAdModel
        private let webBaseURL: URL
        @Environment(\.viewerSubscriptionSession) private var session
        @Binding private var hasLive: Bool
        private let openExplore: (() -> Void)?
        private let open: (ViewerDestination) -> Void

        public init(
            core: CoreBridge, hasLive: Binding<Bool> = .constant(false), openExplore: (() -> Void)? = nil,
            open: @escaping (ViewerDestination) -> Void
        ) {
            _model = State(initialValue: HomeViewModel(catalog: core.catalog))
            _live = State(initialValue: LiveListModel(live: core.live))
            _shorts = State(initialValue: ShortsRowModel(catalog: core.catalog))
            _ad = State(initialValue: PageAdModel(.home, service: core.ads))
            webBaseURL = core.environment.webBaseURL
            _hasLive = hasLive
            self.openExplore = openExplore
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
                                message: rails.isEmpty ? nil : l10n(ViewerBlockStore.shared.text("safety.blocked.homeEmpty"))
                            )
                            .padding(.top, 80)
                        }
                        .refreshable {
                            await refresh()
                        }
                    } else {
                        HomeRailsContent(
                            rails: visibleRails,
                            live: visibleLive,
                            openLive: { open(.live($0.id)) },
                            seeAllLive: { open(.liveList) },
                            shorts: shorts.shown(blockStore), openShort: { open(.short($0)) },
                            seeAllShorts: { open(.shortsList) }, ad: ad.isOffered ? ad : nil, webBaseURL: webBaseURL,
                            openExplore: openExplore, open: { open(ViewerDestination($0)) }
                        )
                        .refreshable {
                            await refresh()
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
            // Again after every sign-in and sign-out: an account's blocks are the server's to leave out.
            .task(id: session.generation) { await shorts.keepFresh(account: session.generation) }
            .pageAd(ad, adReadiness)
            .onChange(of: ViewerBlockStore.shared.entries) { _, _ in
                updateHasLive()
            }
        }

        /// The videos and the Shorts are there: the ad comes after them.
        private var adReadiness: PageAdModel.Readiness {
            guard case .loaded(let rails) = model.state, !rails.isEmpty else { return .noPage }
            return shorts.state == .loading ? .unknown : .allowed
        }

        private func refresh() async {
            async let row: Void = shorts.load()
            await model.load(language: l10n.language)
            await live.load()
            await row
        }

        private func updateHasLive() {
            hasLive = !ViewerBlockStore.shared.filterLiveStreams(live.onAir + live.coming).isEmpty
        }
    }
#endif
