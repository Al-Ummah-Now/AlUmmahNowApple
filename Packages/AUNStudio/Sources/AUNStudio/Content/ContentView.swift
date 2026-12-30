import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Studio's Videos: tabs by status, search with live suggestions, edit one video, act on many.
struct ContentView: View {
    @Environment(\.l10n) private var l10n
    @Environment(StudioWindowState.self) private var window
    let session: StudioSession
    @State private var model: ContentModel
    @State private var showDuplicates = false
    @State private var showPlaylists = false
    @State private var editing: StudioVideo?
    /// Promoted when the editor finishes dismissing.
    @State private var pendingReupload: StudioVideo?
    @State private var reuploading: StudioVideo?
    @State private var sheet: BulkSheet?
    @State private var confirmingDelete: [String]?
    @State private var showFilterSheet = false
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
        @State private var editMode: EditMode = .inactive
    #endif

    enum BulkSheet: String, Identifiable {
        case edit, schedule, playlist
        var id: String { rawValue }
    }

    init(session: StudioSession, channelID: String) {
        self.session = session
        _model = State(initialValue: Self.model(for: session, channelID: channelID))
    }

    /// The model's errors belong to the account it was made for, also when another one is active by then.
    static func model(for session: StudioSession, channelID: String) -> ContentModel {
        let ownerAccountID = session.account?.id
        let model = ContentModel(channelID: channelID, services: session.services, accountID: ownerAccountID)
        model.onError = { [weak session] in session?.note($0, forAccount: ownerAccountID) }
        model.showsStats = { [weak session] in session?.showsAnalytics ?? false }
        model.onStatsOff = { [weak session] in session?.featureOff(.analytics) }
        model.showsBulkSchedule = { [weak session] in
            session?.channel?.can("video.schedule") == true && session?.shows(.bulkSchedule) == true
        }
        model.canEdit = { [weak session] in session?.channel?.can("video.edit") == true }
        model.showsCollaborations = { [weak session] in session?.shows(.collaborations) == true }
        model.canDelete = { [weak session] in session?.channel?.can("video.delete") == true }
        model.canManagePlaylists = { [weak session] in session?.channel?.can("playlist.manage") == true }
        model.canUpload = { [weak session] in session?.channel?.can("video.upload") == true }
        model.canPublish = { [weak session] in session?.channel?.can("video.schedule") == true }
        // Fixtures (UI tests, review frames) can open on a web URL's filters: `-AUNVideoFilters "status=drafts"`.
        if UserDefaults.standard.bool(forKey: "AUNUseFixtures"),
            let query = UserDefaults.standard.string(forKey: "AUNVideoFilters")
        {
            model.apply(webQuery: query)
        }
        return model
    }

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            if model.list != .trash {
                ContentToolsBar(session: session, showPlaylists: $showPlaylists, showDuplicates: $showDuplicates)
            }
            if model.list == .trash {
                // Recently deleted has its own rows (Restore, Delete permanently) and ignores the other filters.
                RecentlyDeletedView(
                    services: model.services, channelID: model.channelID, accountID: model.accountID, embedded: true,
                    onRestore: model.reload)
            } else {
                ZStack(alignment: .bottom) {
                    list
                    MessageBanner(message: $model.message)
                }
            }
            if !model.selection.isEmpty { bulkBar }
        }
        .fanousPage()
        .navigationTitle(l10n("studio.content.title"))
        .searchable(
            text: $model.searchText, placement: Self.searchPlacement, prompt: Text(l10n("studio.content.search"))
        )
        #if os(iOS)
            .fanousSearchField()
        #endif
        .searchSuggestions {
            ForEach(model.suggestions) { suggestion in
                suggestionRow(suggestion)
            }
        }
        #if os(iOS)
            .task(id: l10n.language) {
                // SwiftUI installs the navigation search bar as this tab appears.
                await Task.yield()
                UIKitLayoutDirection.match(l10n.language)
            }
        #endif
        .onSubmit(of: .search) { model.reload() }
        .task(id: window.linkSerial) { openLinked() }
        .task { if model.state == .idle { model.reload() } }
        // Also back from Recently deleted or another tab, where the list may have changed.
        .keepsCurrent(
            after: session.uploads.videoChanges, isProcessing: { model.isProcessing }, refresh: { await model.refresh() }
        )
        .refreshable { model.reload() }
        .onChange(of: session.shows(.studioDuplicates)) { _, enabled in
            if !enabled { showDuplicates = false }
        }
        #if os(iOS)
            .fullScreenCover(isPresented: $showPlaylists) { playlistsScreen(model) }
            .fullScreenCover(isPresented: $showDuplicates, onDismiss: { model.reload() }) { duplicatesScreen }
        #else
            // A sheet hangs under the toolbar and doesn't grow the window: 600 keeps its bottom bar (Add, Share) inside
            // Studio's smallest window.
            .sheet(isPresented: $showPlaylists) { playlistsScreen(model).frame(minWidth: 820, minHeight: 600) }
            .sheet(isPresented: $showDuplicates, onDismiss: { model.reload() }) {
                duplicatesScreen.frame(minWidth: 820, minHeight: 600)
            }
        #endif
        .sheet(isPresented: $showFilterSheet) {
            VideosFilterSheet(model: model)
                #if os(iOS)
                    .presentationDetents([.medium, .large])
                #endif
        }
        .onChange(of: session.showsUpload) { _, enabled in
            if !enabled {
                pendingReupload = nil
                reuploading = nil
            }
        }
        .onChange(
            of: session.uploads.completedReuploads(accountID: session.account?.id, channelID: model.channelID)
        ) { previous, current in
            if Self.enteredTerminalState(previous: previous, current: current) { model.reload() }
        }
        .onChange(of: session.uploads.finishedFailureReports[session.account?.id ?? ""]?[model.channelID]) { _, _ in
            let failed = session.uploads.jobs.filter {
                $0.accountID == session.account?.id && $0.channelID == model.channelID && $0.state == .failed
            }
            model.reload(retainingFailedIDs: Set(failed.compactMap(\.reuploadVideoID)))
        }
        .sheet(
            item: $editing,
            onDismiss: {
                if let pendingReupload {
                    reuploading = pendingReupload
                    self.pendingReupload = nil
                }
            }
        ) { video in
            VideoEditView(
                model: model, video: video, onDelete: { ids in confirmingDelete = ids },
                onUploadAgain: session.showsUpload ? { failed in uploadAgain(failed) } : nil)
        }
        .sheet(item: $reuploading, onDismiss: { if model.list == .all { model.reload() } }) { video in
            ReuploadSheet(video: video, channelID: model.channelID, session: session)
        }
        .sheet(item: $sheet) { kind in
            switch kind {
            case .edit: BulkEditView(model: model)
            case .schedule: BulkScheduleView(model: model)
            case .playlist: PlaylistPickView(model: model)
            }
        }
        .sheet(
            isPresented: Binding(get: { confirmingDelete != nil }, set: { if !$0 { confirmingDelete = nil } })
        ) {
            let ids = confirmingDelete ?? []
            ConfirmSheet(
                title: DisplayFormat.counted(ids.count, "studio.content.deleteTitle", l10n),
                message: l10n("studio.content.deleteMessage", DisplayFormat.number(DeletedVideo.restoreDays, l10n.language)),
                actionTitle: l10n("studio.content.delete")
            ) {
                editing = nil
                Task { await model.delete(ids) }
            }
        }
    }

    @ViewBuilder private var duplicatesScreen: some View {
        if let owner = model.accountID, owner == session.account?.id, let service = session.services.duplicates?(owner),
            session.shows(.studioDuplicates)
        {
            StudioDuplicatesView(session: session, service: service, channelID: model.channelID)
        }
    }

    /// On a phone the search field stays in view, rather than hiding until the list is pulled down.
    #if os(iOS)
        static let searchPlacement = SearchFieldPlacement.navigationBarDrawer(displayMode: .always)
    #else
        static let searchPlacement = SearchFieldPlacement.automatic
    #endif

    /// iOS opens the editor with a tap, or selects while selecting. The Mac leaves the click to the List, so a click
    /// selects, and opens the editor on a double-click (`primaryAction`); a tap gesture on the row would eat the click.
    private var opensOnTap: Bool {
        #if os(iOS)
            !editMode.isEditing
        #else
            false
        #endif
    }

    /// The one filter bar: on a phone one Filters (n) button and Select; on an iPad or a Mac the Filter menu, the set
    /// filters as chips, Clear all and Sort. Status is a category inside Filter, not a row of its own.
    private var filterBar: some View {
        VideosFilterBar(model: model, compact: isCompact, showingSheet: $showFilterSheet) {
            #if os(iOS)
                if model.list != .trash { selectButton }
            #endif
        }
        .padding(.vertical, FanousScale.spacingSm)
    }

    /// A phone (compact width) puts everything behind the Filters sheet (VIDEO-FILTERS.md §1).
    private var isCompact: Bool {
        #if os(iOS)
            horizontalSizeClass == .compact
        #else
            false
        #endif
    }

    #if os(iOS)
        @ViewBuilder private var selectButton: some View {
            if model.canEdit() || model.canDelete() || model.canManagePlaylists() || model.showsBulkSchedule() {
                Button(l10n(editMode.isEditing ? "common.done" : "studio.content.select")) {
                    withAnimation {
                        editMode = editMode.isEditing ? .inactive : .active
                        if !editMode.isEditing { model.selection = [] }
                    }
                }
                .fanousFont(.label)
                .accessibilityIdentifier("content-select")
            }
        }
    #endif

    /// Where a reason chip goes (VIDEO-FILTERS.md §5): the list with the recovery action, the video's edit sheet, or
    /// the duplicates review.
    private func open(_ reason: StudioAttentionReason, of video: StudioVideo) {
        switch AttentionTarget(reason) {
        case .list(let list): model.list = list
        case .duplicates where session.shows(.studioDuplicates) && session.services.duplicates != nil: showDuplicates = true
        case .duplicates, .edit: if model.canEdit() { editing = video }
        }
    }

    /// Reasons show where the list is about them: Needs attention and Has duplicates.
    private var showsReasons: Bool { model.list == .needsAttention || model.activeFilters.contains(.duplicates) }

    @ViewBuilder private var list: some View {
        switch model.state {
        case .failed where model.items.isEmpty:
            ErrorStateView { model.reload() }
        case .loading where model.items.isEmpty, .idle:
            ThemeLoader().frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            if model.items.isEmpty {
                emptyState
            } else {
                List(selection: $model.selection) {
                    ForEach(model.items) { video in
                        VideoRowWithAction {
                            VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                                // Needs attention mixes statuses, so each row says its own (VIDEO-FILTERS.md §5).
                                VideoRow(video: video, showsStatus: model.list == .needsAttention)
                                if showsReasons, !video.attention.isEmpty {
                                    AttentionChips(video: video) { open($0, of: video) }
                                }
                                // Under the row, so the title keeps the whole width (owner review of the frames).
                                FailureNotice(model: model, video: video)
                                if offersReupload(video) {
                                    UploadAgainAction(video: video, session: session) { uploadAgain(video) }
                                }
                            }
                            // Its own height: the reasons add a line, they never squeeze the thumbnail.
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } action: {
                            if opensOnTap && model.canEdit() && !offersReupload(video) && model.retryOffered(video) == nil {
                                // The card's action at its trailing end (owner rule); a tap anywhere also opens it.
                                Button(l10n("studio.content.edit")) { editing = video }
                                    .buttonStyle(FanousButtonStyle(.secondary))
                                    .accessibilityIdentifier("edit-\(video.id)")
                            }
                        }
                        // The card as one element around the row and its Edit button, for the review frames' edge
                        // check (UITests/Shared/FrameEdges.swift): the card is 6 points beyond it at the top and bottom.
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("content-card-\(video.id)")
                        .contentShape(Rectangle())
                        .onTapGesture(count: 1, perform: { editing = video }, when: opensOnTap && model.canEdit())
                        .swipeActions(edge: .trailing) {
                            if model.canDelete() {
                                Button(l10n("studio.content.delete"), role: .destructive) { confirmingDelete = [video.id] }
                            }
                        }
                        #if os(iOS)
                            .contextMenu {
                                if model.canEdit() {
                                    Button(l10n("studio.content.edit")) { editing = video }
                                }
                                if offersReupload(video) {
                                    Button(l10n("studio.reupload.action")) { uploadAgain(video) }
                                }
                                if model.canDelete() {
                                    Button(l10n("studio.content.delete"), role: .destructive) { confirmingDelete = [video.id] }
                                }
                            }
                        #endif
                        // Each video on its own card: the card material, spaced, no separators.
                        .listRowBackground(
                            FanousSurfaceKind(kind: .card, shape: .rounded(16))
                                .padding(.vertical, FanousScale.spacingXs)
                                .padding(.horizontal, FanousScale.spacingSm)
                        )
                        .listRowSeparator(.hidden)
                        .listRowInsets(
                            EdgeInsets(
                                top: 10, leading: FanousScale.spacingLg + 4, bottom: 10, trailing: FanousScale.spacingLg + 4)
                        )
                        .tag(video.id)
                        .task { if video.id == model.items.last?.id { await model.loadMore() } }
                    }
                    ContentListRoom(ids: model.items.map(\.id))
                }
                .scrollContentBackground(.hidden)
                #if os(iOS)
                    // The grouped list's own top margin left a band of empty page above the first card; it sits a small gap under the sort row.
                    .contentMargins(.top, FanousScale.spacingXs, for: .scrollContent)
                    .environment(\.editMode, $editMode)
                #else
                    .contextMenu(forSelectionType: String.self) { ids in
                        if model.canEdit(), ids.count == 1, let video = model.items.first(where: { ids.contains($0.id) }) {
                            Button(l10n("studio.content.edit")) { editing = video }
                        }
                        if ids.count == 1, let video = model.items.first(where: { ids.contains($0.id) }), offersReupload(video) {
                            Button(l10n("studio.reupload.action")) { uploadAgain(video) }
                        }
                        if model.canDelete(), !ids.isEmpty {
                            Button(l10n("studio.content.delete"), role: .destructive) { confirmingDelete = Array(ids) }
                        }
                    } primaryAction: { ids in
                        if model.canEdit(), ids.count == 1, let video = model.items.first(where: { ids.contains($0.id) }) {
                            editing = video
                        }
                    }
                #endif
                .accessibilityIdentifier("content-list")
                .landsOnRequestedVideo(ids: model.items.map(\.id), ready: model.state == .loaded)
            }
        }
    }

    /// Nothing at all, nothing needing attention, or nothing matching what is set (with Clear all, §7).
    @ViewBuilder private var emptyState: some View {
        if model.list == .needsAttention && model.activeFilters.isEmpty && model.searchText.isEmpty {
            EmptyStateView(title: l10n("studio.attention.empty"), message: l10n("studio.attention.emptyMessage"))
        } else if model.activeFilters.isEmpty && model.searchText.isEmpty {
            EmptyStateView(
                title: l10n("studio.content.empty"),
                message: l10n(model.status.map { "studio.content.empty.\($0.rawValue)" } ?? "studio.content.emptyMessage"))
        } else {
            VStack(spacing: FanousScale.spacingMd) {
                EmptyStateView(title: l10n("studio.filter.noMatch"), message: l10n("studio.filter.noMatchMessage"))
                Button(l10n("studio.filter.clearAll")) { model.clearAll() }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .accessibilityIdentifier("empty-clear")
            }
        }
    }

    private func suggestionRow(_ suggestion: StudioSuggestion) -> some View {
        Button {
            if let id = suggestion.itemID, let video = model.items.first(where: { $0.id == id }) {
                editing = video
            } else {
                model.searchText = suggestion.text
                model.reload()
            }
        } label: {
            Label {
                VStack(alignment: .leading) {
                    Text(suggestion.text)
                    if let subtitle = suggestion.subtitle { Text(subtitle).font(.caption).foregroundStyle(Fanous.textSecondary) }
                }
            } icon: {
                Image(systemName: suggestion.kind == .video ? "film" : "magnifyingglass")
            }
        }
        .accessibilityIdentifier("suggestion-\(suggestion.id)")
    }

    private var bulkBar: some View {
        let count = DisplayFormat.number(model.selection.count, l10n.language)
        return ViewThatFits {
            HStack(spacing: FanousScale.spacingMd) { bulkButtons(count) }
            ScrollView(.horizontal) { HStack(spacing: FanousScale.spacingMd) { bulkButtons(count) } }
                // Not the page's bottom margin for the iPad resize corner: this bar is one row high.
                .contentMargins(.bottom, 0, for: .scrollContent)
        }
        .padding(FanousScale.spacingMd)
        .frame(maxWidth: .infinity)
        .fanousMaterial(.raised) { .rounded($0.xl) }
        .padding(.horizontal, FanousScale.spacingSm)
        .padding(.bottom, FanousScale.spacingXs)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bulk-bar")
    }

    @ViewBuilder private func bulkButtons(_ count: String) -> some View {
        Text(l10n("studio.content.selected", count)).fanousFont(.label).foregroundStyle(Fanous.textPrimary)
        Spacer(minLength: 0)
        if model.showsBulkSchedule() {
            Button(l10n("studio.content.bulkSchedule")) { sheet = .schedule }
                .buttonStyle(FanousButtonStyle(.secondary)).accessibilityIdentifier("bulk-schedule")
        }
        if model.canManagePlaylists() {
            Button(l10n("studio.content.bulkPlaylist")) { sheet = .playlist }
                .buttonStyle(FanousButtonStyle(.secondary)).accessibilityIdentifier("bulk-playlist")
        }
        if model.canDelete() {
            Button(l10n("studio.content.delete"), role: .destructive) { confirmingDelete = Array(model.selection) }
                .buttonStyle(FanousButtonStyle(.ghost)).foregroundStyle(Fanous.errorText).accessibilityIdentifier("bulk-delete")
        }
        if model.canEdit() {
            // Gold only for the primary action, at the trailing end.
            Button(l10n("studio.content.bulkEdit")) { sheet = .edit }
                .buttonStyle(FanousButtonStyle(.primary)).accessibilityIdentifier("bulk-edit")
        }
    }
}

