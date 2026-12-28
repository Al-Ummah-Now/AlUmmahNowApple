import AUNCoreBridge
import SwiftUI

public struct DuplicatesView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    private let channels: [StudioChannel]
    private let openPlaylists: ((String) -> Void)?
    private let inWindow: Bool
    @State private var model: DuplicatesModel
    @State private var confirmingRemoval = false

    /// `inWindow`: pushed in a window's own navigation (the viewer's Manage playlists), not shown in a sheet.
    public init(
        model: DuplicatesModel, channels: [StudioChannel] = [], openPlaylists: ((String) -> Void)? = nil,
        inWindow: Bool = false
    ) {
        self.channels = channels
        self.openPlaylists = openPlaylists
        self.inWindow = inWindow
        _model = State(initialValue: model)
    }

    private var title: String {
        switch model.collection {
        case nil: label("title")
        case .channel: label("find")
        case .personal, .watchLater: label("removeEntries")
        }
    }

    private var blocked: Bool { model.isWorking || model.job?.status.isActive == true }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                #if os(tvOS)
                    TVPageTitle(title)
                    // The theme's button, not the navigation bar's: that one is white on a pale pill in light mode.
                    Button(label("close")) { dismiss() }
                        .buttonStyle(FanousButtonStyle(.secondary, size: .tenFoot))
                        .accessibilityIdentifier("duplicates.close")
                #endif
                if model.collection == nil { filters }
                jobStatus
                if let error = model.errorCode { errorView(error) }
                if model.isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if model.errorCode == nil || model.comparison != nil {
                    results
                }
            }
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: 1000)
            .frame(maxWidth: .infinity)
        }
        .fanousPage()
        .barTitle(title)
        .fanousHeaderBar()
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheetCloseButton(label("close"), id: "duplicates.close", inWindow: inWindow) { dismiss() }
        .task { await model.load() }
        .task(id: model.job?.id) { await model.observeJob() }
        .onChange(of: model.channelID) { _, _ in Task { await model.load() } }
        .onChange(of: model.confidence) { _, _ in Task { await model.load() } }
        .navigationDestination(
            isPresented: Binding(
                get: { model.comparison != nil },
                set: { if !$0 { model.closeComparison() } }
            )
        ) {
            comparisonView
                .navigationTitle(label("compare"))
                .fanousHeaderBar()
        }
        .fanousAlert(
            label("bulk"),
            isPresented: Binding(
                get: { model.preview != nil },
                set: { if !$0 { model.preview = nil } }
            ), presenting: model.preview
        ) { preview in
            if preview.id != nil && preview.videoCount > 0 {
                Button(label("move"), role: .destructive) { Task { await model.removeBulk(preview) } }
            }
            Button(label("cancel"), role: .cancel) {}
        } message: { preview in
            if preview.videoCount == 0 {
                Text(label("empty"))
            } else {
                Text("\(label("groups"))\n\(number(preview.groupCount))\n\(label("videos"))\n\(number(preview.videoCount))")
            }
        }
        .fanousAlert(label("removeEntries"), isPresented: $confirmingRemoval) {
            Button(label("removeEntries"), role: .destructive) { Task { await model.removeEntries() } }
            Button(label("cancel"), role: .cancel) {}
        } message: {
            let count = model.playlistSelection.reduce(0) { $0 + $1.removeEntryIDs.count }
            Text("\(label("entriesToRemove"))\n\(number(count))")
        }
        .environment(\.layoutDirection, direction)
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
            Picker(
                label("title"),
                selection: Binding(
                    get: { model.showTrash },
                    set: { showTrash in Task { await model.load(trash: showTrash) } }
                )
            ) {
                Text(label("title")).tag(false)
                Text(label("trash")).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 360)
            if !channels.isEmpty {
                Picker(label("channel"), selection: $model.channelID) {
                    Text(label("allChannels")).tag(nil as String?)
                    ForEach(channels.filter { $0.can("video.view_private") || $0.can("playlist.manage") }) { channel in
                        Text(channel.nameLocalized?.value(for: l10n.language, fallback: channel.name) ?? channel.name)
                            .tag(Optional(channel.id))
                    }
                }
                .pickerStyle(.menu)
                if let channel = channels.first(where: { $0.id == model.channelID }), channel.can("playlist.manage"),
                    let openPlaylists
                {
                    Button {
                        openPlaylists(channel.id)
                    } label: {
                        Label(label("openPlaylists"), systemImage: "list.bullet")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("duplicates-open-playlists")
                }
            }
            if !model.showTrash {
                Picker(label("confidence"), selection: $model.confidence) {
                    Text(label("all")).tag(nil as DuplicateConfidence?)
                    ForEach(DuplicateConfidence.allCases, id: \.self) { confidence in
                        Text(label(confidence.rawValue)).tag(Optional(confidence))
                    }
                }
                .pickerStyle(.menu)
                if let scanned = model.lastScannedAt {
                    field("lastScan", DisplayFormat.dateTime(scanned, l10n.language))
                }
                ViewThatFits(in: .horizontal) {
                    HStack { scanActions }
                    VStack(alignment: .leading) { scanActions }
                }
            }
        }
    }

    @ViewBuilder private var scanActions: some View {
        Button(label("scan")) { Task { await model.scan() } }
            .buttonStyle(.bordered)
            .disabled(blocked)
        if model.canBulkRemove {
            Button(label("bulk")) { Task { await model.previewBulk() } }
                .buttonStyle(.bordered)
                .disabled(blocked || model.isLoading)
        }
    }

    @ViewBuilder private var results: some View {
        if model.collection != nil {
            playlistResults
        } else if model.showTrash {
            if model.trash.isEmpty { empty("emptyTrash") }
            ForEach(model.trash) { item in
                FanousCard {
                    VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                        localized(item.video.title).font(.headline)
                        field("removed", DisplayFormat.dateTime(item.removedAt, l10n.language))
                        field("restoreUntil", DisplayFormat.dateTime(item.restorableUntil, l10n.language))
                        if item.canRestore {
                            Button(label("restore")) { Task { await model.restore(item) } }
                                .disabled(blocked)
                        }
                    }
                }
            }
        } else {
            if model.groups.isEmpty { empty("empty") }
            ForEach(model.groups) { group in
                FanousCard {
                    VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                        Text(label(group.confidence.rawValue))
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, FanousScale.spacingSm)
                            .padding(.vertical, 4)
                            .background(.regularMaterial, in: Capsule())
                        if let keeper = group.members.first(where: { $0.id == group.keeperID }) {
                            HStack(alignment: .top, spacing: FanousScale.spacingMd) {
                                thumbnail(keeper).frame(width: 88)
                                VStack(alignment: .leading, spacing: 4) {
                                    localized(keeper.title).font(.headline)
                                    localized(keeper.channel).font(.subheadline)
                                }
                            }
                        }
                        Button(label("compare")) { Task { await model.compare(group.id) } }
                            .accessibilityIdentifier("duplicates.compare.\(group.id)")
                            .buttonStyle(.bordered)
                            .disabled(blocked)
                    }
                }
            }
        }
    }

    @ViewBuilder private var jobStatus: some View {
        if let job = model.job {
            FanousCard {
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                    Text(job.status == .running && job.kind == .scan ? label("scanning") : label(jobStatusKey(job)))
                        .accessibilityAddTraits(.updatesFrequently)
                    if let total = job.total, total > 0, job.status.isActive {
                        ProgressView(value: Double(job.processed), total: Double(total))
                            .accessibilityValue(number(job.processed) + " / " + number(total))
                    }
                    if let code = job.errorCode { Text(errorMessage(code)) }
                    if model.canRetryJob {
                        Button(label("retry")) { Task { await model.retryJob() } }
                    }
                }
            }
            .accessibilityIdentifier("duplicates.job")
        }
    }

    private func jobStatusKey(_ job: DuplicateJob) -> String {
        job.status == .retrying ? "running" : job.status.rawValue
    }

    private func errorView(_ code: String) -> some View {
        FanousCard {
            VStack(alignment: .leading) {
                Text(errorMessage(code))
                Button(label("retry")) { Task { await model.load() } }
            }
        }
    }

    private func errorMessage(_ code: String) -> String {
        switch code {
        case "authentication_required", "unauthorized": label("authentication_required")
        case "forbidden", "deleted_by_admin": label("forbidden")
        case "not_found", "not_deleted": label("not_found")
        case "feature_off", "stale_revision", "preview_expired", "restore_window_expired", "rate_limited",
            "ineligible_selection", "invalid_cursor", "invalid_request", "idempotency_conflict", "job_in_progress":
            label(code)
        default: label("error")
        }
    }

    private func localized(_ value: LocalizedText) -> some View {
        let display = value.value(for: l10n.language, fallback: "")
        let language: AppLanguage = display.isEmpty ? (l10n.language == .ar ? .en : .ar) : l10n.language
        let alternate = value.value(for: language, fallback: "")
        return VStack(alignment: .leading, spacing: 4) {
            if language != l10n.language {
                Text(label(language == .en ? "english" : "arabic")).font(.caption)
            }
            Text(verbatim: display.isEmpty ? alternate : display)
                .environment(\.layoutDirection, language.isRTL ? .rightToLeft : .leftToRight)
        }
        .padding(.vertical, 4)
    }

    private func thumbnail(_ video: DuplicateVideo) -> some View {
        ThumbnailImage(url: l10n.language == .ar ? video.arabicThumbnailURL ?? video.thumbnailURL : video.thumbnailURL)
            .accessibilityHidden(true)
    }

    private func empty(_ key: String) -> some View {
        FanousCard { Text(label(key)).frame(maxWidth: .infinity, alignment: .leading) }
    }

    private func field(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label(key)).font(.subheadline.weight(.semibold))
            Text(verbatim: value)
        }
        .accessibilityElement(children: .combine)
    }

    private var direction: LayoutDirection { l10n.language.isRTL ? .rightToLeft : .leftToRight }

    private func label(_ key: String) -> String { l10n("duplicates." + key) }
    private func number(_ value: Int) -> String { DisplayFormat.number(value, l10n.language) }
}

