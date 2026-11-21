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
            VStack(alignment: .leading, spacing: 0) {
                Button(action: open) {
                    Color.clear.aspectRatio(16 / 9, contentMode: .fit)
                        .background(Fanous.surfaceRaised)
                        .overlay { FanousMotif(.loader).frame(width: 56, height: 56).opacity(0.35) }
                        .overlay {
                            if let url = video.thumbnailURL {
                                AsyncImage(url: url) { phase in
                                    if case .success(let image) = phase { image.resizable().scaledToFill() }
                                }
                            }
                        }
                        .overlay {
                            LinearGradient(
                                stops: [
                                    .init(color: Color(theme.colors.surfaceRaised).opacity(0.8), location: 0),
                                    .init(color: .clear, location: 0.4),
                                ], startPoint: .bottom, endPoint: .top)
                        }
                        .clipped()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(video.displayTitle(l10n.language))
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    Text(l10n("home.featured")).fanousFont(.caption).fontWeight(.semibold).foregroundStyle(Fanous.link)
                    Text(video.displayTitle(l10n.language))
                        .fanousFont(.headline)
                        .foregroundStyle(Fanous.textPrimary)
                        .lineLimit(3)
                        .accessibilityAddTraits(.isHeader)
                    if let channel = video.displayChannelName(l10n.language) {
                        Text(channel).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                    }
                    Button(action: open) { Label(l10n("home.watchNow"), systemImage: "play.fill") }
                        .buttonStyle(FanousButtonStyle(.primary))
                        .padding(.top, FanousScale.spacingSm)
                        .accessibilityIdentifier("hero-watch")
                }
                .padding(FanousScale.spacingLg)
            }
            .clipShape(FanousShape.rounded(theme.radius.xl - 1))
            .padding(1)
            .fanousMaterial(.hero, shape)
            .accessibilityIdentifier("home-hero")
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

        var body: some View {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: FanousScale.spacingXl) {
                    if let featured = rails.first?.videos.first {
                        HomeHero(video: featured) { open(featured) }.padding(.horizontal)
                    }
                    if !live.isEmpty {
                        LiveRail(streams: live, cardWidth: cardWidth, open: openLive, seeAll: seeAllLive)
                    }
                    ForEach(rails) { rail in
                        VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                            RailHeader(kind: rail.kind).padding(.horizontal)
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: FanousScale.spacingLg) {
                                    ForEach(rail.videos) { video in
                                        Button {
                                            open(video)
                                        } label: {
                                            VideoCardContent(video: video).frame(width: cardWidth)
                                        }
                                        .buttonStyle(VideoCardButtonStyle())
                                        .accessibilityIdentifier("video-card-\(rail.kind.rawValue)-\(video.id)")
                                    }
                                }
                                .padding(.horizontal)
                                .padding(.vertical, 4)
                            }
                        }
                        .accessibilityIdentifier("rail-\(rail.kind.rawValue)")
                    }
                }
                .padding(.vertical)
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
                    ErrorStateView { Task { await model.load() } }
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
                            await model.load()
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
                            await model.load()
                            await live.load()
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .fanousPage()
            .task { await model.load() }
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
