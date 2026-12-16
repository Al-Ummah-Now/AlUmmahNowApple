import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Studio › Playlists: the channel's playlists, the Suggested banner (AUN-PLAYLIST-SUGGEST) and, per playlist,
/// Choose videos with its Suggested row.
struct StudioPlaylistsView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    let session: StudioSession
    let channelID: String
    @State private var playlists: [StudioPlaylist]?
    @State private var failed = false
    @State private var openCount: Int?
    @State private var path: [Destination] = []

    enum Destination: Hashable {
        case suggested
        case playlist(StudioPlaylist)
    }

    private var service: (any PlaylistSuggestServicing)? {
        guard session.showsPlaylistSuggestions, let account = session.account?.id else { return nil }
        return session.services.playlistSuggestions?(account)
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                    if service != nil { banner }
                    list
                }
                .padding(FanousScale.spacingLg)
                .frame(maxWidth: 1000, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .fanousPage()
            .navigationTitle(text("playlists"))
            .fanousHeaderBar()
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .sheetCloseButton(text("close"), id: "playlists.close") { dismiss() }
            .task { await load() }
            .navigationDestination(for: Destination.self) { destination in
                switch destination {
                case .suggested:
                    if let service {
                        PlaylistSuggestionsView(
                            model: PlaylistSuggestionsModel(
                                service: service, channelID: channelID,
                                onFeatureOff: { await session.playlistSuggestionsFeatureOff() }),
                            showsClose: false
                        ) { created in
                            path = [
                                .playlist(
                                    StudioPlaylist(
                                        id: created.id, title: created.title.en ?? created.title.ar ?? "",
                                        titleLocalized: created.title))
                            ]
                        }
                    }
                case .playlist(let playlist):
                    PlaylistChooseVideosView(session: session, channelID: channelID, playlist: playlist)
                }
            }
        }
        .onChange(of: path) { _, path in if path.isEmpty { Task { await load() } } }
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
    }

    /// "3 suggested playlists · Review", or a plain link to the page while none are open.
    private var banner: some View {
        Button {
            path.append(.suggested)
        } label: {
            HStack(spacing: FanousScale.spacingSm) {
                Image(systemName: "sparkles").foregroundStyle(Fanous.accent).accessibilityHidden(true)
                Text(bannerText)
                    .fanousFont(.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(Fanous.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text(l10n("playlistSuggest.review"))
                    .fanousFont(.label)
                    .foregroundStyle(Fanous.link)
                Image(systemName: l10n.language.isRTL ? "chevron.left" : "chevron.right")
                    .foregroundStyle(Fanous.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(FanousScale.spacingMd)
            .fanousMaterial(.card) { .rounded($0.lg) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("playlists.suggested")
    }

    private var bannerText: String {
        guard let openCount, openCount > 0 else { return l10n("playlistSuggest.title") }
        if openCount == 1 { return l10n("playlistSuggest.banner.one") }
        return l10n("playlistSuggest.banner.other", DisplayFormat.count(openCount, l10n.language))
    }

    @ViewBuilder private var list: some View {
        if failed {
            ErrorStateView { Task { await load() } }
        } else if let playlists {
            if playlists.isEmpty {
                EmptyStateView(title: l10n("studio.upload.noPlaylists"), message: l10n("studio.playlists.emptyMessage"))
            }
            ForEach(playlists) { playlist in
                HStack(spacing: FanousScale.spacingSm) {
                    row(playlist)
                    #if !os(tvOS)
                        if let url = StudioShareLinks.playlist(
                            playlist, environment: session.environment, language: l10n.language)
                        {
                            ShareLink(item: url) {
                                Image(systemName: "square.and.arrow.up")
                                    .foregroundStyle(Fanous.accent)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(l10n("studio.playlists.share", playlist.displayTitle(l10n.language)))
                            .accessibilityIdentifier("playlists.share.\(playlist.id)")
                        } else {
                            // The same room as a Share button, so every row is as wide.
                            Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
                        }
                    #endif
                }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity)
        }
    }

    private func row(_ playlist: StudioPlaylist) -> some View {
        Button {
            path.append(.playlist(playlist))
        } label: {
            HStack(spacing: FanousScale.spacingSm) {
                Image(systemName: playlist.isPublic ? "list.bullet" : "lock")
                    .foregroundStyle(Fanous.textSecondary)
                    .accessibilityHidden(true)
                Text(verbatim: playlist.displayTitle(l10n.language))
                    .fanousFont(.body)
                    .foregroundStyle(Fanous.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: l10n.language.isRTL ? "chevron.left" : "chevron.right")
                    .foregroundStyle(Fanous.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(FanousScale.spacingMd)
            .fanousMaterial(.raised) { .rounded($0.md) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("playlists.row.\(playlist.id)")
    }

    private func load() async {
        failed = false
        async let count: Void = loadCount()
        do {
            playlists = try await session.services.studio.playlists(channelID: channelID, accountID: session.account?.id)
        } catch {
            failed = !Task.isCancelled
        }
        await count
    }

    private func loadCount() async {
        guard let service else { return }
        openCount = try? await service.suggestions(channelID: channelID, status: .open, cursor: nil).items.count
    }

    fileprivate static func plainTitle(_ title: String) -> LocalizedText {
        let arabic = title.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
        return arabic ? LocalizedText(ar: title) : LocalizedText(en: title)
    }

    private func text(_ key: String) -> String { l10n("playlistSuggest." + key) }
}

/// Choose videos for one playlist: the Suggested row first, then the channel's videos, newest first. Videos are added
/// in the order they were ticked.
struct PlaylistChooseVideosView: View {
    @Environment(\.l10n) private var l10n
    let session: StudioSession
    let channelID: String
    let playlist: StudioPlaylist
    @State private var suggested: SuggestedVideosModel?
    @State private var videos: [StudioVideo] = []
    @State private var cursor: String?
    @State private var loadFailed = false
    @State private var picked: [String] = []
    @State private var adding = false
    @State private var message: (key: String, values: [String])?

    /// The channel's videos' heading (`-AUNScrollTo playlist-videos`): the iPhone review frame starts there, so its
    /// rows end whole at the Add bar instead of under it.
    private static let videosSection = "playlist-videos"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                    Text(text("chooseHelp")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let suggested {
                        SuggestedVideosSection(model: suggested, selected: Set(picked)) { toggle($0.id) }
                    }
                    Text(text("yourVideos")).fanousFont(.label).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                        .scrollSection(Self.videosSection)
                    channelVideos
                    ScrollTargetRoom(among: [Self.videosSection])
                }
                .padding(FanousScale.spacingLg)
                .frame(maxWidth: 1000, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            // After the Suggested rows are in too: they sit above the heading and would push it down after the scroll.
            .scrollsToRequestedSection(
                proxy, among: [Self.videosSection], ready: !videos.isEmpty && suggested?.isEmpty != true)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .fanousPage()
        .navigationTitle(playlist.displayTitle(l10n.language))
        .fanousHeaderBar()
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        #if os(iOS)
            .toolbar {
                if let shareURL {
                    ToolbarItem(placement: .primaryAction) { shareLink(shareURL) }
                }
            }
        #endif
        .task {
            if session.showsPlaylistSuggestions, let account = session.account?.id,
                let service = session.services.playlistSuggestions?(account), suggested == nil
            {
                suggested = SuggestedVideosModel(service: service, channelID: channelID, playlistID: playlist.id)
            }
            if videos.isEmpty { await loadVideos() }
        }
    }

    @ViewBuilder private var channelVideos: some View {
        if loadFailed {
            ErrorStateView { Task { await loadVideos() } }
        } else if videos.isEmpty {
            Text(text("noVideos")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
        } else {
            LazyVStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                ForEach(videos) { video in
                    SuggestionMemberRow(
                        member: Self.member(video), ticked: picked.contains(video.id), number: nil, detail: nil
                    ) { toggle(video.id) }
                }
                if cursor != nil {
                    Button(text("loadMore")) { Task { await loadVideos(more: true) } }
                        .buttonStyle(FanousButtonStyle(.secondary))
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    @ViewBuilder private var bottomBar: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            if let message {
                Text(l10n(message.key, message.values.first ?? ""))
                    .fanousFont(.caption)
                    .foregroundStyle(message.key == "playlistSuggest.addFailed" ? Fanous.errorText : Fanous.successText)
                    .accessibilityIdentifier("playlists.message")
            }
            HStack(spacing: FanousScale.spacingSm) {
                // A Mac sheet draws no primary-action toolbar item, so Share sits here, opposite Add.
                #if os(macOS)
                    if let shareURL { shareLink(shareURL).buttonStyle(FanousButtonStyle(.secondary)) }
                #endif
                Button(l10n("playlistSuggest.addSelected", DisplayFormat.number(picked.count, l10n.language))) {
                    Task { await add() }
                }
                .buttonStyle(FanousButtonStyle(.primary))
                .disabled(picked.isEmpty || adding)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityIdentifier("playlists.add")
            }
        }
        .padding(.horizontal, FanousScale.spacingLg)
        .padding(.vertical, FanousScale.spacingSm)
        .background(Fanous.surfaceRaised)
    }

    /// The link the web's playlist Share copies; nil while the playlist is private.
    private var shareURL: URL? {
        StudioShareLinks.playlist(playlist, environment: session.environment, language: l10n.language)
    }

    #if !os(tvOS)
        private func shareLink(_ url: URL) -> some View {
            ShareLink(item: url) { Label(l10n("common.share"), systemImage: "square.and.arrow.up") }
                .accessibilityIdentifier("playlist.share")
        }
    #endif

    private func toggle(_ id: String) {
        if let index = picked.firstIndex(of: id) { picked.remove(at: index) } else { picked.append(id) }
        message = nil
    }

    private func add() async {
        adding = true
        defer { adding = false }
        do {
            try await session.services.studio.addToPlaylist(
                playlist.id, videoIDs: picked, channelID: channelID, accountID: session.account?.id)
            picked = []
            message = ("playlistSuggest.added", [playlist.displayTitle(l10n.language)])
            if let current = suggested {
                // The playlist changed, so its next and missing videos did too.
                suggested = SuggestedVideosModel(service: current.service, channelID: channelID, playlistID: playlist.id)
            }
        } catch {
            message = ("playlistSuggest.addFailed", [])
        }
    }

    private func loadVideos(more: Bool = false) async {
        loadFailed = false
        do {
            let page = try await session.services.studio.content(
                channelID: channelID, query: ContentQuery(status: .published, limit: 30), cursor: more ? cursor : nil,
                accountID: session.account?.id)
            videos = more ? videos + page.items.filter { item in !videos.contains { $0.id == item.id } } : page.items
            cursor = page.cursor
        } catch {
            loadFailed = !Task.isCancelled
        }
    }

    static func member(_ video: StudioVideo) -> SuggestionMember {
        SuggestionMember(
            id: video.id, title: video.titleLocalized ?? StudioPlaylistsView.plainTitle(video.title),
            thumbnailURL: video.thumbnailURL,
            durationSeconds: video.durationSeconds, number: nil, visibility: video.isPublic ? .public : .private,
            isDraft: video.isDraft, scheduledPublishAt: video.scheduledPublishDate)
    }

    private func text(_ key: String) -> String { l10n("playlistSuggest." + key) }
}

/// The buttons above Content's list: Playlists (with Suggested playlists inside) and Duplicates.
struct ContentToolsBar: View {
    @Environment(\.l10n) private var l10n
    let session: StudioSession
    @Binding var showPlaylists: Bool
    @Binding var showDuplicates: Bool

    var body: some View {
        HStack(spacing: FanousScale.spacingSm) {
            if session.channel?.can("playlist.manage") == true {
                Button(l10n("playlistSuggest.playlists")) { showPlaylists = true }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("content-playlists")
            }
            if session.shows(.studioDuplicates), session.services.duplicates != nil {
                Button(l10n("duplicates.title")) { showDuplicates = true }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("content-duplicates")
            }
        }
        .padding(.bottom, FanousScale.spacingSm)
    }
}

extension ContentView {
    /// Studio › Playlists for the account the Content model belongs to.
    @ViewBuilder func playlistsScreen(_ model: ContentModel) -> some View {
        if let owner = model.accountID, owner == session.account?.id {
            StudioPlaylistsView(session: session, channelID: model.channelID)
        }
    }
}
