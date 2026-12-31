import AUNCoreBridge
import AUNDesign
import SwiftUI

/// Edit one video's details, see its numbers, or delete it.
struct VideoEditView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    let model: ContentModel
    let video: StudioVideo
    let onDelete: ([String]) -> Void
    /// "Upload again" on a failed upload; nil where this role or plan can't upload.
    var onUploadAgain: ((StudioVideo) -> Void)?
    @State private var title: String
    @State private var description: String
    @State private var isPublic: Bool
    @State private var category: VideoCategory?
    @State private var language: VideoLanguage?
    @State private var tags: TagFieldModel
    @State private var saving = false
    @State private var collaborators: CollaboratorsModel?

    init(
        model: ContentModel, video: StudioVideo, onDelete: @escaping ([String]) -> Void,
        onUploadAgain: ((StudioVideo) -> Void)? = nil
    ) {
        self.model = model
        self.video = video
        self.onDelete = onDelete
        self.onUploadAgain = onUploadAgain
        _title = State(initialValue: video.title)
        _description = State(initialValue: video.description ?? "")
        _isPublic = State(initialValue: video.isPublic)
        _category = State(initialValue: video.category.flatMap(VideoCategory.init(rawValue:)))
        _language = State(initialValue: video.language.flatMap(VideoLanguage.init(rawValue:)))
        _tags = State(initialValue: TagFieldModel(tags: video.tags))
        _collaborators = State(initialValue: model.collaborators(of: video))
    }

    /// Only the fields that changed, as the web sends them.
    private var edit: VideoEdit {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return VideoEdit(
            title: trimmedTitle != video.title ? trimmedTitle : nil,
            description: description != (video.description ?? "") ? description : nil,
            isPublic: isPublic != video.isPublic ? isPublic : nil,
            category: category?.rawValue != video.category ? category?.rawValue : nil,
            tags: tags.tags != video.tags ? tags.tags : nil,
            language: language?.rawValue != video.language ? language?.rawValue : nil)
    }

    private var hasDetailChanges: Bool { edit != VideoEdit() }
    private var hasChanges: Bool { hasDetailChanges || !tags.text.isEmpty || collaborators?.hasChanges == true }

    private var tagContext: TagContext { TagContext(video: video, title: title, description: description) }

    var body: some View {
        NavigationStack {
            Form {
                if model.retryOffered(video) != nil || (FailureText.reason(video, l10n) != nil && !video.needsUploadAgain) {
                    Section { FailureNotice(model: model, video: video) { dismiss() } }.studioRows()
                }
                if let onUploadAgain, video.needsUploadAgain {
                    // The editor offers it too, as Desktop's does.
                    Section {
                        Text(FailureText.reason(video, l10n) ?? l10n("studio.reupload.editBanner"))
                            .fanousFont(.body).foregroundStyle(Fanous.errorText)
                        Button {
                            onUploadAgain(video)
                        } label: {
                            Label(l10n("studio.reupload.action"), systemImage: "arrow.up.circle")
                        }
                        .buttonStyle(FanousButtonStyle(.primary))
                        .accessibilityIdentifier("edit-upload-again")
                    }.studioRows()
                }
                Section {
                    TextField(l10n("studio.edit.title"), text: $title, prompt: fanousPrompt(l10n("studio.edit.title")))
                        .fanousFormFieldAlignment()
                        .accessibilityIdentifier("edit-title")
                    TextField(
                        l10n("studio.upload.description"), text: $description,
                        prompt: fanousPrompt(descriptionPrompt), axis: .vertical
                    )
                    .lineLimit(3...10)
                    .fanousFormFieldAlignment()
                    .accessibilityIdentifier("edit-description")
                    Toggle(l10n("visibility.public"), isOn: $isPublic).accessibilityIdentifier("edit-public")
                    Picker(l10n("studio.upload.category"), selection: $category) {
                        Text(l10n("studio.upload.none")).tag(VideoCategory?.none)
                        ForEach(VideoCategory.allCases, id: \.self) {
                            Text(l10n("category.\($0.rawValue)")).tag(VideoCategory?.some($0))
                        }
                    }
                    Picker(l10n("studio.upload.language"), selection: $language) {
                        Text(l10n("studio.upload.none")).tag(VideoLanguage?.none)
                        ForEach(VideoLanguage.allCases, id: \.self) {
                            Text(l10n("videoLanguage.\($0.rawValue)")).tag(VideoLanguage?.some($0))
                        }
                    }
                    TagField(model: tags, label: l10n("studio.upload.tags"), identifier: "edit-tags")
                }
                .studioRows()
                if let collaborators, collaborators.phase != .hidden {
                    CollaboratorsField(model: collaborators, isForKids: video.madeForKids)
                }
                #if os(iOS)
                    // The Mac has a Captions section in its sidebar.
                    Section {
                        NavigationLink(l10n("studio.captions.title")) {
                            CaptionsPanel(services: model.services, channelID: model.channelID, video: video)
                                .fanousPage()
                                .navigationTitle(l10n("studio.captions.title"))
                                .navigationBarTitleDisplayMode(.inline)
                                .toolbar(.visible, for: .navigationBar)
                        }
                        .accessibilityIdentifier("edit-captions")
                    }
                    .studioRows()
                #endif
                if model.showsStats() {
                    Section {
                        VideoStatsView(services: model.services, videoID: video.id, onFeatureOff: model.onStatsOff)
                    } header: {
                        Text(l10n("studio.analytics.title")).fanousSectionText()
                    }
                    .studioRows()
                }
                if model.canDelete() {
                    Section {
                        Button(l10n("studio.content.delete"), role: .destructive) { onDelete([video.id]) }
                            .foregroundStyle(Fanous.errorText)
                            .accessibilityIdentifier("edit-delete")
                    } footer: {
                        Text(l10n("studio.content.deleteFooter", DisplayFormat.number(DeletedVideo.restoreDays, l10n.language)))
                            .fanousSectionText()
                    }
                    .studioRows()
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .fanousPage()
            .tagSuggestions(tags, from: model.tagSource, for: tagContext)
            .showsProblems(of: collaborators)
            .scrollsToCollaborators()
            #if os(iOS)
                // The heading is the page's own, and the buttons are at the bottom: nothing is left for the bar.
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .top, spacing: 0) { heading }
            #else
                .navigationTitle(l10n("studio.edit.heading"))
            #endif
            .sheetActions(cancelIdentifier: "edit-cancel", hasDraft: hasChanges, isSending: saving) { saveButton }
        }
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        .task { await collaborators?.load() }
        #if os(macOS)
            .frame(width: collaborators == nil ? 560 : 640, height: 520)
        #endif
    }

    private var descriptionPrompt: String {
        #if os(macOS)
            l10n("studio.edit.descriptionPrompt")
        #else
            l10n("studio.upload.description")
        #endif
    }

    private var saveButton: some View {
        Button(l10n("studio.edit.save")) {
            guard tags.commitToSave() else { return }
            guard hasChanges else { return dismiss() }
            Task {
                saving = true
                if await save() { dismiss() }
                saving = false
            }
        }
        .disabled(!hasChanges || saving || title.trimmingCharacters(in: .whitespaces).isEmpty)
        .accessibilityIdentifier("edit-save")
    }

    /// Everything on the page with one press. It stays open while a channel needs another look.
    private func save() async -> Bool {
        if hasDetailChanges, await !model.save(video.id, edit) { return false }
        guard let collaborators, collaborators.hasChanges else { return true }
        guard await collaborators.save() == .done else { return false }
        if !hasDetailChanges { model.message = ("studio.content.saved", []) }
        return true
    }

    #if os(iOS)
        private var heading: some View {
            Text(l10n("studio.edit.heading"))
                .font(.title2.bold())
                .foregroundStyle(Fanous.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(FanousScale.spacingLg)
                .background(Fanous.background)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("edit-heading")
        }
    #endif
}

/// Visibility, category and tags for every selected video (`bulk-update`). Untouched fields stay as they are.
struct BulkEditView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    let model: ContentModel
    @State private var visibility: UploadVisibility?
    @State private var category: VideoCategory?
    /// The selected videos' tags get some more and lose some, or are all replaced.
    @State private var replacesTags = false
    @State private var addTags = TagFieldModel()
    @State private var removeTags = TagFieldModel(onlyChannelTags: true)
    @State private var newTags = TagFieldModel()

    private var tagFields: [TagFieldModel] { replacesTags ? [newTags] : [addTags, removeTags] }

    private func list(_ field: TagFieldModel) -> [String]? {
        tagFields.contains { $0 === field } && !field.tags.isEmpty ? field.tags : nil
    }

    private var changes: BulkChanges {
        BulkChanges(
            isPublic: visibility.map { $0 == .public }, category: category?.rawValue, addTags: list(addTags),
            removeTags: list(removeTags), replaceTags: list(newTags))
    }

    private var hasChanges: Bool { !changes.isEmpty || tagFields.contains { !$0.tags.isEmpty || !$0.text.isEmpty } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(l10n("studio.upload.visibility"), selection: $visibility) {
                        Text(l10n("studio.bulk.unchanged")).tag(UploadVisibility?.none)
                        Text(l10n("visibility.public")).tag(UploadVisibility?.some(.public))
                        Text(l10n("visibility.private")).tag(UploadVisibility?.some(.private))
                    }
                    .accessibilityIdentifier("bulk-visibility")
                    Picker(l10n("studio.upload.category"), selection: $category) {
                        Text(l10n("studio.bulk.unchanged")).tag(VideoCategory?.none)
                        ForEach(VideoCategory.allCases, id: \.self) {
                            Text(l10n("category.\($0.rawValue)")).tag(VideoCategory?.some($0))
                        }
                    }
                    .accessibilityIdentifier("bulk-category")
                    Picker(l10n("studio.upload.tags"), selection: $replacesTags) {
                        Text(l10n("studio.bulk.changeTags")).tag(false)
                        Text(l10n("studio.bulk.replaceTags")).tag(true)
                    }
                    .accessibilityIdentifier("bulk-tags-mode")
                    if replacesTags {
                        TagField(model: newTags, label: l10n("studio.bulk.newTags"), identifier: "bulk-replace-tags")
                    } else {
                        TagField(model: addTags, label: l10n("studio.bulk.addTags"), identifier: "bulk-add-tags")
                        TagField(model: removeTags, label: l10n("studio.bulk.removeTags"), identifier: "bulk-remove-tags")
                    }
                } footer: {
                    Text(DisplayFormat.counted(model.selection.count, "studio.bulk.footer", l10n))
                        .fanousSectionText()
                }
                .studioRows()
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .fanousPage()
            .tagSuggestions(addTags, from: model.tagSource)
            .tagSuggestions(removeTags, from: model.tagSource)
            .tagSuggestions(newTags, from: model.tagSource)
            .navigationTitle(l10n("studio.content.bulkEdit"))
            .sheetActions(cancelIdentifier: "bulk-cancel", hasDraft: hasChanges) {
                Button(l10n("studio.bulk.apply")) {
                    guard tagFields.allSatisfy({ $0.commitToSave() }) else { return }
                    let changes = changes
                    dismiss()
                    Task { await model.bulkUpdate(changes) }
                }
                .disabled(changes.isEmpty && !tagFields.contains(where: \.hasTags))
                .accessibilityIdentifier("bulk-apply")
            }
        }
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        #if os(macOS)
            .frame(minWidth: 480, minHeight: 360)
        #endif
    }
}