private extension DuplicatesView {
    @ViewBuilder var playlistResults: some View {
        let removalIDs = Set(model.playlistSelection.flatMap(\.removeEntryIDs))
        if model.entries.isEmpty { empty("emptyEntries") }
        ForEach(model.entries) { group in
            let keeper = model.entryKeepers[group.id] ?? group.suggestedKeeperEntryID
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                if let video = group.video {
                    localized(video.title).font(.headline).accessibilityAddTraits(.isHeader)
                } else {
                    Text(label("unavailable")).font(.headline).accessibilityAddTraits(.isHeader)
                }
                ForEach(group.entries) { entry in
                    playlistRow(entry, in: group, keeper: keeper, removing: removalIDs.contains(entry.id))
                }
            }
        }
        if !model.entries.isEmpty {
            Button(label("removeEntries")) { confirmingRemoval = true }
                .buttonStyle(FanousButtonStyle(.primary, size: .tenFoot))
                .disabled(blocked)
        }
    }

    func playlistRow(
        _ entry: DuplicateEntry, in group: DuplicateEntries, keeper: String, removing: Bool
    ) -> some View {
        FanousCard {
            let layout =
                typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: FanousScale.spacingSm))
                : AnyLayout(HStackLayout(alignment: .top, spacing: FanousScale.spacingMd))
            layout {
                if let video = group.video {
                    thumbnail(video).frame(width: 96)
                } else {
                    ThumbnailImage(url: nil).frame(width: 96).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                    let position = l10n("duplicates.entryPosition", number(entry.position))
                    let added = entry.addedAt.map { l10n("duplicates.entryAdded", DisplayFormat.shortDay($0, l10n.language)) }
                    Text([position, added].compactMap { $0 }.joined(separator: " · "))
                    if keeper == entry.id {
                        Text(label("entryKeeper"))
                    } else {
                        if removing { Text(label("entryRemove")) }
                        Button(label("keepEntry")) { model.keepEntry(entry, in: group) }
                            .buttonStyle(.bordered)
                            .disabled(blocked)
                            #if os(tvOS)
                                // The button with the focus grows: room for it under the words.
                                .padding(.vertical, FanousScale.spacingSm)
                            #endif
                    }
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    var comparisonView: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 680 && !typeSize.isAccessibilitySize
            ScrollView {
                VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                    if let error = model.errorCode { errorView(error) }
                    if let group = model.comparison {
                        let layout =
                            wide && group.members.count == 2
                            ? AnyLayout(HStackLayout(alignment: .top, spacing: FanousScale.spacingMd))
                            : AnyLayout(VStackLayout(alignment: .leading, spacing: FanousScale.spacingMd))
                        layout { ForEach(group.members) { member($0, in: group, wide: wide) } }
                        if wide { comparisonActions(group) }
                    }
                }
                .padding(FanousScale.spacingLg)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !wide, let group = model.comparison {
                    VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                        if group.canRemove && model.selected.isEmpty {
                            Text(label("selectHint")).font(.footnote)
                        }
                        comparisonActions(group)
                    }
                    .padding(.horizontal, FanousScale.spacingLg)
                    .padding(.vertical, FanousScale.spacingSm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Fanous.surfaceRaised)
                }
            }
        }
        .fanousPage()
        .environment(\.layoutDirection, direction)
    }

    func comparisonActions(_ group: DuplicateGroup) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack { comparisonButtons(group) }
                .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: FanousScale.spacingXs) { comparisonButtons(group) }
        }
    }

    @ViewBuilder func comparisonButtons(_ group: DuplicateGroup) -> some View {
        Button(label("dismiss")) { Task { await model.dismiss() } }
            .buttonStyle(.bordered)
            .disabled(blocked)
        if group.canRemove {
            Button(label("move"), role: .destructive) { Task { await model.remove() } }
                .buttonStyle(FanousButtonStyle(.primary))
                .disabled(blocked || model.selected.isEmpty)
        }
    }

    func member(_ video: DuplicateVideo, in group: DuplicateGroup, wide: Bool) -> some View {
        FanousCard {
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) {
                if wide {
                    thumbnail(video)
                    localized(video.title).font(.headline)
                } else {
                    HStack(alignment: .top, spacing: FanousScale.spacingSm) {
                        thumbnail(video).frame(width: typeSize.isAccessibilitySize ? 72 : 112)
                        localized(video.title).font(.headline)
                    }
                }
                memberActions(video, in: group)
                if typeSize.isAccessibilitySize {
                    metadataFirstColumn(video)
                    metadataSecondColumn(video)
                } else {
                    HStack(alignment: .top, spacing: FanousScale.spacingMd) {
                        VStack(alignment: .leading, spacing: FanousScale.spacingSm) { metadataFirstColumn(video) }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .leading, spacing: FanousScale.spacingSm) { metadataSecondColumn(video) }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                playlistMemberships(video.playlists)
            }
        }
    }

    @ViewBuilder func metadataFirstColumn(_ video: DuplicateVideo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label("channel")).font(.subheadline.weight(.semibold))
            localized(video.channel)
        }
        field(
            "duration",
            video.durationSeconds.map {
                DisplayFormat.duration(Double($0), l10n.language)
            } ?? label("unknown"))
        field("sourceSize", video.sizeBytes.map { DisplayFormat.fileSize($0, l10n.language) } ?? label("unknown"))
    }

    @ViewBuilder func metadataSecondColumn(_ video: DuplicateVideo) -> some View {
        field(
            "uploaded",
            video.uploadedAt.map { DisplayFormat.date($0, .dateTime.year().month().day(), l10n.language) }
                ?? label("unknown"))
        field("views", DisplayFormat.count(video.views, l10n.language))
        field("captions", captionNames(video.captionLanguages))
    }

    @ViewBuilder func memberActions(_ video: DuplicateVideo, in group: DuplicateGroup) -> some View {
        if video.id == group.keeperID {
            Text(label("keeper")).font(.headline)
        } else if !group.crossChannel {
            Button(label("keep")) { Task { await model.pin(video.id) } }
                .buttonStyle(.bordered)
                .disabled(blocked)
            if group.canRemove && video.canRemove {
                Button(label(model.selected.contains(video.id) ? "unselect" : "select")) { model.toggle(video) }
                    .buttonStyle(.bordered)
                    .accessibilityAddTraits(model.selected.contains(video.id) ? .isSelected : [])
                    .disabled(blocked)
            }
        }
    }

    func captionNames(_ languages: [String]?) -> String {
        guard let languages else { return label("unknown") }
        guard !languages.isEmpty else { return label("none") }
        let names = languages.map { code in
            let name = l10n.language.locale.localizedString(forLanguageCode: code)
            return name == code ? label("unknown") : name ?? label("unknown")
        }
        return names.joined(separator: l10n.language.isRTL ? "، " : ", ")
    }

    @ViewBuilder func playlistMemberships(_ playlists: [LocalizedText]?) -> some View {
        if let playlists, !playlists.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(label("memberships")).font(.subheadline.weight(.semibold))
                ForEach(Array(playlists.enumerated()), id: \.offset) { _, playlist in localized(playlist) }
            }
        } else {
            field("memberships", label(playlists == nil ? "unknown" : "none"))
        }
    }

}
