import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Studio's Videos: tabs by status, search with live suggestions, edit one video, act on many.
struct ContentView: View {
    @Environment(\.l10n) private var l10n
    let session: StudioSession
    @State private var model: ContentModel
    @State private var showDuplicates = false
    @State private var showPlaylists = false
    @State private var editing: StudioVideo?
    @State private var sheet: BulkSheet?
    @State private var confirmingDelete: [String]?
    #if os(iOS)
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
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
        model.canDelete = { [weak session] in session?.channel?.can("video.delete") == true }
        model.canManagePlaylists = { [weak session] in session?.channel?.can("playlist.manage") == true }
        return model
    }

    var body: some View {
        VStack(spacing: 0) {
            statusPicker
            ContentToolsBar(session: session, showPlaylists: $showPlaylists, showDuplicates: $showDuplicates)
            ZStack(alignment: .bottom) {
                list
                MessageBanner(message: $model.message)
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
        .task { if model.state == .idle { model.reload() } }
        // Back from Recently deleted (or another tab), the list may have changed.
        .onAppear { if model.state != .idle { model.reload() } }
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
        .sheet(item: $editing) { video in
            VideoEditView(model: model, video: video) { ids in confirmingDelete = ids }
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
                title: l10n("studio.content.deleteTitle", DisplayFormat.number(ids.count, l10n.language)),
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

    /// Status tabs, then sort and select, in the screen rather than the toolbar: the toolbar keeps the channel picker
    /// and the account button visible on a phone.
    private var statusPicker: some View {
        VStack(spacing: FanousScale.spacingXs) {
            // Status chips: the selected one in the gold primary material, the rest outlined (a system segmented
            // control can't take the gradient). They wrap onto a second line rather than run off the edge, spread evenly
            // so English and Arabic break at the same chip.
            FlowLayout(balanced: true) {
                ForEach(model.visibleStatuses, id: \.self) { status in
                    StatusChip(title: label(for: status), selected: model.status == status) { model.status = status }
                        .accessibilityIdentifier("status-\(status.rawValue)")
                }
            }
            .padding(.horizontal, FanousScale.spacingLg)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(l10n("studio.content.status"))
            .accessibilityIdentifier("content-status")
            statusActions
                .fanousFont(.label)
                .padding(.horizontal, FanousScale.spacingLg)
        }
        .padding(.vertical, FanousScale.spacingSm)
    }

    @ViewBuilder private var statusActions: some View {
        #if os(iOS)
            if dynamicTypeSize.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: FanousScale.spacingMd) {
                        sortPicker.fixedSize()
                        visibilityPicker.fixedSize()
                        Spacer()
                        contentActions.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                        HStack(spacing: FanousScale.spacingMd) {
                            sortPicker.fixedSize()
                            visibilityPicker.fixedSize()
                        }
                        HStack {
                            Spacer()
                            contentActions
                        }
                    }
                    VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                        sortPicker.fixedSize(horizontal: false, vertical: true)
                        visibilityPicker.fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Spacer()
                            contentActions
                        }
                    }
                }
            } else {
                HStack(spacing: FanousScale.spacingMd) {
                    sortPicker
                    visibilityPicker
                    Spacer()
                    contentActions
                }
            }
        #else
            HStack(spacing: FanousScale.spacingMd) {
                sortPicker
                visibilityPicker
                Spacer()
            }
        #endif
    }

    private var sortPicker: some View {
        Menu {
            Picker(l10n("studio.content.sort"), selection: $model.sort) {
                ForEach(ContentSort.allCases, id: \.self) { Text(l10n("studio.sort.\($0.rawValue)")).tag($0) }
            }
        } label: {
            Label(l10n("studio.sort.\(model.sort.rawValue)"), systemImage: "arrow.up.arrow.down")
        }
        .accessibilityLabel(l10n("studio.content.sort"))
        .accessibilityValue(l10n("studio.sort.\(model.sort.rawValue)"))
        .accessibilityIdentifier("content-sort")
    }

    private var visibilityPicker: some View {
        Menu {
            Picker(l10n("studio.content.visibility"), selection: $model.visibility) {
                ForEach(ContentVisibility.allCases, id: \.self) { Text(visibilityLabel($0)).tag($0) }
            }
        } label: {
            Label(visibilityLabel(model.visibility), systemImage: "eye")
        }
        .accessibilityLabel(l10n("studio.content.visibility"))
        .accessibilityValue(visibilityLabel(model.visibility))
        .accessibilityIdentifier("content-visibility")
    }

    private func visibilityLabel(_ visibility: ContentVisibility) -> String {
        switch visibility {
        case .all: l10n("studio.visibility.all")
        case .public: l10n("visibility.public")
        case .private: l10n("visibility.private")
        }
    }

    #if os(iOS)
        private var contentActions: some View {
            HStack {
                if model.canDelete() {
                    NavigationLink {
                        RecentlyDeletedView(
                            services: model.services, channelID: model.channelID, accountID: model.accountID,
                            onRestore: model.reload
                        )
                        .studioNavigationBar()
                    } label: {
                        Label(l10n("studio.deleted.title"), systemImage: "trash").labelStyle(.iconOnly)
                    }
                    .accessibilityLabel(l10n("studio.deleted.title"))
                    .accessibilityIdentifier("open-deleted")
                    .padding(.trailing, FanousScale.spacingMd)
                }
                if model.canEdit() || model.canDelete() || model.canManagePlaylists() || model.showsBulkSchedule() {
                    Button(l10n(editMode.isEditing ? "common.done" : "studio.content.select")) {
                        withAnimation {
                            editMode = editMode.isEditing ? .inactive : .active
                            if !editMode.isEditing { model.selection = [] }
                        }
                    }
                    .accessibilityIdentifier("content-select")
                }
            }
        }
    #endif

    private func label(for status: StudioStatus) -> String {
        Self.chipTitle(l10n("studio.tab.\(status.rawValue)"), status: status, counts: model.counts, language: l10n.language)
    }

    /// A status chip's title with its count. The counts leave out empty statuses, so once they have loaded a missing
    /// one is 0, shown like the others ("Failed 0", «فشلت ٠»); before they load the chip shows its name alone.
    static func chipTitle(_ name: String, status: StudioStatus, counts: ContentCounts, language: AppLanguage) -> String {
        guard !counts.isEmpty else { return name }
        return "\(name) \(DisplayFormat.number(counts[status] ?? 0, language))"
    }

    @ViewBuilder private var list: some View {
        switch model.state {
        case .failed where model.items.isEmpty:
            ErrorStateView { model.reload() }
        case .loading where model.items.isEmpty, .idle:
            ThemeLoader().frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            if model.items.isEmpty {
                EmptyStateView(
                    title: l10n(
                        model.searchText.isEmpty && model.visibility == .all ? "studio.content.empty" : "studio.content.noMatch"),
                    message: l10n("studio.content.emptyMessage"))
            } else {
                List(selection: $model.selection) {
                    ForEach(model.items) { video in
                        VideoRowWithAction {
                            VideoRow(video: video)
                        } action: {
                            if opensOnTap && model.canEdit() {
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

/// A short-lived message at the bottom of a screen.
struct MessageBanner: View {
    @Environment(\.l10n) private var l10n
    @Binding var message: (key: String, values: [String])?

    var body: some View {
        if let message {
            Text(text(message))
                .fanousFont(.label)
                .foregroundStyle(Fanous.textPrimary)
                .padding(FanousScale.spacingMd)
                .fanousMaterial(.raised) { .rounded($0.md) }
                .padding(FanousScale.spacingLg)
                .accessibilityIdentifier("message")
                .foregroundStyle(isError(message.key) ? Fanous.errorText : Fanous.textPrimary)
                .accessibilityHint(l10n("common.dismiss"))
                // Success messages leave after 5 s; errors stay until dismissed, so they are never missed. On fixtures
                // (UI tests) success messages stay too: a slow CI simulator can take longer than 5 s to look.
                .task(id: message.key + message.values.joined()) {
                    guard !isError(message.key), !Self.holdsMessages else { return }
                    try? await Task.sleep(for: .seconds(5))
                    self.message = nil
                }
                .onTapGesture { self.message = nil }
        }
    }

    private static let holdsMessages = UserDefaults.standard.bool(forKey: "AUNUseFixtures")

    private func isError(_ key: String) -> Bool {
        key.hasPrefix("studio.error.") || key.hasPrefix("studio.refusal.") || key.hasPrefix("studio.account.")
            || key == "studio.upload.error.limit"
    }

    private func text(_ message: (key: String, values: [String])) -> String {
        let numbers = message.values.map { Int($0).map { DisplayFormat.number($0, l10n.language) } ?? $0 }
        switch numbers.count {
        case 0: return l10n(message.key)
        case 1: return l10n(message.key, numbers[0])
        default: return l10n(message.key, numbers[0], numbers[1])
        }
    }
}

extension View {
    /// A tap action only while `active`, so a List's own selection gets the tap otherwise.
    @ViewBuilder
    func onTapGesture(count: Int, perform action: @escaping () -> Void, when active: Bool) -> some View {
        if active { onTapGesture(count: count, perform: action) } else { self }
    }
}
