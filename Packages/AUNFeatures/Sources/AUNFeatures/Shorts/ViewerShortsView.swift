import AUNCoreBridge
import AUNDesign
import AUNPlayer
import SwiftUI

/// The tall player: one Short at a time, going on through the list it was opened from. On a phone the video fills the page
/// above the bar with everything over it; elsewhere it stands in the middle with its buttons beside it.
struct ViewerShortsView: View {
    @Environment(\.l10n) var l10n
    @Environment(\.viewerSubscriptionSession) private var session
    @Environment(ViewerActions.self) private var actions: ViewerActions?
    #if os(iOS) || os(macOS)
        @Environment(ShortSheets.self) private var sheets: ShortSheets?
    #endif
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var sizeClass
        @Environment(\.verticalSizeClass) private var heightClass
        @Environment(\.hasPhoneBar) private var hasPhoneBar
        @Environment(\.isPresented) private var isPresented
        @Environment(\.dismiss) private var dismiss
        @State private var window = PictureWindow()
    #endif
    @State private var likedIDs: Set<String> = []
    @State private var reactionCounts: [String: Int] = [:]
    @State private var reactionReady = false
    @State private var stage: ShortsStage
    /// This player, where another one goes on with the same stage.
    @State private var id = UUID()
    @State private var profile: ViewerChannelProfile?
    /// A Short read again; it ends with the Short's time on screen.
    @State private var retrying: Task<Void, Never>?
    /// A sheet of the Short is open: moving on would close it, with the comment being written there.
    @State private var isCovered = false
    #if os(tvOS)
        @FocusState private var focus: ShortFocus?
    #elseif os(macOS)
        /// The keyboard's keys come here, not to the menu beside the player. Not on iPhone, where it opens the keyboard.
        @FocusState private var hasKeys: Bool
    #endif
    let catalog: any CatalogServicing
    let environment: AppEnvironment
    let back: (() -> Void)?
    let search: (() -> Void)?
    let openVideo: (String) -> Void

    var feed: ShortsFeedModel { stage.feed }
    var playing: WatchViewModel? { stage.playing }
    private var engagement: (any ViewerShortEngagementServing)? { catalog as? any ViewerShortEngagementServing }

    /// `queue`: the list the Short was opened from; without it the player starts at the newest. `back` and `search`: the
    /// page's own buttons, where the bar around it has none. `stage`: kept by the app, to go on with in another layout.
    init(
        service: any ShortsServing, catalog: any CatalogServicing, environment: AppEnvironment, queue: ShortsQueue? = nil,
        stage: ShortsStage? = nil, back: (() -> Void)? = nil, search: (() -> Void)? = nil, openVideo: @escaping (String) -> Void
    ) {
        _stage = State(initialValue: stage ?? ShortsStage(service: service, queue: queue))
        self.catalog = catalog
        self.environment = environment
        self.back = back
        self.search = search
        self.openVideo = openVideo
    }

    var fillsThePage: Bool {
        #if os(iOS)
            hasPhoneBar ?? (sizeClass != .regular)
        #else
            false
        #endif
    }

    #if os(iOS)
        private var isOnItsSide: Bool { fillsThePage && heightClass == .compact }
    #endif