extension ContentView {
    static func enteredTerminalState(previous: [UUID], current: [UUID]) -> Bool { !Set(current).isSubset(of: previous) }

    private func offersReupload(_ video: StudioVideo) -> Bool {
        session.showsUpload
            && (video.needsUploadAgain
                || ReuploadModel.activeJob(for: video.id, accountID: session.account?.id, in: session.uploads.jobs) != nil)
    }

    /// What the Dashboard asked for: a tile's list, and the video whose row was opened there.
    private func openLinked() {
        guard let content = window.takeContent(for: model.channelID) else { return }
        #if os(iOS)
            editMode = .inactive
        #endif
        model.show(content.list)
        if model.canEdit() { editing = content.video }
    }

    /// Opens Upload again, from the list or (closing it first) the editor.
    fileprivate func uploadAgain(_ video: StudioVideo) {
        if editing != nil {
            pendingReupload = video
            editing = nil
        } else {
            reuploading = video
        }
    }
}

/// A video row and its action: side by side, or at accessibility text sizes the action under the row (at its trailing
/// end), so the title keeps the row's width.
struct VideoRowWithAction<Row: View, Action: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ViewBuilder let row: () -> Row
    @ViewBuilder let action: () -> Action

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                row()
                HStack {
                    Spacer(minLength: 0)
                    action()
                }
            }
        } else {
            HStack(spacing: FanousScale.spacingSm) {
                row()
                action()
            }
        }
    }
}

