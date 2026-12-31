import AUNCoreBridge
import AUNDesign
import AUNPlayer
import SwiftUI

/// The tall player: one Short at a time, going on through the list it was opened from. On a phone the video fills the page
/// above the bar with everything over it; elsewhere it stands in the middle with its buttons beside it.
struct ViewerShortsView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.viewerSubscriptionSession) private var session
    @Environment(ViewerActions.self) private var actions: ViewerActions?
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @State private var likedIDs: Set<String> = []
    @State private var reactionCounts: [String: Int] = [:]
    @State private var reactionReady = false
    @State private var feed: ShortsFeedModel
    /// What plays: made anew for each Short.
    @State private var playing: WatchViewModel?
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

    private var engagement: (any ViewerShortEngagementServing)? { catalog as? any ViewerShortEngagementServing }

    /// `queue`: the list the Short was opened from; without it the player starts at the newest. `back` and `search`: the
    /// page's own buttons, where the bar around it has none.
    init(
        service: any ShortsServing, catalog: any CatalogServicing, environment: AppEnvironment, queue: ShortsQueue? = nil,
        back: (() -> Void)? = nil, search: (() -> Void)? = nil, openVideo: @escaping (String) -> Void
    ) {
        _feed = State(initialValue: ShortsFeedModel(service: service, queue: queue))
        self.catalog = catalog
        self.environment = environment
        self.back = back
        self.search = search
        self.openVideo = openVideo
    }

    private var fillsThePage: Bool {
        #if os(iOS)
            sizeClass != .regular
        #else
            false
        #endif
    }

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
            .onAppear { feed.read() }
            #if os(iOS) || os(macOS)
                .task(id: playing?.playedID) {
                    if let actions, let playing, let video = playing.shortOnScreen {
                        await actions.recordHistory(of: video, on: playing.player)
                    }
                }
            #endif
            .onDisappear {
                retrying?.cancel()
                feed.close()
                playing?.player.stop()
            }
    }

    #if os(iOS) || os(macOS)
        /// A key for the player, unless a sheet is open over it or something is being written.
        private func press(_ action: () -> Void) -> KeyPress.Result {
            if isCovered { return .ignored }
            #if os(macOS)
                if WatchView.isTyping { return .ignored }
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
                    if let playing { ShortSurface(playing: playing) }
                    ShortTouch(player: playing?.player, next: next, previous: previous)
                }
                // Under the status bar too, as the bar at the top is only its buttons.
                .ignoresSafeArea(.container, edges: .top)
                notice.padding(.horizontal, FanousScale.spacingXl).modifier(OnBlack())
                if playing != nil { listNote.padding(FanousScale.spacingXl).modifier(OnBlack()) }
                if let video { controls(video) }
            }
            .background { Color.black.ignoresSafeArea() }
        }

        private func controls(_ video: Video) -> some View {
            HStack(alignment: .bottom, spacing: FanousScale.spacingMd) {
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    if let playing { SubtitleOverlay(controller: playing.player) }
                    Text(video.displayTitle(l10n.language))
                        .fanousFont(.headline)
                        .lineLimit(2)
                        .accessibilityIdentifier("viewer-short-title")
                    channel(video, .overVideo)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(OnBlack())
                column(video, isOverVideo: true)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, FanousScale.spacingLg)
            .padding(.bottom, FanousScale.spacingMd)
            .background(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 220)
                    .allowsHitTesting(false)
            }
            // Larger text grows to 200%; more would leave no video.
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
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
            if let playing { ShortSurface(playing: playing) }
            #if os(iOS)
                ShortTouch(player: playing?.player, next: next, previous: previous)
            #elseif os(macOS)
                // The player's own bar stands along the bottom: a click above it plays and pauses.
                VStack(spacing: 0) {
                    ShortTouch(player: playing?.player, next: next, previous: previous)
                    Color.clear.frame(height: 130).allowsHitTesting(false)
                }
            #endif
            #if !os(macOS)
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

    private func isBlocked(_ video: Video) -> Bool {
        ViewerBlockStore.shared.isChannelBlocked(id: video.channelID, name: video.channelName)
    }

    private func column(_ video: Video, isOverVideo: Bool) -> some View {
        ShortButtons(
            video: video, player: playing?.player, engagement: engagement, environment: environment,
            liked: likedIDs.contains(video.id), likesCount: reactionCounts[video.id], reactionReady: reactionReady,
            isOverVideo: isOverVideo,
            onReaction: { liked, count in
                if liked { likedIDs.insert(video.id) } else { likedIDs.remove(video.id) }
                reactionCounts[video.id] = count
            }, onBlock: { block(video) },
            onCover: { covers in
                isCovered = covers
                if covers { feed.stay() } else { takeKeys() }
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

    // MARK: What it does

    private func previous() { feed.previous() }
    private func next() { feed.next() }

    private func retry() {
        guard let playing else { return }
        retrying?.cancel()
        retrying = Task { await load(playing) }
    }

    private func play() async {
        retrying?.cancel()
        isCovered = false
        playing?.player.stop()
        profile = nil
        guard let id = feed.current?.id else { return playing = nil }
        let model = WatchViewModel(videoID: id, catalog: catalog)
        playing = model
        takeKeys()
        await load(model)
        // A window that has just opened gives them to its menu in the meantime.
        if !Task.isCancelled { takeKeys() }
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
        if let id = content.video.channelID, let collections = catalog as? any ViewerCollectionsServing {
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

// MARK: What it says

extension ViewerShortsView {
    /// What stands in the video's place: it loads, it failed, its channel is blocked, or there is none.
    @ViewBuilder fileprivate var notice: some View {
        if let playing {
            switch playing.state {
            case .loading: ProgressView()
            case .failed: failure
            case .loaded(let content):
                if isBlocked(content.video) {
                    BlockedChannelCard(
                        channelDisplayName: content.video.displayChannelName(l10n.language)
                            ?? l10n("safety.blockedList.kind.channel"),
                        cardIdentifier: "short-channel-blocked", unblockIdentifier: "short-unblock-channel"
                    ) {
                        ViewerBlockStore.shared.unblockChannel(id: content.video.channelID, name: content.video.channelName)
                        retry()
                    }
                } else if didNotLoad {
                    failure
                }
            }
        } else if feed.failed {
            #if os(tvOS)
                ShortProblem(message: l10n("common.error.load"))
            #else
                ErrorStateView { feed.next() }
            #endif
        } else if feed.saysNothingNew {
            nothingNew
        } else if feed.current == nil, !feed.hasMore {
            Text(l10n("viewer.search.empty")).foregroundStyle(.white)
        } else {
            ProgressView()
        }
    }

    /// The Short was not read, is gone, or does not play.
    private var didNotLoad: Bool {
        guard let playing else { return false }
        return switch playing.state {
        case .loading: false
        case .failed: true
        case .loaded(let content):
            !isBlocked(content.video) && (!content.video.isPlayable || playing.player.phase == .failed)
        }
    }

    #if os(tvOS)
        /// What select does where the video's place says that something did not load.
        private var tryAgain: (() -> Void)? {
            if didNotLoad { return retry }
            if playing == nil, feed.failed { return next }
            return nil
        }
    #endif

    /// The Short was read but is not ready to play yet.
    private var isBeingProcessed: Bool {
        guard case .loaded(let content)? = playing?.state else { return false }
        return content.video.isBeingProcessed
    }

    private var failure: some View {
        let message = l10n(isBeingProcessed ? "watch.notReady" : "viewer.short.failed")
        let icon = isBeingProcessed ? "clock" : "exclamationmark.triangle"
        #if os(tvOS)
            return ShortProblem(message: message, icon: icon)
        #else
            return ErrorStateView(message: message, icon: icon, retryTitle: l10n("viewer.short.retry"), retry: retry)
        #endif
    }

    /// After Next at the end of what is read: the next Short is looked for, or none was found yet.
    @ViewBuilder private var listNote: some View {
        if feed.current != nil, feed.awaitsNext {
            Group {
                if feed.saysNothingNew {
                    nothingNew
                } else if feed.failed {
                    note(l10n("common.error.load"))
                } else {
                    ProgressView()
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, fillsThePage ? 64 : 0)
            .allowsHitTesting(false)
        }
    }

    private var nothingNew: some View {
        #if os(iOS)
            note(l10n("viewer.short.nothingNew.swipe"))
        #else
            note(l10n("viewer.short.nothingNew"))
        #endif
    }

    private func note(_ text: String) -> some View {
        Text(text)
            #if os(tvOS)
                // Read from across the room, as the title under the video.
                .font(.body)
            #else
                .fanousFont(.body)
            #endif
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(FanousScale.spacingMd)
            .background(FanousShape.rounded(12).fill(.black.opacity(0.7)))
            .accessibilityIdentifier("viewer-short-note")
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