    var body: some View {
        page
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            #if os(iOS)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 45).onEnded { value in
                        guard abs(value.translation.height) > abs(value.translation.width) else { return }
                        if value.translation.height < 0 { next() } else { previous() }
                    }
                )
            #endif
            #if os(iOS) || os(macOS)
                .overlay(alignment: .bottom) { if let actions { ViewerActionToast(actions: actions) } }
                .toolbar { bar }
                .modifier(ShortsBar(overVideo: fillsThePage))
                .focusable()
                    #if os(macOS)
                        .focused($hasKeys)
                    #endif
                .focusEffectDisabled()
                .onKeyPress(.upArrow) { press(previous) }
                .onKeyPress(.downArrow) { press(next) }
                .onKeyPress(.space) { press { playing?.player.toggleShort() } }
            #endif
            .task(id: session.generation) { await readLikes() }
            .task(id: feed.current?.id) { await play() }
            .onAppear { stage.appear(id) }
            .onChange(of: playing?.isChannelBlocked == true, initial: true) { _, isBlocked in
                guard isBlocked else { return }
                playing?.holdBack()
                // Its buttons are gone, and with them what they had open.
                closeSheets()
            }
            // Unblocked here, in another window or on another device.
            .onChange(of: playing?.isHeldBack == true && playing?.isChannelBlocked == false, initial: true) { _, isFree in
                if isFree { retry() }
            }
            .task(id: spoken) { await say() }
            #if os(macOS)
                .onChange(of: VideoWindows.shared.opened) { playing?.player.pause() }
            #elseif os(tvOS)
                // Wherever the remote is, also on a button beside the video.
                .onPlayPauseCommand { if !isCovered { playing?.player.toggleShort() } }
            #endif
            #if os(iOS) || os(macOS)
                .task(id: playing?.playedID) {
                    if let actions, let playing, let video = playing.shortOnScreen {
                        await actions.recordHistory(of: video, on: playing.player)
                    }
                }
            #endif
            .onDisappear {
                retrying?.cancel()
                if stage.disappear(id) { closeSheets() }
            }
    }

    #if os(iOS) || os(macOS)
        /// A key for the player, unless a sheet is open over it or something is being written.
        private func press(_ action: () -> Void) -> KeyPress.Result {
            if isCovered { return .ignored }
            #if os(macOS)
                if WatchView.isTyping || WatchView.isUnderWindow { return .ignored }
            #endif
            action()
            return .handled
        }
    #endif

    @ViewBuilder private var page: some View {
        #if os(tvOS)
            beside.fanousPage()
        #elseif os(macOS)
            beside.fanousPage().navigationTitle(l10n("viewer.search.short"))
        #else
            if fillsThePage {
                filled
            } else {
                beside.fanousPage().navigationTitle(l10n("viewer.search.short"))
            }
        #endif
    }

    // MARK: Layouts

    #if os(iOS)
        private var filled: some View {
            ZStack {
                Color.black
                ZStack {
                    if let playing { ShortSurface(playing: playing, window: window) }
                    ShortTouch(player: playing?.player, next: next, previous: previous)
                }
                // Under the status bar too, as the bar at the top is only its buttons.
                .ignoresSafeArea(.container, edges: .top)
                notice.padding(.horizontal, FanousScale.spacingXl).modifier(OnBlack())
                if playing != nil { listNote.padding(FanousScale.spacingXl).modifier(OnBlack()) }
                if let video { controls(video) }
                if isOnItsSide { topButtons }
            }
            .background { Color.black.ignoresSafeArea() }
            // On its side the buttons stand where the bar was.
            .toolbar(isOnItsSide ? .hidden : .automatic, for: .navigationBar)
            .toolbarBackground(Color.black, for: .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
            .toolbarColorScheme(.dark, for: .tabBar)
        }

        /// Back and Search, with the space between them for the Short's buttons.
        private var topButtons: some View {
            HStack {
                if let goBack = back ?? (isPresented ? { dismiss() } : nil) {
                    Button(action: goBack) {
                        ShortButtonLabel(icon: "chevron.backward", title: l10n("viewer.short.back"), isOverVideo: true)
                    }
                    .accessibilityIdentifier("viewer-short-back")
                }
                Spacer(minLength: 0)
                if let search {
                    Button(action: search) {
                        ShortButtonLabel(icon: "magnifyingglass", title: l10n("viewer.search.title"), isOverVideo: true)
                    }
                    .accessibilityIdentifier("search-button")
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, FanousScale.spacingLg)
            .padding(.top, FanousScale.spacingSm)
            .frame(maxHeight: .infinity, alignment: .top)
        }

        private func controls(_ video: Video) -> some View {
            ShortOverlay(
                spacing: FanousScale.spacingMd, isOnItsSide: isOnItsSide,
                besideSearch: search == nil ? 0 : ShortButtonLabel.overVideo + FanousScale.spacingMd
            ) {
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    if let playing { SubtitleOverlay(controller: playing.player) }
                    Text(video.displayTitle(l10n.language))
                        .fanousFont(.headline)
                        .lineLimit(2)
                        .accessibilityIdentifier("viewer-short-title")
                    channel(video, .overVideo)
                }
                .modifier(OnBlack())
                column(video, isOverVideo: true)
                filmBar(video)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, FanousScale.spacingLg)
            .padding(.top, FanousScale.spacingSm)
            .background(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
                    .frame(height: isOnItsSide ? 150 : 260)
                    .allowsHitTesting(false)
            }
            // Larger text grows to 200%; more would leave no video.
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        }

        /// The timeline, AirPlay and the small window. Large text would leave no timeline.
        @ViewBuilder private func filmBar(_ video: Video) -> some View {
            ZStack {
                if let playing {
                    FilmBar(controller: playing.player, knownDuration: video.durationSeconds, window: window)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .modifier(OnBlack())
        }
    #endif

    private var beside: some View {
        HStack(alignment: .bottom, spacing: Self.columnGap) {
            VStack(alignment: .leading, spacing: 8) {
                video(frame: playing)
                if let video {
                    Text(video.displayTitle(l10n.language)).font(.headline).foregroundStyle(Fanous.textPrimary)
                        .lineLimit(2)
                        .accessibilityIdentifier("viewer-short-title")
                    #if os(tvOS)
                        if video.credits(l10n.language).isEmpty { channel(video, .line) }
                    #else
                        channel(video, .line)
                    #endif
                    VideoStatsText(video: video).font(.subheadline).foregroundStyle(Fanous.textMuted).lineLimit(1)
                }
            }
            VStack(spacing: FanousScale.spacingMd) {
                #if os(macOS)
                    steps
                    Spacer(minLength: 0)
                #endif
                if let video {
                    // The column before the space above it: with less height it stands in two lines.
                    column(video, isOverVideo: false).layoutPriority(1)
                }
            }
            .frame(minWidth: Self.columnWidth)
            #if os(tvOS)
                .focusSection()
            #endif
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    #if os(tvOS)
        private static let columnGap: CGFloat = 60
        private static let columnWidth: CGFloat = 320
    #else
        private static let columnGap: CGFloat = 12
        private static let columnWidth: CGFloat = 96
    #endif

    private func video(frame playing: WatchViewModel?) -> some View {
        ZStack {
            Color.black
            #if os(iOS)
                if let playing { ShortSurface(playing: playing, window: window) }
            #else
                if let playing { ShortSurface(playing: playing) }
            #endif
            #if os(iOS)
                ShortTouch(player: playing?.player, next: next, previous: previous)
            #elseif os(macOS)
                // The player's own bar stands along the bottom: a click above it plays and pauses.
                VStack(spacing: 0) {
                    ShortTouch(player: playing?.player, next: next, previous: previous)
                    Color.clear.frame(height: 130).allowsHitTesting(false)
                }
            #endif
            #if os(iOS)
                if let playing { SubtitleOverlay(controller: playing.player).padding(.bottom, 48) }
                if let video {
                    filmBar(video)
                        .padding(.horizontal, FanousScale.spacingMd)
                        .background(alignment: .bottom) {
                            LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
                                .frame(height: 100)
                                .allowsHitTesting(false)
                        }
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            #elseif os(tvOS)
                if let playing { SubtitleOverlay(controller: playing.player) }
            #endif
            notice.padding().modifier(OnBlack())
            if playing != nil { listNote.padding().modifier(OnBlack()) }
        }
        .aspectRatio(9.0 / 16.0, contentMode: .fit)
        .clipShape(FanousShape.rounded(12))
        #if os(tvOS)
            .overlay {
                ShortRemote(
                    focus: $focus, player: playing?.player, retry: tryAgain, hasNext: feed.hasNext,
                    hasPrevious: feed.hasPrevious
                ) {
                    $0 ? next() : previous()
                }
            }
            .onAppear { focus = .video }
        #endif
    }

    // MARK: Parts

    /// The Short on screen, once it is read and may be shown.
    private var video: Video? { playing?.shortOnScreen.flatMap { isBlocked($0) ? nil : $0 } }

    func isBlocked(_ video: Video) -> Bool {
        ViewerBlockStore.shared.isChannelBlocked(id: video.channelID, name: video.channelName)
    }

    private func column(_ video: Video, isOverVideo: Bool) -> some View {
        #if os(iOS)
            let isRow = isOnItsSide
        #else
            let isRow = false
        #endif
        return ShortButtons(
            video: video, player: playing?.player, engagement: engagement, environment: environment,
            liked: likedIDs.contains(video.id), likesCount: reactionCounts[video.id], reactionReady: reactionReady,
            isOverVideo: isOverVideo, isRow: isRow,
            onReaction: { liked, count in
                if liked { likedIDs.insert(video.id) } else { likedIDs.remove(video.id) }
                reactionCounts[video.id] = count
            }, onBlock: { block(video) },
            onCover: { covers in
                isCovered = covers
                if covers { feed.stay() } else { takeKeys() }
                #if os(tvOS)
                    // There it covers the whole video.
                    if covers { playing?.cover() } else { playing?.uncover() }
                #endif
            }
        ) {
            if !isOverVideo { channel(video, .buttons) }
        }
        .id(video.id)
    }

    private func channel(_ video: Video, _ place: ShortChannel.Place) -> ShortChannel {
        ShortChannel(
            place: place, video: video, profile: profile, service: catalog as? any ViewerCollectionsServing, openVideo: openVideo)
    }

    #if os(macOS)
        private var steps: some View {
            HStack(spacing: FanousScale.spacingSm) {
                Button(action: previous) {
                    Label(l10n("viewer.short.previous"), systemImage: "arrow.up").labelStyle(.iconOnly)
                }
                .accessibilityIdentifier("viewer-short-previous")
                .disabled(!feed.hasPrevious)
                Button(action: next) {
                    Label(l10n("viewer.short.next"), systemImage: "arrow.down").labelStyle(.iconOnly)
                }
                .accessibilityIdentifier("viewer-short-next")
                .disabled(!feed.hasNext)
            }
            .buttonStyle(FanousButtonStyle(.secondary))
        }
    #endif

    #if os(iOS) || os(macOS)
        @ToolbarContentBuilder private var bar: some ToolbarContent {
            if let back {
                #if os(iOS)
                    ToolbarItem(placement: .topBarLeading) { backButton(back) }
                #else
                    ToolbarItem(placement: .navigation) { backButton(back) }
                #endif
            }
            #if os(iOS)
                if fillsThePage {
                    // No title over the video.
                    ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
                }
                if let search {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(action: search) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(.white)
                                .accessibilityLabel(l10n("viewer.search.title"))
                        }
                        .accessibilityIdentifier("search-button")
                    }
                }
            #endif
        }

        private func backButton(_ back: @escaping () -> Void) -> some View {
            Button(action: back) {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 17, weight: .semibold))
                    #if os(iOS)
                        .foregroundStyle(.white)
                    #endif
                    .accessibilityLabel(l10n("viewer.short.back"))
            }
            .accessibilityIdentifier("viewer-short-back")
        }
    #endif
}

// MARK: What it does

extension ViewerShortsView {
    private func previous() { feed.previous() }
    func next() { feed.next() }

    func retry() {
        guard let playing else { return }
        retrying?.cancel()
        retrying = Task { await load(playing) }
    }

    private func play() async {
        retrying?.cancel()
        profile = nil
        guard let id = feed.current?.id else { return stage.end() }
        guard let model = stage.start(id, catalog: catalog) else {
            // Taken over from the other layout, as it plays.
            if let playing { await readProfile(playing) }
            return
        }
        isCovered = false
        takeKeys()
        await load(model)
        // A window that has just opened gives them to its menu in the meantime.
        if !Task.isCancelled { takeKeys() }
    }

    private func closeSheets() {
        isCovered = false
        #if os(iOS) || os(macOS)
            sheets?.open = nil
        #endif
    }

    private func takeKeys() {
        #if os(macOS)
            if !isCovered, !WatchView.isTyping { hasKeys = true }
        #endif
    }

    private func load(_ model: WatchViewModel) async {
        await model.load(language: l10n.language, includeRecommendations: false, resume: false)
        guard !Task.isCancelled, playing === model, case .loaded(let content) = model.state else { return }
        feed.learn(content.video)
        await readProfile(model)
    }

    private func readProfile(_ model: WatchViewModel) async {
        if let id = model.shortOnScreen?.channelID, let collections = catalog as? any ViewerCollectionsServing {
            let read = try? await collections.channelProfile(id: id)
            if playing === model { profile = read }
        }
    }

    private func block(_ video: Video) {
        let name = video.displayChannelName(l10n.language) ?? video.channelName ?? ""
        guard ViewerBlockStore.shared.blockChannel(id: video.channelID, name: name) else { return }
        playing?.holdBack()
        feed.leaveBlocked()
    }

    private func readLikes() async {
        reactionReady = false
        let liked = try? await engagement?.likedVideoIDs()
        guard !Task.isCancelled else { return }
        if let liked { likedIDs = liked }
        reactionReady = true
    }
}

#if os(iOS) || os(macOS)
    /// Over the video only the bar's buttons; elsewhere the app's header.
    private struct ShortsBar: ViewModifier {
        let overVideo: Bool

        func body(content: Content) -> some View {
            #if os(iOS)
                if overVideo { content.navigationTitle("").fanousPlayerBar() } else { content.fanousHeaderBar() }
            #else
                content.fanousHeaderBar()
            #endif
        }
    }
#endif
