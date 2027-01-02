#if os(iOS) || os(macOS)
    import AUNCoreBridge
    import AUNDesign
    import AUNPlayer
    import SwiftUI
    #if os(iOS)
        import UIKit
    #else
        import AppKit
    #endif

    extension EnvironmentValues {
        /// True while Kids Mode (E20) is active; disables Listen mode and offline downloads.
        @Entry public var isKidsMode = false
    }

    public struct WatchView: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @Environment(\.isKidsMode) private var envKidsMode
        @Environment(ViewerActions.self) private var actions: ViewerActions?
        @State private var reporting: ReportSubject?
        #if os(iOS)
            @Environment(\.horizontalSizeClass) private var sizeClass
        #endif
        @Environment(\.viewerSubscriptionSession) private var session
        @State private var model: WatchViewModel
        @State private var ad: PageAdModel
        @AccessibilityFocusState private var contentFocused: Bool
        @State private var listenMode = ListenModeManager()
        private let webBaseURL: URL
        private let siteOrigin: URL
        private let offlineDownloads: (any OfflineDownloadsServicing)?
        private let auth: (any AuthSessionProviding)?
        private let isKidsModeOverride: Bool
        private let openVideo: (String) -> Void
        private let openShort: ((Video) -> Void)?

        /// `openVideo` shows another video's page, from "Up next"; `openShort` takes this page's place with the tall
        /// player when its video is a Short.
        public init(
            videoID: String, catalog: any CatalogServicing, webBaseURL: URL, siteOrigin: URL? = nil,
            offlineDownloads: (any OfflineDownloadsServicing)? = nil, auth: (any AuthSessionProviding)? = nil,
            ads: (any AdsServicing)? = nil, isKidsMode: Bool = false, openVideo: @escaping (String) -> Void = { _ in },
            openShort: ((Video) -> Void)? = nil
        ) {
            _model = State(initialValue: WatchViewModel(videoID: videoID, catalog: catalog))
            _ad = State(initialValue: PageAdModel(.watch, service: ads))
            self.webBaseURL = webBaseURL
            self.siteOrigin = siteOrigin ?? webBaseURL
            self.offlineDownloads = offlineDownloads
            self.auth = auth
            self.isKidsModeOverride = isKidsMode
            self.openVideo = openVideo
            self.openShort = openShort
        }

        /// Channel pages, where the catalog has them (the native catalog and the fixtures do).
        private var collections: (any ViewerCollectionsServing)? { model.catalog as? any ViewerCollectionsServing }

        private var effectiveKidsMode: Bool { isKidsModeOverride || envKidsMode }

        private var blockStore: ViewerBlockStore { .shared }

        private func isChannelBlocked(_ content: WatchContent) -> Bool {
            blockStore.isChannelBlocked(id: content.video.channelID, name: content.video.channelName)
        }

        /// The player beside the details when both fit side by side. iPad: only in landscape (an 11-inch iPad in
        /// portrait is 1032 points wide, so width alone is not enough), so portrait stacks them and the page below the
        /// player is never left empty. Mac: whenever the 340-point details column leaves the player a usable width, so
        /// the title, the channel row and the chapters are on screen beside the player, never under the fold.
        private func usesTwoPanes(_ size: CGSize) -> Bool {
            #if os(iOS)
                return sizeClass == .regular && !dynamicTypeSize.isAccessibilitySize
                    && size.width >= 1000 && size.width > size.height
            #else
                return size.width >= 720
            #endif
        }

        /// Store screenshots (`-AUNFixturePlayable YES`) open the page before playback, on the video's poster.
        private static let opensOnPoster = UserDefaults.standard.bool(forKey: "AUNFixturePlayable")

        public var body: some View {
            let blocked: Bool = {
                if case .loaded(let content) = model.state { return isChannelBlocked(content) }
                return false
            }()
            Group {
                switch model.state {
                case .loading:
                    ThemeLoader()
                case .failed:
                    ErrorStateView { Task { await load(autoplay: true) } }
                case .loaded(let content):
                    if isChannelBlocked(content) {
                        blockedPage(content)
                    } else {
                        GeometryReader { geometry in
                            if usesTwoPanes(geometry.size) {
                                twoPanes(content)
                            } else if sizeIsCompact {
                                singleColumn(content)
                            } else {
                                stacked(content)
                            }
                        }
                    }
                }
            }
            .fanousPage()
            .toolbar {
                if listenMode.canUseListenMode, case .loaded(let content) = model.state,
                    !isChannelBlocked(content), content.video.isPlayable
                {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            Task { await toggleListenMode(for: content) }
                        } label: {
                            Image(systemName: listenMode.isAudioOnly ? "play.rectangle" : "headphones")
                                .accessibilityLabel(
                                    l10n(listenMode.isAudioOnly ? "listen.toggle.off" : "listen.toggle.on"))
                        }
                        .accessibilityIdentifier("watch-listen-toggle")
                    }
                }
                if case .loaded(let content) = model.state, !isChannelBlocked(content),
                    let url = shareURL(for: content.video)
                {
                    ToolbarItem(placement: .primaryAction) {
                        WatchShareButton(url: url)
                    }
                }
            }
            .task {
                listenMode.attach(controller: model.player)
                await load()
                await refreshListenContext()
            }
            .onChange(of: blocked, initial: true) { _, nowBlocked in
                if nowBlocked { model.holdBack() }
            }
            .onChange(of: model.isHeldBack && !blocked, initial: true) { _, isFree in
                if isFree { Task { await load() } }
            }
            .onChange(of: effectiveKidsMode) { _, nowKidsMode in
                listenMode.setKidsMode(nowKidsMode, controller: model.player)
                if !nowKidsMode {
                    Task { await refreshListenContext() }
                }
            }
            .task(id: watchedVideoID) { await recordHistory() }
            .pageAd(ad, adReadiness, isHidden: model.player.isFullScreen)
            .overlay(alignment: .bottom) { if let actions { ViewerActionToast(actions: actions) } }
            .onDisappear {
                listenMode.cancelSleepTimer()
                model.player.stop()
            }
            #if os(macOS)
                .focusable()
                .focusEffectDisabled()
                .onKeyPress(.space) {
                    if Self.isTyping { return .ignored }
                    model.player.togglePlayback()
                    return .handled
                }
                .onKeyPress(.leftArrow) { skip(isRightArrow: false) }
                .onKeyPress(.rightArrow) { skip(isRightArrow: true) }
            #endif
        }

        private func load(autoplay: Bool = !Self.opensOnPoster) async {
            await model.load(language: l10n.language, autoplay: autoplay, openShort: openShort)
        }

        #if os(macOS)
            /// The page also hears the keys of a comment being written, in its sheets too: there Space and the arrows
            /// belong to the text.
            static var isTyping: Bool { NSApp.keyWindow?.firstResponder is NSTextView }

            /// A sheet or a popover is open over the window with the keyboard: its keys are not the page's.
            static var isUnderWindow: Bool {
                guard let window = NSApp.keyWindow else { return false }
                return window.sheetParent != nil || window.attachedSheet != nil || window.parent != nil
            }

            private func skip(isRightArrow: Bool) -> KeyPress.Result {
                if Self.isTyping { return .ignored }
                model.player.skip(by: SkipKey.delta(isRightArrow: isRightArrow))
                return .handled
            }
        #endif

        /// Blocked watch page: hides title, description, chapters and player, showing only the report menu and one Unblock card.
        private func blockedPage(_ content: WatchContent) -> some View {
            let displayName = content.video.channelName ?? l10n("safety.blockedList.kind.channel")
            let channelID = content.video.channelID?.trimmingCharacters(in: .whitespacesAndNewlines)
            return ScrollView {
                VStack(spacing: FanousScale.spacingLg) {
                    HStack {
                        Spacer(minLength: 0)
                        Menu {
                            ReportMenuItems(
                                videoID: content.video.id, channelID: channelID, webBaseURL: webBaseURL,
                                actions: actions, reporting: $reporting)
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.system(size: 22))
                                .foregroundStyle(Fanous.textSecondary)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                                .accessibilityLabel(l10n("safety.moreActions"))
                        }
                        .menuIndicator(.hidden)
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("watch-actions-menu")
                    }
                    .padding(.bottom, 4)
                    BlockedChannelCard(
                        channelDisplayName: displayName,
                        cardIdentifier: "watch-channel-blocked",
                        unblockIdentifier: "watch-unblock-channel"
                    ) {
                        blockStore.unblockChannel(id: content.video.channelID, name: content.video.channelName)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity)
            }
            .sheet(item: $reporting) { subject in
                if let actions { ReportSheet(subject: subject, actions: actions) }
            }
        }

        @ViewBuilder
        private func playerArea(_ content: WatchContent) -> some View {
            VStack(spacing: 8) {
                if content.video.isPlayable {
                    PlayerSurface(controller: model.player)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .overlay { if showsPoster { poster(content.video) } }
                        .accessibilityIdentifier("player")
                    if model.player.phase == .failed {
                        Text(l10n("player.error")).font(.footnote).foregroundStyle(Fanous.errorText)
                            .accessibilityIdentifier("player-error")
                    }
                    PlayerControlsBar(controller: model.player, knownDuration: content.video.durationSeconds)
                        .padding(.horizontal)
                } else {
                    Group {
                        if dynamicTypeSize.isAccessibilitySize {
                            notReadyContent
                        } else {
                            notReadyContent.aspectRatio(16 / 9, contentMode: .fit)
                        }
                    }
                    .fanousMaterial(.hero) { .rounded($0.lg) }
                    .padding(.horizontal)
                    .accessibilityIdentifier("watch-not-ready")
                }
            }
        }

        private var notReadyContent: some View {
            VStack(spacing: 12) {
                FanousMotif(.loader).frame(width: 44, height: 44)
                Text(l10n("watch.notReady")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
            }
            .padding()
            .frame(maxWidth: .infinity)
        }

        /// Until playback starts the player shows the video's thumbnail, never an empty rectangle.
        private var showsPoster: Bool {
            !model.player.isPlaying && model.player.currentTime < 0.05 && model.player.phase != .failed
        }

        private func poster(_ video: Video) -> some View {
            Button {
                model.player.togglePlayback()
            } label: {
                ThumbnailImage(url: video.thumbnailURL, corners: 0)
                    .overlay {
                        Image(systemName: "play.fill")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(Fanous.onPrimary)
                            .frame(width: 72, height: 72)
                            .fanousMaterial(.primary, .circle)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(l10n("player.play"))
            .accessibilityIdentifier("player-poster")
        }

        private var sizeIsCompact: Bool {
            #if os(iOS)
                sizeClass != .regular
            #else
                false
            #endif
        }

        private func details(_ content: WatchContent, showsChapters: Bool = true) -> some View {
            let video = content.video
            let share: (() -> URL?)? = video.isPlayable && !video.isPrivate ? { shareURL(for: video) } : nil
            return WatchDetails(
                content: content, webBaseURL: webBaseURL, share: share, showsChapters: showsChapters,
                collections: collections, openVideo: openVideo,
                titleFocus: content.upNext.isEmpty ? $contentFocused : nil
            ) {
                model.player.seek(to: $0.startTime)
            }
        }

        /// The playable video on the page, whose watch is saved to the signed-in viewer's history.
        private var watchedVideoID: String? {
            if case .loaded(let content) = model.state, content.video.isPlayable, !isChannelBlocked(content) {
                return content.video.id
            }
            return nil
        }

        private func recordHistory() async {
            guard let actions, case .loaded(let content) = model.state, content.video.isPlayable else { return }
            await actions.recordHistory(of: content.video, on: model.player)
        }

        private func refreshListenContext() async {
            guard let offlineDownloads, let auth else { return }
            let isSignedIn = ((try? await auth.accessToken()) ?? nil) != nil
            guard isSignedIn else {
                listenMode.applyContext(
                    features: .none, isSignedIn: false, isKidsMode: effectiveKidsMode, controller: model.player)
                return
            }
            let features = (try? await offlineDownloads.viewerFeatures()) ?? .none
            listenMode.applyContext(
                features: features, isSignedIn: true, isKidsMode: effectiveKidsMode, controller: model.player)
        }

        private func toggleListenMode(for content: WatchContent) async {
            let enable = !listenMode.isAudioOnly
            if enable, let item = model.player.item {
                let audioURL = try? await offlineDownloads?.fetchAudioStream(videoId: content.video.id).url
                listenMode.setNowPlaying(
                    QueueEntry(
                        videoId: content.video.id, playbackItem: item, audioURL: audioURL,
                        durationSeconds: content.video.durationSeconds))
            }
            listenMode.setAudioOnly(enable, controller: model.player)
        }

        private func shareURL(for video: Video) -> URL? {
            let route = video.isShort ? "shorts" : "video"
            let target: ShortLinks.Target = video.isShort ? .short(video.id) : .video(video.id)
            let page = webBaseURL.appending(path: "/\(l10n.language.rawValue)/\(route)").appending(component: video.id)
            let time = Int(exactly: model.player.currentTime.rounded(.down))
            var fallback = URLComponents(url: page, resolvingAgainstBaseURL: false)
            if !video.isShort, let time, time > 0 {
                fallback?.queryItems = [URLQueryItem(name: "t", value: String(time))]
            }
            return ShortLinks.shareURL(
                for: target, siteOrigin: siteOrigin, fallback: fallback?.url ?? page, language: l10n.language,
                isPrivate: video.isPrivate, startSeconds: time)
        }

        private func mayHaveAd(_ content: WatchContent) -> Bool {
            Self.mayHaveAd(content.video, isBlocked: isChannelBlocked(content), isKidsMode: effectiveKidsMode)
        }

        private var adReadiness: PageAdModel.Readiness {
            guard case .loaded(let content) = model.state else { return .noPage }
            return mayHaveAd(content) ? .allowed : .refused
        }

        /// The ad's place, then "Up next".
        @ViewBuilder
        private func upNext(_ content: WatchContent, ad layout: AdCard.Layout) -> some View {
            let mayHaveAd = mayHaveAd(content)
            // Until the sign-in is known nothing is asked, so nothing waits either.
            let showsVideos = Self.showsUpNext(
                content.upNext, mayHaveAd: mayHaveAd && !session.loading, isHolding: ad.isHolding)
            let hasPlace = mayHaveAd && ad.isOffered
            if hasPlace || !content.upNext.isEmpty {
                VStack(spacing: 0) {
                    if hasPlace {
                        AdPlace(
                            model: ad, layout: layout, webBaseURL: webBaseURL,
                            gapBelow: content.upNext.isEmpty ? 0 : FanousScale.spacingXl
                        ) { _contentFocused.takeAfterHide() }
                        .onAppear { ad.setNothingUnder(content.upNext.isEmpty) }
                    }
                    if showsVideos {
                        UpNextSection(
                            videos: content.upNext, collections: collections, openVideo: openVideo,
                            headingFocus: $contentFocused)
                    }
                }
            }
        }

        private func singleColumn(_ content: WatchContent) -> some View {
            VStack(spacing: 0) {
                playerArea(content)
                    // The page scrolls under the player and its controls, which stay put: their bottom is the page's
                    // top edge (UITests FrameEdges).
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("watch-pinned-player")
                AdScrollArea {
                    ScrollView {
                        VStack(spacing: FanousScale.spacingXl) {
                            details(content)
                            upNext(content, ad: .compact)
                        }
                        .padding()
                    }
                }
            }
        }

        /// iPad in portrait: the player right under the header, then the details and "Up next", in one scrolling page.
        private func stacked(_ content: WatchContent) -> some View {
            AdScrollArea {
                ScrollView {
                    VStack(spacing: FanousScale.spacingMd) {
                        playerArea(content)
                        VStack(spacing: FanousScale.spacingXl) {
                            details(content)
                            upNext(content, ad: .wide)
                        }
                        .padding(.horizontal)
                    }
                    .padding(.bottom)
                }
            }
        }

        /// Mac and iPad in landscape: the player with its chapters under it, and beside them the title, description and
        /// "Up next". Both columns reach the bottom of the window, and the title, channel row, description and chapters
        /// are all on screen without scrolling.
        private func twoPanes(_ content: WatchContent) -> some View {
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    VStack(spacing: FanousScale.spacingLg) {
                        playerArea(content)
                        if !content.chapters.isEmpty {
                            ChapterList(chapters: content.chapters) { model.player.seek(to: $0.startTime) }
                                .padding(.horizontal)
                        }
                    }
                    .padding(.bottom)
                }
                .frame(maxWidth: .infinity)
                AdScrollArea {
                    ScrollView {
                        VStack(spacing: FanousScale.spacingXl) {
                            details(content, showsChapters: false)
                            upNext(content, ad: .side)
                        }
                        .padding()
                    }
                }
                .frame(width: 340)
            }
        }
    }

    extension WatchView {
        /// Only the server says which videos may have an ad.
        nonisolated static func mayHaveAd(_ video: Video, isBlocked: Bool, isKidsMode: Bool) -> Bool {
            video.adsAllowed && !isBlocked && !isKidsMode
        }

        /// "Up next" comes a moment later where an ad may go before it, so the card never pushes it down.
        nonisolated static func showsUpNext(_ videos: [Video], mayHaveAd: Bool, isHolding: Bool) -> Bool {
            !videos.isEmpty && !(mayHaveAd && isHolding)
        }
    }
#endif