/// Publish the selection one after another from a start time (`bulk-schedule`).
struct BulkScheduleView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    let model: ContentModel
    /// The time it opened with.
    @State private var offered: Date
    @State private var start: Date
    @State private var intervalHours = 24

    init(model: ContentModel) {
        self.model = model
        let offered = UploadComposer.earliestSchedule()
        _offered = State(initialValue: offered)
        _start = State(initialValue: offered)
    }

    private var hasChanges: Bool { start != offered || intervalHours != 24 }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(
                        l10n("studio.upload.publishAt"), selection: $start,
                        in: Date().addingTimeInterval(UploadComposer.minimumLead)...
                    )
                    .dateFields(l10n)
                    .accessibilityIdentifier("bulk-schedule-start")
                    Stepper(
                        DisplayFormat.counted(intervalHours, "studio.upload.interval", l10n),
                        value: $intervalHours, in: 0...168)
                } footer: {
                    Text(l10n("studio.upload.scheduleHelp")).fanousSectionText()
                }
                .studioRows()
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .fanousPage()
            .navigationTitle(l10n("studio.content.bulkSchedule"))
            .sheetActions(cancelIdentifier: "bulk-schedule-cancel", hasDraft: hasChanges) {
                Button(l10n("studio.bulk.apply")) {
                    let (start, minutes) = (start, intervalHours * 60)
                    dismiss()
                    Task { await model.bulkSchedule(startAt: start, intervalMinutes: minutes) }
                }
                .accessibilityIdentifier("bulk-schedule-apply")
            }
        }
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        #if os(macOS)
            .frame(minWidth: 420, minHeight: 260)
        #endif
    }
}

