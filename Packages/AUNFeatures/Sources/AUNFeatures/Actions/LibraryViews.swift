#if os(iOS) || os(macOS)
    import AUNAccount
    import AUNCoreBridge
    import AUNDesign
    import SwiftUI

    /// The signed-in viewer's history, Watch later, playlists, liked videos and subscriptions, as on the web. It lives in
    /// the app's navigation stack; a video opens its watch page.
    public struct ViewerLibraryView: View {
        @Environment(\.l10n) private var l10n
        let actions: ViewerActions
        let openVideo: (String) -> Void

        public init(actions: ViewerActions, openVideo: @escaping (String) -> Void) {
            self.actions = actions
            self.openVideo = openVideo
        }

        private static let sections: [(LibraryRoute, String, String, String)] = [
            (.history, "viewer.library.history", "clock.arrow.circlepath", "library-history"),
            (.watchLater, "duplicates.watchLater", "clock", "library-watch-later"),
            (.playlists, "viewer.library.playlists", "list.bullet.rectangle", "library-playlists"),
            (.liked, "viewer.library.liked", "hand.thumbsup", "library-liked"),
            (.subscriptions, "viewer.library.subscriptions", "person.2", "library-subscriptions"),
        ]

        var visibleRoutes: [LibraryRoute] {
            Self.sections.map { $0.0 }.filter { !actions.isHidden($0.control) }
        }

        public var body: some View {
            List {
                ForEach(Self.sections.filter { visibleRoutes.contains($0.0) }, id: \.3) { route, key, icon, identifier in
                    NavigationLink(value: route) {
                        Label {
                            Text(l10n(key)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                        } icon: {
                            Image(systemName: icon).foregroundStyle(Fanous.accent)
                        }
                        .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier(identifier)
                }
                .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
            }
            .scrollContentBackground(.hidden)
            .fanousPage()
            .navigationTitle(l10n("viewer.library.title"))
            .overlay(alignment: .bottom) { ViewerActionToast(actions: actions) }
            .accessibilityIdentifier("library")
        }
    }

    /// A video as a list row: the thumbnail, the title and a line under it.
    struct LibraryVideoRow: View {
        @Environment(\.l10n) private var l10n
        let title: String
        let thumbnail: URL?
        let detail: String?
        /// The video whose views and date the row shows under `detail`; nil in the history, whose line is when it was
        /// watched.
        var video: Video?

        var body: some View {
            HStack(spacing: FanousScale.spacingMd) {
                ThumbnailImage(url: thumbnail, corners: 8)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .frame(width: 120)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).fanousFont(.body).fontWeight(.medium).foregroundStyle(Fanous.textPrimary)
                        .lineLimit(2)
                    if let detail {
                        Text(detail).fanousFont(.caption).foregroundStyle(Fanous.textSecondary).lineLimit(1)
                    }
                    if let video {
                        VideoStatsText(video: video).fanousFont(.caption).foregroundStyle(Fanous.textSecondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
    }

    /// Loading, failed, empty or the list.
    struct LibraryState<Content: View>: View {
        let phase: LibraryPhase
        let isEmpty: Bool
        let emptyTitle: String
        let identifier: String
        let retry: () -> Void
        @ViewBuilder let content: () -> Content

        var body: some View {
            switch phase {
            case .hidden: EmptyView()
            case .loading: ThemeLoader()
            case .failed: ErrorStateView(retry: retry)
            case .loaded:
                if isEmpty {
                    EmptyStateView(title: emptyTitle).accessibilityIdentifier("\(identifier)-empty")
                } else {
                    content()
                }
            }
        }
    }

    /// Watch history: remove one, clear all, pause and resume.
    struct HistoryScreen: View {
        @Environment(\.l10n) private var l10n
        @State private var model: HistoryModel
        @State private var confirmClear = false
        let openVideo: (String) -> Void

        init(actions: ViewerActions, openVideo: @escaping (String) -> Void) {
            _model = State(initialValue: HistoryModel(actions: actions))
            self.openVideo = openVideo
        }

        var body: some View {
            List {
                Section {
                    Toggle(isOn: Binding(get: { model.isPaused }, set: { value in Task { await model.setPaused(value) } })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n("viewer.history.pause")).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                            Text(l10n("viewer.history.pauseHint")).fanousFont(.caption)
                                .foregroundStyle(Fanous.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(Fanous.accent)
                    .disabled(model.isUpdatingPause)
                    .accessibilityIdentifier("history-pause")
                }
                .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                Section {
                    LibraryState(
                        phase: model.list.phase, isEmpty: model.list.items.isEmpty,
                        emptyTitle: l10n("viewer.history.empty"), identifier: "history", retry: reload
                    ) {
                        ForEach(model.list.items) { entry in
                            Button {
                                openVideo(entry.videoID)
                            } label: {
                                LibraryVideoRow(
                                    title: entry.displayTitle(l10n.language), thumbnail: entry.thumbnailURL,
                                    detail: entry.lastWatchedAt.map {
                                        DisplayFormat.relative($0, to: Date(), l10n.language)
                                    })
                            }
                            .buttonStyle(.plain)
                            .swipeActions { removeButton(entry) }
                            .contextMenu { removeButton(entry) }
                            .accessibilityIdentifier("history-\(entry.videoID)")
                            .task { if entry.id == model.list.items.last?.id { await model.list.loadMore() } }
                        }
                    }
                }
                .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
            }
            .navigationTitle(l10n("viewer.library.history"))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        confirmClear = true
                    } label: {
                        Text(l10n("viewer.history.clear"))
                            #if os(macOS)
                                .foregroundStyle(Fanous.textPrimary)
                            #endif
                    }
                    .disabled(model.list.items.isEmpty)
                    .accessibilityIdentifier("history-clear")
                }
            }
            .sheet(isPresented: $confirmClear) {
                ConfirmSheet(
                    title: l10n("viewer.history.clearTitle"), message: l10n("viewer.history.clearMessage"),
                    actionTitle: l10n("viewer.history.clearConfirm")
                ) {
                    Task { await model.clear() }
                }
            }
            .task { await model.load() }
            .refreshable { await model.load() }
        }

        private func reload() { Task { await model.load() } }

        private func removeButton(_ entry: HistoryEntry) -> some View {
            Button(role: .destructive) {
                Task { await model.remove(entry) }
            } label: {
                Label(l10n("viewer.history.remove"), systemImage: "trash")
            }
            .accessibilityIdentifier("history-remove-\(entry.videoID)")
        }
    }

    /// Watch later or liked videos; removing one takes it out of the list.
    struct VideoListScreen: View {
        @Environment(\.l10n) private var l10n
        @State private var list: LibraryList<Video>
        let titleKey: String
        let emptyKey: String
        let identifier: String
        let control: ViewerControl
        let actions: ViewerActions
        let openVideo: (String) -> Void
        let remove: @Sendable (Video) async throws -> Void

        init(
            titleKey: String, emptyKey: String, identifier: String, control: ViewerControl, actions: ViewerActions,
            openVideo: @escaping (String) -> Void,
            page: @escaping (String?) async throws -> ViewerPage<Video>, remove: @escaping @Sendable (Video) async throws -> Void
        ) {
            _list = State(initialValue: LibraryList(actions: actions, control: control, page: page))
            self.titleKey = titleKey
            self.emptyKey = emptyKey
            self.identifier = identifier
            self.control = control
            self.actions = actions
            self.openVideo = openVideo
            self.remove = remove
        }

        var body: some View {
            List {
                LibraryState(
                    phase: list.phase, isEmpty: list.items.isEmpty, emptyTitle: l10n(emptyKey), identifier: identifier,
                    retry: { Task { await list.load() } }
                ) {
                    ForEach(list.items) { video in
                        Button {
                            openVideo(video.id)
                        } label: {
                            LibraryVideoRow(
                                title: video.displayTitle(l10n.language), thumbnail: video.thumbnailURL,
                                detail: video.displayChannelName(l10n.language), video: video)
                        }
                        .buttonStyle(.plain)
                        .swipeActions { removeButton(video) }
                        .contextMenu { removeButton(video) }
                        .accessibilityIdentifier("\(identifier)-\(video.id)")
                        .task { if video.id == list.items.last?.id { await list.loadMore() } }
                    }
                }
                .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
            }
            .navigationTitle(l10n(titleKey))
            .task { await list.load() }
            .refreshable { await list.load() }
        }

        private func removeButton(_ video: Video) -> some View {
            Button(role: .destructive) {
                Task {
                    let removed = list.remove { $0.id == video.id }
                    do {
                        try await remove(video)
                    } catch {
                        list.restore(removed)
                        await actions.failed(error, control)
                    }
                }
            } label: {
                Label(l10n("viewer.library.remove"), systemImage: "trash")
            }
            .accessibilityIdentifier("\(identifier)-remove-\(video.id)")
        }
    }

    /// The viewer's playlists, and a new one.
    struct PlaylistsScreen: View {
        @Environment(\.l10n) private var l10n
        @State private var list: LibraryList<ViewerPlaylist>
        @State private var creating = false
        @State private var isCreating = false
        @State private var title = ""
        @State private var visibility = PlaylistVisibility.private
        let actions: ViewerActions

        init(actions: ViewerActions) {
            self.actions = actions
            _list = State(
                initialValue: LibraryList(actions: actions, control: .save) { try await actions.library.playlists(cursor: $0) })
        }

        var body: some View {
            List {
                if creating {
                    Section {
                        PlaylistForm(title: $title, visibility: $visibility, idPrefix: "playlists-new")
                        Button {
                            Task { await create() }
                        } label: {
                            Text(l10n("viewer.playlist.create")).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(FanousButtonStyle(.primary))
                        .disabled(isCreating || ViewerText.trimmed(title).isEmpty)
                        .accessibilityIdentifier("playlists-create")
                    }
                    .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                }
                Section {
                    switch list.phase {
                    case .hidden: EmptyView()
                    case .loading: ThemeLoader()
                    case .failed: ErrorStateView { Task { await list.load() } }
                    case .loaded:
                        if list.items.isEmpty {
                            EmptyStateView(title: l10n("viewer.library.playlistsEmpty"))
                                .accessibilityIdentifier("playlists-empty")
                        }
                        ForEach(list.items) { playlist in
                            NavigationLink(value: LibraryRoute.playlist(playlist)) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.displayTitle(l10n.language)).fanousFont(.body)
                                        .foregroundStyle(Fanous.textPrimary)
                                    Text(
                                        DisplayFormat.meta(
                                            [
                                                l10n("viewer.playlist.visibility.\(playlist.visibility.rawValue)"),
                                                DisplayFormat.videos(playlist.videoIDs.count, l10n),
                                            ], l10n.language)
                                    )
                                    .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                                }
                                .frame(minHeight: 44)
                            }
                            .accessibilityIdentifier("playlist-\(playlist.id)")
                            .task { if playlist.id == list.items.last?.id { await list.loadMore() } }
                        }
                    }
                }
                .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
            }
            .navigationTitle(l10n("viewer.library.playlists"))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        creating.toggle()
                    } label: {
                        Image(systemName: "plus").accessibilityLabel(l10n("viewer.playlist.new"))
                    }
                    .accessibilityIdentifier("playlists-new")
                }
            }
            .task { await list.load() }
            .refreshable { await list.load() }
        }

        private func create() async {
            guard !isCreating, !ViewerText.trimmed(title).isEmpty else { return }
            isCreating = true
            defer { isCreating = false }
            do {
                let playlist = try await actions.library.createPlaylist(title: title, visibility: visibility)
                list.insert(playlist)
                (creating, title, visibility) = (false, "", .private)
            } catch {
                await actions.failed(error, .save)
            }
        }
    }

    /// One playlist: its videos (remove, reorder), its title and privacy, and delete.
    struct PlaylistScreen: View {
        @Environment(\.l10n) private var l10n
        @Environment(\.dismiss) private var dismiss
        @State private var model: PlaylistModel
        @State private var editing = false
        #if os(iOS)
            @State private var editMode = EditMode.inactive
        #endif
        @State private var confirmDelete = false
        @State private var title = ""
        @State private var visibility = PlaylistVisibility.private
        let actions: ViewerActions
        let openVideo: (String) -> Void

        init(playlist: ViewerPlaylist, actions: ViewerActions, openVideo: @escaping (String) -> Void) {
            self.actions = actions
            _model = State(initialValue: PlaylistModel(playlist: playlist, actions: actions))
            self.openVideo = openVideo
        }

        var body: some View {
            List {
                if editing {
                    Section {
                        PlaylistForm(title: $title, visibility: $visibility, idPrefix: "playlist-edit")
                    }
                    .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                }
                Section {
                    switch model.phase {
                    case .hidden: EmptyView()
                    case .loading: ThemeLoader()
                    case .failed: ErrorStateView { Task { await model.load() } }
                    case .loaded:
                        if model.videos.isEmpty {
                            EmptyStateView(title: l10n("viewer.playlist.empty"))
                                .accessibilityIdentifier("playlist-empty")
                        }
                        ForEach(model.videos) { video in
                            Button {
                                openVideo(video.id)
                            } label: {
                                LibraryVideoRow(
                                    title: video.displayTitle(l10n.language), thumbnail: video.thumbnailURL,
                                    detail: video.displayChannelName(l10n.language), video: video)
                            }
                            .buttonStyle(.plain)
                            .swipeActions { removeButton(video) }
                            .contextMenu { removeButton(video) }
                            .accessibilityIdentifier("playlist-video-\(video.id)")
                        }
                        .onMove { source, destination in Task { await model.move(from: source, to: destination) } }
                    }
                } header: {
                    Text(
                        DisplayFormat.meta(
                            [
                                l10n("viewer.playlist.visibility.\(model.playlist.visibility.rawValue)"),
                                DisplayFormat.videos(
                                    model.phase == .loaded ? model.videos.count : model.playlist.videoIDs.count, l10n),
                            ], l10n.language)
                    )
                    .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                }
                .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
            }
            #if os(iOS)
                .environment(\.editMode, $editMode)
            #endif
            // Inside the bar's inset, so a failed save's notice sits above Save instead of covering it.
            .overlay(alignment: .bottom) { ViewerActionToast(actions: actions) }
            .safeAreaInset(edge: .bottom, spacing: 0) { if editing { saveBar } }
            .navigationTitle(model.playlist.displayTitle(l10n.language))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    FanousMenu {
                        #if os(iOS)
                            FanousMenuButton(
                                l10n(editMode.isEditing ? "common.done" : "viewer.playlist.reorder"),
                                symbol: editMode.isEditing ? "checkmark" : "arrow.up.arrow.down"
                            ) {
                                withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                            }
                            .accessibilityIdentifier("playlist-reorder")
                        #endif
                        FanousMenuButton(l10n("viewer.playlist.edit"), symbol: "pencil") {
                            (title, visibility) = (model.playlist.displayTitle(l10n.language), model.playlist.visibility)
                            editing = true
                        }
                        .accessibilityIdentifier("playlist-edit")
                        FanousMenuButton(l10n("viewer.playlist.delete"), symbol: "trash", role: .destructive) {
                            confirmDelete = true
                        }
                        .accessibilityIdentifier("playlist-delete")
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            #if os(macOS)
                                .foregroundStyle(Fanous.textPrimary)
                            #endif
                            .accessibilityLabel(l10n("safety.moreActions"))
                    }
                    .accessibilityIdentifier("playlist-actions")
                }
            }
            .sheet(isPresented: $confirmDelete) {
                ConfirmSheet(
                    title: l10n("viewer.playlist.deleteTitle"), message: l10n("viewer.playlist.deleteMessage"),
                    actionTitle: l10n("viewer.playlist.delete")
                ) {
                    Task { await model.delete() }
                }
            }
            .onChange(of: model.isDeleted) { _, deleted in if deleted { dismiss() } }
            .task { await model.load() }
        }

        /// Save ends the page, below the videos, and stays in reach however long the list is.
        private var saveBar: some View {
            Button {
                Task { if await model.update(title: title, visibility: visibility) { editing = false } }
            } label: {
                Text(l10n("viewer.playlist.saveChanges")).frame(maxWidth: .infinity)
            }
            .buttonStyle(FanousButtonStyle(.primary))
            .disabled(ViewerText.trimmed(title).isEmpty)
            .accessibilityIdentifier("playlist-edit-save")
            .padding(.horizontal, FanousScale.spacingLg)
            .padding(.vertical, FanousScale.spacingSm)
            .background(Fanous.surfaceRaised)
        }

        private func removeButton(_ video: Video) -> some View {
            Button(role: .destructive) {
                Task { await model.remove(video) }
            } label: {
                Label(l10n("viewer.library.remove"), systemImage: "trash")
            }
            .accessibilityIdentifier("playlist-remove-\(video.id)")
        }
    }

    /// The channels the viewer subscribes to; unsubscribe.
    struct SubscriptionsScreen: View {
        @Environment(\.openViewerDestination) private var openDestination
        @Environment(\.l10n) private var l10n
        @State private var list: LibraryList<ChannelSummary>
        let actions: ViewerActions

        init(actions: ViewerActions) {
            self.actions = actions
            _list = State(
                initialValue: LibraryList(actions: actions, control: .subscribe) { cursor in
                    try await actions.library.subscriptions(page: cursor.flatMap(Int.init) ?? 1)
                })
        }

        var body: some View {
            List {
                switch list.phase {
                case .hidden: EmptyView()
                case .loading:
                    ThemeLoader().listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                case .failed:
                    ErrorStateView { Task { await list.load() } }
                        .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                case .loaded:
                    if list.items.isEmpty {
                        EmptyStateView(title: l10n("viewer.library.subscriptionsEmpty"))
                            .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                            .accessibilityIdentifier("subscriptions-empty")
                    }
                    ForEach(list.items) { channel in
                        HStack(spacing: FanousScale.spacingMd) {
                            Button {
                                openDestination?(.channel(channel.id))
                            } label: {
                                HStack(spacing: FanousScale.spacingMd) {
                                    AvatarView(
                                        name: channel.displayName(l10n.language), url: channel.avatarURL, size: 40,
                                        ring: false
                                    )
                                    .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(channel.displayName(l10n.language)).fanousFont(.body)
                                            .foregroundStyle(Fanous.textPrimary)
                                        if let count = channel.subscribersCount {
                                            Text(DisplayFormat.subscribers(count, l10n)).fanousFont(.caption)
                                                .foregroundStyle(Fanous.textSecondary)
                                        }
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(openDestination == nil)
                            .accessibilityIdentifier("subscription-open-\(channel.id)")
                            Spacer(minLength: 0)
                            Button(l10n("viewer.actions.unsubscribe")) {
                                Task { await unsubscribe(channel) }
                            }
                            .buttonStyle(FanousButtonStyle(.secondary))
                            .accessibilityIdentifier("unsubscribe-\(channel.id)")
                        }
                        .listRowBackground(Rectangle().fill(Fanous.surfaceRaised))
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("subscription-\(channel.id)")
                        .task { if channel.id == list.items.last?.id { await list.loadMore() } }
                    }
                }
            }
            .navigationTitle(l10n("viewer.library.subscriptions"))
            .task { await list.load() }
            .refreshable { await list.load() }
        }

        private func unsubscribe(_ channel: ChannelSummary) async {
            let removed = list.remove { $0.id == channel.id }
            do {
                _ = try await actions.engagement.setSubscribed(false, channelID: channel.id)
            } catch {
                list.restore(removed)
                await actions.failed(error, .subscribe)
            }
        }
    }
#endif
