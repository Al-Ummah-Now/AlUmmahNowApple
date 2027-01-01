import AUNCoreBridge
import AUNDesign
import SwiftUI

struct ViewerCollectionView: View {
    @Environment(\.l10n) private var l10n
    @Environment(ViewerActions.self) private var actions: ViewerActions?
    @Environment(\.channelLive) private var liveService
    @Environment(\.openViewerDestination) private var openDestination
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.viewerSubscriptions) private var subscriptions
    @Environment(\.viewerSubscriptionSession) private var session
    @State private var live: ChannelLiveModel?
    @State private var sections: [ViewerChannelSection] = []
    @State private var homeShelves: [ViewerChannelShelf: [ViewerCollectionEntry]] = [:]
    @State private var playlistDetails: ViewerPlaylistDetails?
    @State private var profile: ViewerChannelProfile?
    @State private var tab = "home"
    @State private var failed = false
    @State private var loading = true
    @State private var attempt = 0
    @State private var shelfAttempt = 0
    @State private var refreshes = 0
    @State private var shelfEntries: [ViewerCollectionEntry] = []
    @State private var shelfCursor: String?
    @State private var shelfLoading = true
    @State private var shelfFailed = false
    let id: String
    let title: String
    let playlist: Bool
    let service: any ViewerCollectionsServing
    let openVideo: (String) -> Void

    init(
        id: String, title: String, playlist: Bool, tab: String = "home", service: any ViewerCollectionsServing,
        openVideo: @escaping (String) -> Void
    ) {
        self.id = id
        self.title = title
        self.playlist = playlist
        self.service = service
        self.openVideo = openVideo
        _tab = State(initialValue: tab)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                #if os(tvOS)
                    // The page shows the channel's or playlist's name itself, once it is there.
                    if profile == nil, playlistDetails == nil, !title.isEmpty { TVPageTitle(title) }
                #endif
                if let profile {
                    if let cover = profile.coverUrl {
                        #if os(tvOS)
                            ThumbnailImage(url: cover, aspectRatio: 8 / 1)
                        #else
                            ThumbnailImage(url: cover, aspectRatio: 4 / 1)
                        #endif
                    }
                    HStack {
                        if let avatar = profile.avatarUrl {
                            ThumbnailImage(url: avatar, corners: 0, aspectRatio: 1)
                                .frame(width: 70, height: 70)
                                .clipShape(Circle())
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text(
                                profile.nameLocalized?.value(for: l10n.language, fallback: profile.name ?? title) ?? profile.name
                                    ?? title
                            )
                            .font(.title.bold())
                            if let handle = profile.handle, !handle.isEmpty {
                                Text(handle.hasPrefix("@") ? handle : "@" + handle)
                                    .font(.subheadline)
                                    .foregroundStyle(Fanous.textSecondary)
                            }
                            ViewerChannelSubscribeButton(id: id, profile: profile, service: service, showsCount: true)
                        }
                    }
                    liveNow
                    channelTabs
                }
                if tab == "live", let live {
                    ChannelLiveTab(
                        onAir: shown(live.onAir), upcoming: shown(live.upcoming), past: shown(live.past),
                        isLoadingMore: live.isLoadingMore,
                        loadMore: live.hasMorePast ? { Task { await live.loadMorePast() } } : nil, open: openLive)
                } else if tab == "posts" {
                    #if os(iOS) || os(macOS)
                        if let actions {
                            ChannelPostsView(channelID: id, actions: actions, refresh: refreshes, openVideo: openVideo)
                        }
                    #endif
                } else if tab == "about", let profile {
                    let description =
                        profile.descriptionLocalized?.value(for: l10n.language, fallback: profile.description ?? "")
                        ?? profile.description ?? ""
                    Text(description.isEmpty ? l10n("viewer.channel.emptyAbout") : description)
                } else if let shelf = ViewerChannelShelf(rawValue: tab) {
                    shelfContent(shelf)
                } else if loading {
                    ProgressView()
                } else if failed {
                    Button(l10n("common.retry")) { attempt += 1 }
                } else if !playlist && shownSections.isEmpty {
                    if homeShelves.values.allSatisfy(\.isEmpty) {
                        Text(l10n("viewer.channel.emptyShelf"))
                    }
                    ForEach(ViewerChannelShelf.allCases, id: \.rawValue) { shelf in
                        if let entries = homeShelves[shelf], !entries.isEmpty {
                            Section(l10n("viewer.channel.tab." + shelf.rawValue)) {
                                if shelf == .playlists { nested(entries, playlist: true) } else { cards(entries, of: shelf) }
                            }
                        }
                    }
                }
                if let playlistDetails {
                    let playlistTitle =
                        playlistDetails.titleLocalized?.value(
                            for: l10n.language, fallback: playlistDetails.title ?? title) ?? playlistDetails.title ?? title
                    let owner =
                        playlistDetails.channelNameLocalized?.value(
                            for: l10n.language, fallback: playlistDetails.channelName ?? "") ?? playlistDetails.channelName
                    LazyVStack(alignment: .leading, spacing: 12) {
                        Text(playlistTitle).font(.title.bold())
                        if let owner, !owner.isEmpty {
                            Text(owner).foregroundStyle(Fanous.textMuted)
                        }
                        Text(l10n("viewer.playlist.videoCount", DisplayFormat.number(playlistDetails.count, l10n.language)))
                            .foregroundStyle(Fanous.textMuted)
                        if playlistDetails.queue.isEmpty {
                            Text(l10n("viewer.playlist.empty"))
                        } else {
                            NavigationLink {
                                ViewerPlaylistPlayer(title: playlistTitle, queue: playlistDetails.queue, catalog: service)
                            } label: {
                                Label(l10n("viewer.playlist.playAll"), systemImage: "play.fill")
                            }
                            .buttonStyle(FanousButtonStyle(.primary, size: .tenFoot))
                            .accessibilityIdentifier("viewer-playlist-play-all")
                        }
                        #if os(tvOS)
                            videoButtons(playlistDetails.videoItems, source: .list)
                        #else
                            ForEach(Array(playlistDetails.videoItems.enumerated()), id: \.offset) { offset, entry in
                                Button {
                                    open(entry.video, in: playlistDetails.videoItems, source: .list)
                                } label: {
                                    HStack(spacing: 12) {
                                        Text(DisplayFormat.number(offset + 1, l10n.language)).monospacedDigit()
                                        ThumbnailImage(url: entry.thumbnailUrl).frame(maxWidth: 150)
                                        VStack(alignment: .leading) {
                                            Text(entry.label(l10n.language)).font(.headline)
                                            let credits = entry.video.credits(l10n.language)
                                            if !credits.isEmpty {
                                                CardCredit(channels: credits).foregroundStyle(Fanous.textMuted)
                                            } else if let channel = entry.video.displayChannelName(l10n.language) {
                                                Text(channel).foregroundStyle(Fanous.textMuted)
                                            }
                                            VideoStatsText(video: entry.video)
                                                .font(.subheadline).foregroundStyle(Fanous.textMuted).lineLimit(1)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("video-card-\(entry.id)")
                            }
                        #endif
                    }
                }
                ForEach(tab == "home" ? shownSections : []) { section in
                    if let content = section.populatedContent {
                        if section.isCollaborations {
                            Section(section.heading(l10n, fallback: title)) {
                                collaborations(ViewerBlockStore.shared.filterCollaborations(section.collaborations))
                            }
                        } else {
                            Section(section.heading(l10n, fallback: title)) {
                                videoButtons([content.spotlight?.trailer ?? content.spotlight?.returning].compactMap { $0 })
                                cards(content.videos ?? [], of: section.type == "shorts" ? .shorts : .videos)
                                    #if os(tvOS)
                                        .padding(.bottom, 24)
                                    #endif
                                nested(content.playlists ?? content.playlist.map { [$0] } ?? [], playlist: true)
                                nested(content.channels ?? [], playlist: false)
                                LiveStreamGrid(streams: shown(content.streams ?? []), open: openLive)
                                postCards(content.posts ?? [])
                            }
                        }
                    }
                }
            }
            .padding()
        }
        .fanousPage()
        .barTitle(title.isEmpty ? channelName : title)
        #if os(iOS) || os(macOS)
            .fanousHeaderBar()
        #endif
        .refreshable { await refresh() }
        .task(id: attempt) { await loadPage() }
        .task(id: session.viewerID) { await visited() }
        // Ends when the page is covered or the app goes to the background, and reads again on the way back.
        .task(id: scenePhase == .background) {
            guard !playlist, scenePhase != .background, let liveService else { return }
            let model = live ?? ChannelLiveModel(channelID: id, live: liveService)
            live = model
            await model.follow()
        }
        .task(id: live?.onAir.map(\.id)) {
            if let live, live.hasReadOnAir { await liveChanged(live.onAir.map(\.id)) }
        }
        // The viewer blocked the last channel the sections had something of
        .task(id: shownSections.isEmpty) {
            if shownSections.isEmpty, !sections.isEmpty, homeShelves.isEmpty, !loading { try? await loadChannelHomeShelves() }
        }
        .onChange(of: hasLiveTab) { _, has in
            if !has, tab == "live" { selectTab("home") }
        }
        .task(id: ShelfRequest(tab: tab, attempt: shelfAttempt)) {
            if let shelf = ViewerChannelShelf(rawValue: tab) { await loadShelf(shelf) }
        }
    }

    /// The viewer's visit, so the channel's videos so far are no longer new. The mark goes at once; the server hears of it
    /// too, and when it does not, the mark is back the next time the channels are read.
    private func visited() async {
        guard !playlist, session.viewerID != nil else { return }
        SubscriptionChanges.shared.tell(.visited(id))
        try? await subscriptions.feed?.markVisited(channelID: id)
    }

    private func loadPage() async {
        // A page that is there stays while it is read again, and when that fails.
        let isThere = playlist ? playlistDetails != nil : profile != nil && !failed
        loading = !isThere
        failed = false
        do {
            if playlist {
                playlistDetails = try await service.viewerPlaylist(id: id)
            } else {
                async let channel = service.channelProfile(id: id)
                async let layout = try? service.channelSections(id: id)
                profile = try await channel
                sections = await layout ?? []
                if shownSections.isEmpty { try await loadChannelHomeShelves() }
            }
        } catch { if !Task.isCancelled { failed = !isThere } }
        loading = false
    }

    /// Pull to refresh: the page, what is live, and the open tab.
    private func refresh() async {
        async let page: Void = loadPage()
        async let streams: Void? = live?.load()
        if tab == "posts" { refreshes += 1 }
        if let shelf = ViewerChannelShelf(rawValue: tab) {
            shelfCursor = nil
            await loadShelf(shelf, replacing: true)
        }
        _ = await (page, streams)
    }

    private func shown(_ streams: [LiveStream]) -> [LiveStream] { ViewerBlockStore.shared.filterLiveStreams(streams) }

    private var hasLiveTab: Bool {
        guard let live else { return false }
        return !shown(live.onAir + live.upcoming + live.past).isEmpty
    }

    /// The streams on air that the creator's own sections show on the open tab: the page shows each once.
    private var liveInSections: Set<String> {
        guard tab == "home" else { return [] }
        return Set(sections.flatMap { $0.populatedContent?.streams ?? [] }.filter { $0.status == .live }.map(\.id))
    }

    /// What is on air changed: the sections that list live streams are read again.
    private func liveChanged(_ ids: [String]) async {
        let listed = sections.filter { $0.type == "live_streams" }.flatMap { $0.populatedContent?.streams ?? [] }
        guard !listed.isEmpty, Set(listed.filter { $0.status == .live }.map(\.id)) != Set(ids) else { return }
        await loadPage()
    }

    @ViewBuilder private func postCards(_ posts: [ViewerSectionPost]) -> some View {
        if !posts.isEmpty {
            #if os(iOS) || os(macOS)
                let isOff = actions?.isHidden(.community) == true
            #else
                let isOff = false
            #endif
            if !isOff {
                ViewerPosterGrid {
                    ForEach(posts) { post in
                        NavigationLink {
                            ChannelPostPage(
                                postID: post.id, channelID: post.channelId ?? id, post: post, openVideo: openVideo)
                        } label: {
                            SectionPostCard(post: post)
                        }
                        #if os(tvOS)
                            .buttonStyle(.card)
                        #else
                            .buttonStyle(.plain)
                        #endif
                        .accessibilityIdentifier("section-post-\(post.id)")
                    }
                }
            }
        }
    }

    private func openLive(_ stream: LiveStream) { openDestination?(.live(stream.id)) }

    /// The channel is live: above the tabs, on each of them but Live, which begins with the same stream.
    @ViewBuilder private var liveNow: some View {
        if let live {
            if tab != "live" {
                ForEach(shown(live.onAir).filter { !liveInSections.contains($0.id) }) { stream in
                    ChannelLiveCard(stream: stream) { openLive(stream) }
                }
            }
            if live.hasFailed {
                HStack(spacing: 12) {
                    Text(l10n("viewer.channel.live.error")).foregroundStyle(Fanous.textSecondary)
                    Button(l10n("common.retry")) { Task { await live.load() } }
                        .accessibilityIdentifier("channel-live-retry")
                }
                .accessibilityElement(children: .contain)
            }
        }
    }

    /// The channel's tabs, without a shelf the channel is known to have nothing on. Posts, the channel's community
    /// posts, are there where the app has the viewer's actions and the server has community posts on.
    private var channelTabKeys: [String] {
        var keys = ["home", "live", "videos", "shorts", "playlists"].filter { key in
            if key == "live" { return hasLiveTab }
            guard let shelf = ViewerChannelShelf(rawValue: key), let entries = homeShelves[shelf] else { return true }
            return !entries.isEmpty
        }
        #if os(iOS) || os(macOS)
            if let actions, !actions.isHidden(.community) { keys.append("posts") }
        #endif
        return keys + ["about"]
    }

    @ViewBuilder private var channelTabs: some View {
        #if os(iOS)
            // One row that never wraps or cuts a tab: as many tabs as fit, in order, and the rest in a More menu.
            let keys = channelTabKeys
            ViewThatFits(in: .horizontal) {
                ForEach(Array(stride(from: keys.count, through: 1, by: -1)), id: \.self) { shown in
                    HStack(spacing: 6) {
                        channelTabButtons(Array(keys.prefix(shown)))
                        if shown < keys.count { channelTabMore(Array(keys.dropFirst(shown))) }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
            .controlSize(.small)
        #else
            ScrollView(.horizontal) {
                HStack { channelTabButtons(channelTabKeys) }
            }
        #endif
    }

    private func selectTab(_ key: String) {
        guard tab != key else { return }
        shelfEntries = []
        shelfCursor = nil
        shelfFailed = false
        shelfLoading = true
        tab = key
    }

    private func channelTabLabel(_ text: String, selected: Bool) -> some View {
        Text(text)
            #if os(iOS)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            #endif
            .fontWeight(selected ? .semibold : .regular)
            .padding(.vertical, 4)
            .overlay(alignment: .bottom) {
                if selected { Capsule().fill(Fanous.primary).frame(height: 2) }
            }
    }

    private func channelTabButtons(_ keys: [String]) -> some View {
        ForEach(keys, id: \.self) { key in
            Button {
                selectTab(key)
            } label: {
                channelTabLabel(l10n("viewer.channel.tab." + key), selected: tab == key)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("viewer-channel-tab-" + key)
            .accessibilityAddTraits(tab == key ? .isSelected : [])
        }
    }

    #if os(iOS)
        /// The tabs that did not fit. While one of them is open, the menu takes its name and the selected underline.
        private func channelTabMore(_ keys: [String]) -> some View {
            let open = keys.contains(tab)
            return Menu {
                ForEach(keys, id: \.self) { key in
                    Button {
                        selectTab(key)
                    } label: {
                        if tab == key {
                            Label(l10n("viewer.channel.tab." + key), systemImage: "checkmark")
                        } else {
                            Text(l10n("viewer.channel.tab." + key))
                        }
                    }
                    .accessibilityIdentifier("viewer-channel-tab-" + key)
                }
            } label: {
                HStack(spacing: 4) {
                    channelTabLabel(l10n(open ? "viewer.channel.tab." + tab : "viewer.channel.tab.more"), selected: open)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).accessibilityHidden(true)
                }
            }
            .menuStyle(.button)
            .buttonStyle(.bordered)
            .accessibilityIdentifier("viewer-channel-tab-more")
            .accessibilityAddTraits(open ? .isSelected : [])
        }
    #endif

}

/// The page's shelves and sections.
extension ViewerCollectionView {
    private func loadChannelHomeShelves() async throws {
        let service = service
        let id = id
        let pages = await withTaskGroup(of: (ViewerChannelShelf, ViewerChannelPage?).self) { group in
            for shelf in ViewerChannelShelf.allCases {
                group.addTask {
                    let page = try? await service.channelPage(id: id, shelf: shelf, cursor: nil)
                    return (shelf, page)
                }
            }
            var pages: [ViewerChannelShelf: [ViewerCollectionEntry]] = [:]
            for await (shelf, page) in group { pages[shelf] = page.map { Array($0.data.prefix(6)) } }
            return pages
        }
        try Task.checkCancellation()
        guard !pages.isEmpty else { throw CoreError.notFound }
        homeShelves = pages
    }

    private struct ShelfRequest: Equatable {
        let tab: String
        let attempt: Int
    }

    @ViewBuilder private func shelfContent(_ shelf: ViewerChannelShelf) -> some View {
        if shelf == .playlists {
            nested(shelfEntries, playlist: true)
        } else if shelf == .shorts {
            shortCards(shelfEntries, source: .channel(id: id, rest: .init(after: shelfCursor)))
        } else if !shelfEntries.isEmpty {
            videoButtons(shelfEntries)
        }
        if shelfLoading {
            ProgressView()
        } else if shelfFailed {
            Button(l10n("common.retry")) { shelfAttempt += 1 }
        } else if let shelfCursor, !shelfCursor.isEmpty {
            Button(l10n("playlistSuggest.loadMore")) { shelfAttempt += 1 }
        } else if shelfEntries.isEmpty {
            Text(l10n("viewer.channel.emptyShelf"))
        }
    }

    @MainActor private func loadShelf(_ shelf: ViewerChannelShelf, replacing: Bool = false) async {
        let cursor = shelfCursor
        shelfLoading = true
        shelfFailed = false
        do {
            let page = try await service.channelPage(id: id, shelf: shelf, cursor: cursor)
            try Task.checkCancellation()
            if replacing { shelfEntries = [] }
            var ids = Set(shelfEntries.map(\.id))
            shelfEntries.append(contentsOf: page.data.filter { ids.insert($0.id).inserted })
            shelfCursor = page.cursor == cursor ? nil : page.cursor
        } catch {
            guard !Task.isCancelled else { return }
            shelfFailed = true
        }
        shelfLoading = false
    }

    /// The channel's name, for a page opened by id (a link or the watch page) without a title.
    /// The creator's sections with something in them for this viewer.
    private var shownSections: [ViewerChannelSection] {
        #if os(iOS) || os(macOS)
            ViewerBlockStore.shared.filterSections(sections, hidesPosts: actions?.isHidden(.community) == true)
        #else
            ViewerBlockStore.shared.filterSections(sections)
        #endif
    }

    private var channelName: String {
        guard let profile else { return "" }
        return profile.nameLocalized?.value(for: l10n.language, fallback: profile.name ?? "") ?? profile.name ?? ""
    }

    /// Opens a video. A Short goes on through the list's other Shorts first.
    private func open(_ video: Video, in entries: [ViewerCollectionEntry], source: ShortsQueue.Source) {
        let shorts = entries.map(\.video).filter { $0.isShort || $0.id == video.id }
        if video.isShort, let openDestination, let queue = ShortsQueue(shorts, openedID: video.id, source: source) {
            openDestination(.short(queue))
        } else {
            openVideo(video.id)
        }
    }

    @ViewBuilder private func cards(_ entries: [ViewerCollectionEntry], of shelf: ViewerChannelShelf) -> some View {
        if shelf == .shorts { shortCards(entries) } else { videoButtons(entries) }
    }

    /// A channel's Shorts as tall cards.
    @ViewBuilder private func shortCards(_ entries: [ViewerCollectionEntry], source: ShortsQueue.Source? = nil) -> some View {
        if !entries.isEmpty {
            ShortsGrid(
                videos: ViewerBlockStore.shared.filterVideos(entries.map(\.video)),
                source: source ?? .channel(id: id, rest: .unread))
        }
    }

    @ViewBuilder private func videoButtons(
        _ entries: [ViewerCollectionEntry], source: ShortsQueue.Source? = nil
    ) -> some View {
        // An empty grid would still leave its space between a section's title and its cards.
        if !entries.isEmpty {
            ViewerPosterGrid {
                ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                    ViewerPosterButton(video: entry.video) {
                        openVideo(entry.id)
                    } openShort: { video in
                        open(video, in: entries, source: source ?? .channel(id: id, rest: .unread))
                    }
                }
            }
        }
    }

    /// Videos and recordings of other channels in one row, the newest first. Each card names its own channel.
    private func collaborations(_ items: [ViewerCollaboration]) -> some View {
        ViewerPosterGrid {
            ForEach(items) { item in
                switch item {
                case .video(let entry):
                    ViewerPosterButton(video: entry.video, matchesLiveCards: true) { openVideo(entry.id) }
                case .stream(let stream): LiveStreamButton(stream: stream, showsChannel: true) { openLive(stream) }
                }
            }
        }
        #if os(tvOS)
            .padding(.bottom, 24)
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("channel-collaborations")
    }

    @ViewBuilder private func nested(_ entries: [ViewerCollectionEntry], playlist: Bool) -> some View {
        if !entries.isEmpty {
            ViewerPosterGrid {
                ForEach(entries) { entry in
                    let label = entry.label(l10n.language)
                    NavigationLink {
                        ViewerCollectionView(
                            id: entry.id, title: label, playlist: playlist, service: service,
                            openVideo: openVideo)
                    } label: {
                        ViewerCollectionPoster(
                            title: label, thumbnail: entry.collectionArtwork,
                            icon: playlist ? "list.bullet.rectangle" : "person.crop.circle", roundArtwork: !playlist)
                    }
                    #if os(tvOS)
                        .buttonStyle(.card)
                    #else
                        .buttonStyle(.plain)
                    #endif
                    .accessibilityIdentifier("viewer-collection-card-\(entry.id)")
                }
            }
        }
    }
}
