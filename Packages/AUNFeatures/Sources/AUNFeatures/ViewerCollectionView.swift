import AUNCoreBridge
import AUNDesign
import SwiftUI

struct ViewerCollectionView: View {
    @Environment(\.l10n) private var l10n
    @Environment(ViewerActions.self) private var actions: ViewerActions?
    @State private var sections: [ViewerChannelSection] = []
    @State private var homeShelves: [ViewerChannelShelf: [ViewerCollectionEntry]] = [:]
    @State private var playlistDetails: ViewerPlaylistDetails?
    @State private var profile: ViewerChannelProfile?
    @State private var tab = "home"
    @State private var failed = false
    @State private var loading = true
    @State private var attempt = 0
    @State private var shelfAttempt = 0
    @State private var shelfEntries: [ViewerCollectionEntry] = []
    @State private var shelfCursor: String?
    @State private var shelfLoading = true
    @State private var shelfFailed = false
    let id: String
    let title: String
    let playlist: Bool
    let service: any ViewerCollectionsServing
    let openVideo: (String) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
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
                    channelTabs
                }
                if tab == "posts" {
                    #if os(iOS) || os(macOS)
                        if let actions { ChannelPostsView(channelID: id, actions: actions, openVideo: openVideo) }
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
                } else if !playlist && sections.isEmpty {
                    if homeShelves.values.allSatisfy(\.isEmpty) {
                        Text(l10n("viewer.channel.emptyShelf"))
                    }
                    ForEach(ViewerChannelShelf.allCases, id: \.rawValue) { shelf in
                        if let entries = homeShelves[shelf], !entries.isEmpty {
                            Section(l10n("viewer.channel.tab." + shelf.rawValue)) {
                                if shelf == .playlists { nested(entries, playlist: true) } else { videoButtons(entries) }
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
                            videoButtons(playlistDetails.videoItems)
                        #else
                            ForEach(Array(playlistDetails.videoItems.enumerated()), id: \.offset) { offset, entry in
                                Button {
                                    openVideo(entry.id)
                                } label: {
                                    HStack(spacing: 12) {
                                        Text(DisplayFormat.number(offset + 1, l10n.language)).monospacedDigit()
                                        ThumbnailImage(url: entry.thumbnailUrl).frame(maxWidth: 150)
                                        VStack(alignment: .leading) {
                                            Text(entry.label(l10n.language)).font(.headline)
                                            if let channel = entry.video.displayChannelName(l10n.language) {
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
                ForEach(tab == "home" ? sections : []) { section in
                    if let content = section.populatedContent, section.isEmpty != true {
                        Section(sectionTitle(section)) {
                            videoButtons([content.spotlight?.trailer ?? content.spotlight?.returning].compactMap { $0 })
                            videoButtons(content.videos ?? [])
                                #if os(tvOS)
                                    .padding(.bottom, 24)
                                #endif
                            nested(content.playlists ?? content.playlist.map { [$0] } ?? [], playlist: true)
                            nested(content.channels ?? [], playlist: false)
                            ForEach(content.posts ?? []) { Text($0.label(l10n.language)) }
                            ForEach(content.streams ?? []) { Text($0.label(l10n.language)) }
                        }
                    }
                }
            }
            .padding()
        }
        .fanousPage()
        .navigationTitle(title.isEmpty ? channelName : title)
        #if os(iOS) || os(macOS)
            .fanousHeaderBar()
        #endif
        .task(id: attempt) {
            loading = true
            failed = false
            do {
                if playlist {
                    playlistDetails = try await service.viewerPlaylist(id: id)
                } else {
                    async let channel = service.channelProfile(id: id)
                    async let layout = try? service.channelSections(id: id)
                    profile = try await channel
                    sections = await (layout ?? []).filter { $0.isEmpty != true && $0.populatedContent != nil }
                    if sections.isEmpty { try await loadChannelHomeShelves() }
                }
            } catch { if !Task.isCancelled { failed = true } }
            loading = false
        }
        .task(id: ShelfRequest(tab: tab, attempt: shelfAttempt)) {
            if let shelf = ViewerChannelShelf(rawValue: tab) { await loadShelf(shelf) }
        }
    }

    /// The channel's tabs, without a shelf the channel is known to have nothing on. Posts, the channel's community
    /// posts, are there where the app has the viewer's actions and the server has community posts on.
    private var channelTabKeys: [String] {
        var keys = ["home", "videos", "shorts", "playlists"].filter { key in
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

    @MainActor private func loadShelf(_ shelf: ViewerChannelShelf) async {
        let cursor = shelfCursor
        shelfLoading = true
        shelfFailed = false
        do {
            let page = try await service.channelPage(id: id, shelf: shelf, cursor: cursor)
            try Task.checkCancellation()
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
    private var channelName: String {
        guard let profile else { return "" }
        return profile.nameLocalized?.value(for: l10n.language, fallback: profile.name ?? "") ?? profile.name ?? ""
    }

    private func sectionTitle(_ section: ViewerChannelSection) -> String {
        if let custom = section.title?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty,
            custom != section.type + " section"
        {
            return custom
        }
        switch section.type {
        case "channel_spotlight", "featured_videos", "recent_uploads", "popular_uploads", "shorts", "live_streams",
            "liked_videos", "single_playlist", "multiple_playlists", "created_playlists", "featured_channels",
            "subscribed_channels", "community_posts":
            return l10n("viewer.channelSection." + section.type)
        default: return title
        }
    }

    private func videoButtons(_ entries: [ViewerCollectionEntry]) -> some View {
        ViewerPosterGrid {
            ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                ViewerPosterButton(video: entry.video) { openVideo(entry.id) }
            }
        }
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

/// A channel's page opened by id: from the watch page's channel row, a post, or a channel link.
struct ViewerChannelScreen: View {
    let id: String
    let core: CoreBridge
    let openVideo: (String) -> Void

    var body: some View {
        if let service = core.catalog as? any ViewerCollectionsServing {
            ViewerCollectionView(id: id, title: "", playlist: false, service: service, openVideo: openVideo)
        }
    }
}