/// One video in the list: thumbnail, title, status and numbers. At accessibility text sizes they stack, so the text
/// gets the whole width.
struct VideoRow: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let video: StudioVideo
    /// Leads the details with the video's status (Processing, Failed…), as the Dashboard lists mixed statuses.
    var showsStatus = false

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    thumbnail(width: 160)
                    titleAndDetails.fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .top, spacing: FanousScale.spacingMd) {
                    thumbnail(width: 96)
                    titleAndDetails
                        // Its own height, not the thumbnail's: the title wraps instead of truncating to one line.
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.vertical, FanousScale.spacingXs)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("video-\(video.id)")
    }

    private func thumbnail(width: CGFloat) -> some View {
        ThumbnailImage(url: video.thumbnailURL)
            .frame(width: width)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
    }

    private var titleAndDetails: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            // Two lines before truncating (up to 6 at accessibility sizes); the date is in the details so the title has full width.
            Text(video.displayTitle(l10n.language)).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 6 : 2)
            // The details on one line when they fit; otherwise status and visibility on one line and the count
            // (or the publish date) on the next, so no line ends on a separator and a number never leaves its noun.
            if dynamicTypeSize.isAccessibilitySize {
                Text(DisplayFormat.meta(parts, l10n.language))
                    .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                    .lineLimit(4)
            } else {
                ViewThatFits(in: .horizontal) {
                    detailLine(parts)
                    VStack(alignment: .leading, spacing: 2) {
                        detailLine(Array(parts.dropLast()))
                        detailLine(Array(parts.suffix(1)))
                    }
                    VStack(alignment: .leading, spacing: 2) { ForEach(parts, id: \.self) { detailLine([$0]) } }
                }
            }
        }
    }

    private func detailLine(_ parts: [String]) -> some View {
        Text(DisplayFormat.meta(parts, l10n.language))
            .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
    }

    /// Status (on the Dashboard, which lists mixed statuses), visibility, the upload date, then views or the publish
    /// date. Each part keeps its words together (no break inside «٨ آلاف مشاهدة»). The status names this one video
    /// ("Draft" / «مسودة»), not its list ("Drafts").
    private var parts: [String] {
        var parts = [l10n(video.isPublic ? "visibility.public" : "visibility.private")]
        if showsStatus, let status = video.studioStatus { parts.insert(l10n("studio.status.\(status.rawValue)"), at: 0) }
        if let date = video.dateCreated { parts.append(DisplayFormat.shortDay(date, l10n.language)) }
        if let date = video.scheduledPublishDate, video.studioStatus == .scheduled {
            parts.append(l10n("studio.content.publishes", DisplayFormat.shortDay(date, l10n.language)))
        } else {
            parts.append(DisplayFormat.views(video.views, l10n))
        }
        return parts.map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }
    }
}

extension View {
    /// A tap action only while `active`, so a List's own selection gets the tap otherwise.
    @ViewBuilder
    func onTapGesture(count: Int, perform action: @escaping () -> Void, when active: Bool) -> some View {
        if active { onTapGesture(count: count, perform: action) } else { self }
    }
}