/// Add the selection to one of the channel's playlists.
struct PlaylistPickView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    let model: ContentModel
    @State private var playlists: [StudioPlaylist] = []
    @State private var state: LoadState = .loading

    enum LoadState { case loading, loaded, failed }

    var body: some View {
        NavigationStack {
            // Opens with the channel's playlists: a loader, then the list, an empty state, or an error with retry.
            Group {
                switch state {
                case .loading: ThemeLoader().frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed: ErrorStateView { Task { await load() } }
                case .loaded where playlists.isEmpty:
                    EmptyStateView(title: l10n("studio.upload.noPlaylists"), message: l10n("studio.playlists.emptyMessage"))
                case .loaded: list
                }
            }
            .fanousPage()
            .navigationTitle(l10n("studio.content.bulkPlaylist"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(l10n("common.cancel")) { dismiss() } } }
            .task { await load() }
        }
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        #if os(macOS)
            .frame(minWidth: 420, minHeight: 360)
        #endif
    }

    private var list: some View {
        List {
            ForEach(playlists) { playlist in
                Button {
                    dismiss()
                    Task { await model.addSelection(toPlaylist: playlist.id) }
                } label: {
                    Label(playlist.displayTitle(l10n.language), systemImage: playlist.isPublic ? "list.bullet" : "lock")
                }
                .accessibilityIdentifier("pick-playlist-\(playlist.id)")
            }
            .listRowBackground(Rectangle().fill(Fanous.surface))
        }
        .scrollContentBackground(.hidden)
    }

    private func load() async {
        state = .loading
        do {
            playlists = try await model.services.studio.playlists(channelID: model.channelID, accountID: model.accountID)
            state = .loaded
        } catch {
            state = .failed
        }
    }
}
