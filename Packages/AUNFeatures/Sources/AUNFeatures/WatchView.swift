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

    /// Title, description and chapters. Separate from the player so it can be snapshot-tested.
    struct WatchDetails: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.fanous) private var theme
        @Environment(ViewerActions.self) private var actions: ViewerActions?
        @State private var confirmBlockChannel = false
        @State private var linkCopied = false
        @State private var reporting: ReportSubject?
        let content: WatchContent
        let webBaseURL: URL
        var share: (() -> URL?)?
        /// Off where the page shows the chapters elsewhere (under the player, beside these details).
        var showsChapters = true
        /// Opens the channel's page from the channel row; nil where the catalog has no channel pages.
        var collections: (any ViewerCollectionsServing)?
        var openVideo: (String) -> Void = { _ in }
        let seek: (Chapter) -> Void

        private var blockStore: ViewerBlockStore { .shared }
        private var channelName: String? { content.video.channelName }
        private var channelID: String? {
            let trimmed = content.video.channelID?.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed?.isEmpty == false ? trimmed : nil
        }
        private var blockLabel: String? {
            if let channelName, !channelName.isEmpty { return channelName }
            return channelID != nil ? l10n("safety.blockedList.kind.channel") : nil
        }
        private var isBlocked: Bool { blockStore.isChannelBlocked(id: content.video.channelID, name: channelName) }
        /// A channel the signed-in account manages: its own video, so no Report or Block (the website's rule).
        private var isOwn: Bool { ViewerOwnershipStore.shared.ownership.ownsChannel(content.video.channelID) }

        var body: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                HStack(alignment: .top, spacing: FanousScale.spacingSm) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(content.video.displayTitle(l10n.language))
                            .fanousFont(.title)
                            .fontWeight(.bold)
                            .foregroundStyle(Fanous.textPrimary)
                            .accessibilityIdentifier("watch-title")
                        Text(metadata).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                            .accessibilityIdentifier("watch-meta")
                    }
                    Spacer(minLength: 0)
                    Menu {
                        if let share {
                            Button {
                                guard let url = share() else { return }
                                #if os(iOS)
                                    UIPasteboard.general.string = url.absoluteString
                                #else
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                                #endif
                                linkCopied = true
                            } label: {
                                Label(l10n("watch.copyLink"), systemImage: "link")
                            }
                            .accessibilityIdentifier("watch-copy-link")
                        }
                        // Never on your own video or channel: no Report and no Block there.
                        if !isOwn {
                            ReportMenuItems(
                                videoID: content.video.id, channelID: channelID, webBaseURL: webBaseURL, actions: actions,
                                reporting: $reporting)
                            if blockLabel != nil, !isBlocked {
                                Button {
                                    confirmBlockChannel = true
                                } label: {
                                    Label(l10n("safety.block.channel"), systemImage: "hand.raised.slash")
                                }
                                .accessibilityIdentifier("block-channel")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                            .foregroundStyle(Fanous.textSecondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                            .accessibilityLabel(l10n("safety.moreActions"))
                    }
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("watch-actions-menu")
                }
                WatchChannelRow(video: content.video, collections: collections, openVideo: openVideo)
                if let actions { WatchActionBar(video: content.video, actions: actions) }
                let description = content.video.displayDescription(l10n.language)
                if !description.isEmpty {
                    Text(description).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(FanousScale.spacingLg)
                        .fanousMaterial(.card) { .rounded($0.lg) }
                        .accessibilityIdentifier("watch-description")
                }
                if showsChapters, !content.chapters.isEmpty { ChapterList(chapters: content.chapters, seek: seek) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .alert(l10n("watch.linkCopied"), isPresented: $linkCopied) {
                Button(l10n("common.dismiss"), role: .cancel) {}
            }
            .sheet(item: $reporting) { subject in
                if let actions { ReportSheet(subject: subject, actions: actions) }
            }
            .sheet(isPresented: $confirmBlockChannel) {
                if let label = blockLabel {
                    ViewerBlockConfirmSheet(
                        title: l10n("safety.block.channelTitle", label),
                        message: l10n("safety.block.channelMessage")
                    ) {
                        blockStore.blockChannel(id: content.video.channelID, name: channelName ?? "")
                    }
                }
            }
        }

        /// The views under the title; the channel has its own row below it.
        private var metadata: String {
            let views = DisplayFormat.viewerViews(content.video.views, l10n)
            return DisplayFormat.meta([views], l10n.language)
        }
    }

    /// The chapters card: each row starts with its time (the leading edge, the right in Arabic) and seeks there.
    struct ChapterList: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.fanous) private var theme
        let chapters: [Chapter]
        let seek: (Chapter) -> Void

        private var widestStart: String {
            chapters.map { DisplayFormat.duration($0.startTime, l10n.language) }.max { $0.count < $1.count } ?? ""
        }

        var body: some View {
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                Text(l10n("watch.chapters")).fanousFont(.label).fontWeight(.bold).foregroundStyle(Fanous.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(Array(chapters.enumerated()), id: \.element.id) { index, chapter in
                        if index > 0 { Rectangle().fill(Fanous.divider).frame(height: 1).padding(.horizontal, 12) }
                        Button {
                            seek(chapter)
                        } label: {
                            HStack(spacing: FanousScale.spacingMd) {
                                // Every badge is as wide as the longest start time, so the titles form one column.
                                ZStack {
                                    Text(widestStart).hidden()
                                    Text(DisplayFormat.duration(chapter.startTime, l10n.language))
                                }
                                .fanousFont(.caption)
                                .monospacedDigit()
                                .fontWeight(.semibold)
                                .foregroundStyle(Fanous.link)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .fanousMaterial(.control) { .rounded($0.sm) }
                                Text(chapter.displayTitle(l10n.language)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(ChapterRowStyle())
                        .accessibilityIdentifier("chapter-\(chapter.id)")
                    }
                }
                .clipShape(FanousShape.rounded(theme.radius.lg))
                .fanousMaterial(.card) { .rounded($0.lg) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// A chapter row takes the hover material while pressed.
    private struct ChapterRowStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.background { if configuration.isPressed { FanousSurfaceKind(kind: .hover, shape: .rect) } }
        }
    }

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
        @State private var model: WatchViewModel
        @State private var listenMode = ListenModeManager()
        private let webBaseURL: URL
        private let siteOrigin: URL
        private let offlineDownloads: (any OfflineDownloadsServicing)?
        private let auth: (any AuthSessionProviding)?
        private let isKidsModeOverride: Bool
        private let openVideo: (String) -> Void

        /// `openVideo` shows another video's page, from "Up next".
        public init(
            videoID: String, catalog: any CatalogServicing, webBaseURL: URL, siteOrigin: URL? = nil,
            offlineDownloads: (any OfflineDownloadsServicing)? = nil, auth: (any AuthSessionProviding)? = nil,
            isKidsMode: Bool = false, openVideo: @escaping (String) -> Void = { _ in }
        ) {
            _model = State(initialValue: WatchViewModel(videoID: videoID, catalog: catalog))
            self.webBaseURL = webBaseURL
            self.siteOrigin = siteOrigin ?? webBaseURL
            self.offlineDownloads = offlineDownloads
            self.auth = auth
            self.isKidsModeOverride = isKidsMode
            self.openVideo = openVideo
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
                    ErrorStateView { Task { await model.load(language: l10n.language) } }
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
                await model.load(language: l10n.language, autoplay: !Self.opensOnPoster)
                await refreshListenContext()
            }
            .onChange(of: blocked, initial: true) { _, nowBlocked in
                if nowBlocked { model.holdBack() }
            }
            .onChange(of: model.isHeldBack && !blocked, initial: true) { _, isFree in
                if isFree { Task { await model.load(language: l10n.language, autoplay: !Self.opensOnPoster) } }
            }
            .onChange(of: effectiveKidsMode) { _, nowKidsMode in
                listenMode.setKidsMode(nowKidsMode, controller: model.player)
                if !nowKidsMode {
                    Task { await refreshListenContext() }
                }
            }
            .task(id: watchedVideoID) { await recordHistory() }
            .overlay(alignment: .bottom) { if let actions { ViewerActionToast(actions: actions) } }
            .onDisappear {
                listenMode.cancelSleepTimer()
                model.player.stop()
            }
            #if os(macOS)
                .focusable()
                .focusEffectDisabled()
                .onKeyPress(.space) {
                    model.player.togglePlayback()
                    return .handled
                }
                .onKeyPress(.leftArrow) { skip(isRightArrow: false) }
                .onKeyPress(.rightArrow) { skip(isRightArrow: true) }
            #endif
        }

        #if os(macOS)
            private func skip(isRightArrow: Bool) -> KeyPress.Result {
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
                collections: collections, openVideo: openVideo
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

        /// Saves the watch as the web does (`HistoryCadence`): when playback starts, every 30 seconds of playback, and
        /// the last position when the page closes. Nothing is saved for a guest; the server skips a paused history.
        private func recordHistory() async {
            guard let actions, case .loaded(let content) = model.state, content.video.isPlayable else { return }
            var cadence = HistoryCadence()
            var position = model.player.currentTime
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { break }
                position = model.player.currentTime
                if cadence.tick(time: position, isPlaying: model.player.isPlaying) {
                    await saveWatch(content.video, at: position, actions: actions)
                }
            }
            // The page closed and the player stopped: the last save runs on its own, at the last position read.
            if cadence.leaves() {
                let video = content.video
                Task { [position] in await saveWatch(video, at: position, actions: actions) }
            }
        }

        private func saveWatch(_ video: Video, at position: Double, actions: ViewerActions) async {
            guard actions.isSignedIn, !actions.isHidden(.history) else { return }
            let duration = video.durationSeconds ?? model.player.duration
            do {
                try await actions.library.recordWatch(
                    videoID: video.id, durationSeconds: duration, progressSeconds: position)
            } catch {
                if (error as? CoreError)?.hidesEntryPoint == true { await actions.failed(error, .history) }
                AUNLog.network.error("Watch history not saved: \(String(describing: error), privacy: .public)")
            }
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

        @ViewBuilder
        private func upNext(_ content: WatchContent) -> some View {
            if !content.upNext.isEmpty {
                UpNextSection(videos: content.upNext, collections: collections, openVideo: openVideo)
            }
        }

        private func singleColumn(_ content: WatchContent) -> some View {
            VStack(spacing: 0) {
                playerArea(content)
                    // The page scrolls under the player and its controls, which stay put: their bottom is the page's
                    // top edge (UITests FrameEdges).
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("watch-pinned-player")
                ScrollView {
                    VStack(spacing: FanousScale.spacingXl) {
                        details(content)
                        upNext(content)
                    }
                    .padding()
                }
            }
        }

        /// iPad in portrait: the player right under the header, then the details and "Up next", in one scrolling page.
        private func stacked(_ content: WatchContent) -> some View {
            ScrollView {
                VStack(spacing: FanousScale.spacingMd) {
                    playerArea(content)
                    VStack(spacing: FanousScale.spacingXl) {
                        details(content)
                        upNext(content)
                    }
                    .padding(.horizontal)
                }
                .padding(.bottom)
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
                ScrollView {
                    VStack(spacing: FanousScale.spacingXl) {
                        details(content, showsChapters: false)
                        upNext(content)
                    }
                    .padding()
                }
                .frame(width: 340)
            }
        }
    }
#endif
