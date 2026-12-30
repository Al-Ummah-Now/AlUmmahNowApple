import AUNCoreBridge
import AUNDesign
import SwiftUI

#if os(iOS)
    import PhotosUI
#endif

struct UploadFieldAlignment: ViewModifier {
    @Environment(\.l10n) private var l10n

    func body(content: Content) -> some View {
        #if os(iOS)
            // An explicit edge also aligns the placeholder when the keyboard language differs from Studio’s.
            content.multilineTextAlignment(.trailing)
                .environment(\.layoutDirection, l10n.language.isRTL ? .leftToRight : .rightToLeft)
        #else
            content.fanousFormFieldAlignment()
        #endif
    }
}

/// Upload one video or many: pick files, set values for all of them, follow the queue.
struct UploadView: View {
    @State private var needsSignIn = false
    @Environment(\.l10n) private var l10n
    let session: StudioSession
    private var composer: UploadComposer { session.composer }
    @State private var filePick: UUID?
    @State private var importing = false
    /// A picked video that did not fit on the device.
    @State private var noRoom: NotEnoughSpace?
    #if os(iOS)
        @State private var photoPick: UUID?
        @State private var showingPhotos = false
        @State private var photoPicks: [PhotosPickerItem] = []
        @State private var loadingPhotos = false
    #endif

    /// Why this account cannot upload at all: its videos data is pending deletion, or it is banned. Without a creator
    /// tier there is no Upload tab (`StudioSession.shows(.upload)`), so this screen never explains tiers.
    private var uploadRefusal: Refusal? { session.accountState }

    var body: some View {
        if session.channel == nil {
            FirstChannelView(session: session)
        } else {
            upload
        }
    }

    private var upload: some View {
        let request = composer.playlistRequest(channelID: session.channel?.id)
        // Two columns when there is room (iPad landscape, Mac): the files, send and queue beside Set for all. One
        // column otherwise, in the same order as before.
        return GeometryReader { proxy in
            let gate = session.creatorTerms.gate
            let twoColumns = gate == nil && proxy.size.width >= 900 && setForAllShown
            HStack(alignment: .top, spacing: 0) {
                // The gate opens in the same form, from its top: another scroll view would lose the header's light
                // status bar.
                ScrollViewReader { scroll in
                    Form {
                        if let gate {
                            termsGate(gate, scroll)
                        } else {
                            mainSections(includingSetForAll: !twoColumns)
                        }
                    }
                    .formStyle(.grouped)
                    .scrollContentBackground(.hidden)
                    #if os(iOS)
                        .contentMargins(.bottom, footerScrollMargin, for: .scrollContent)
                    #endif
                    .onChange(of: session.needsCreatorTerms) { _, needed in
                        if needed { scroll.scrollTo(Self.gateRow, anchor: .top) }
                    }
                }
                .scrollsToCollaborators()
                if twoColumns {
                    Form { setForAll }.formStyle(.grouped).scrollContentBackground(.hidden)
                        .scrollsToCollaborators()
                        .frame(width: min(520, proxy.size.width * 0.45))
                }
            }
        }
        .uploadSignInPrompt($needsSignIn, session: session)
        .fanousPage()
        .tagSuggestions(
            composer.tags, from: tagSource,
            for: composer.tagContext(channelName: session.channel?.displayName(l10n.language) ?? "", language: l10n.language)
        )
        .navigationTitle(l10n("studio.upload.title"))
        .keepsCurrent(
            after: session.uploads.videoChanges, isProcessing: { session.uploads.isProcessing(of: session.account?.id) }
        ) {
            await session.uploads.askOutcomes(of: session.account?.id)
            return true
        }
        .task {
            let count = SampleVideos.requestedCount()
            guard count > 0, composer.files.isEmpty else { return }
            let generation = composer.pickGeneration
            let samples = await SampleVideos.make(count: count, language: l10n.language)
            composer.add(samples.compactMap { PickedVideo.make(file: $0, ownsFile: true) }, from: generation)
        }
        .task(id: request) { await loadPlaylists(request) }
        .fileImporter(
            isPresented: $importing, allowedContentTypes: StudioVideoFileTypes.allowed, allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result { addFiles(urls, from: filePick) }
        }
        .alert(
            l10n("studio.upload.noRoom.title"),
            isPresented: Binding(get: { noRoom != nil }, set: { if !$0 { noRoom = nil } }),
            presenting: noRoom
        ) { _ in
            Button(l10n("common.done")) {}
        } message: { noRoom in
            Text(noRoom.message(l10n))
        }
        #if os(macOS)
            .dropDestination(for: URL.self) { urls, _ in
                let picked = urls.compactMap { try? Self.importFile($0) }
                composer.add(picked, from: composer.pickGeneration)
                return !picked.isEmpty
            }
        #endif
        #if os(iOS)
            .photosPicker(isPresented: $showingPhotos, selection: $photoPicks, matching: .videos, preferredItemEncoding: .current)
            .onChange(of: photoPicks) { _, items in
                let generation = photoPick
                Task { await loadPhotos(items, from: generation) }
            }
        #endif
    }

    private var tagSource: TagSource? {
        session.channel.map { TagSource(channelID: $0.id, accountID: session.account?.id, services: session.services) }
    }

    #if os(iOS)
        /// Extra scroll room for the channel note to clear the floating iPhone tab bar and its scroll-edge fade.
        private var footerScrollMargin: CGFloat? {
            if #available(iOS 26, *), UIDevice.current.userInterfaceIdiom == .phone, setForAllShown {
                return 80
            }
            return nil
        }
    #endif

    private static let gateRow = "creator-terms-row"

    /// The Terms wait for an agreement: the gate, and the uploads that wait with it.
    @ViewBuilder private func termsGate(_ gate: CreatorTerms.Gate, _ scroll: ScrollViewProxy) -> some View {
        Section {
            CreatorTermsGateView(session: session, gate: gate)
                .id(Self.gateRow)
                .listRowInsets(EdgeInsets(top: 16, leading: 16, bottom: 36, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        UploadQueueSection(session: session) { withAnimation { scroll.scrollTo(Self.gateRow, anchor: .top) } }.studioRows()
    }

    /// Set for all is shown once there are files to send to a channel.
    private var setForAllShown: Bool { uploadRefusal == nil && session.channel != nil && !composer.files.isEmpty }

    @ViewBuilder private var setForAll: some View {
        if setForAllShown, let channel = session.channel {
            let request = composer.playlistRequest(channelID: channel.id)
            SetForAllSection(composer: composer, channel: channel, canPreEncode: session.uploads.canPreEncode) {
                Task { await loadPlaylists(request) }
            }
            if session.shows(.collaborations), channel.can("video.edit") {
                UploadCollaborators(session: session, composer: composer, channelID: channel.id).id(channel.id)
            }
        }
    }

    private func loadPlaylists(_ request: UploadComposer.PlaylistRequest?) async {
        guard let request, request.accountID == session.account?.id,
            request == composer.playlistRequest(channelID: session.channel?.id)
        else { return }
        await composer.loadPlaylists(channelID: request.channelID, studio: session.services.studio)
    }

    @ViewBuilder private func mainSections(includingSetForAll: Bool) -> some View {
        if let refusal = uploadRefusal {
            // The server would refuse every upload; say why instead of offering the picker.
            let key = StudioFailure.refusalMessage(refusal) ?? "studio.error.generic"
            Text(l10n(key)).foregroundStyle(Fanous.textSecondary).studioRows()
                .accessibilityIdentifier("upload-refused")
        } else if let channel = session.channel {
            filesSection.studioRows()
            // What is already on its way stands before the new files' settings: Start upload ends the page.
            UploadQueueSection(session: session).studioRows()
            if !composer.files.isEmpty {
                if includingSetForAll { setForAll }
                sendSection(channel).studioRows()
            }
        }
        if uploadRefusal != nil || session.channel == nil { UploadQueueSection(session: session).studioRows() }
    }

    // MARK: Files

    @ViewBuilder private var pickButtons: some View {
        #if os(iOS)
            if loadingPhotos { ProgressView().accessibilityLabel(l10n("common.loading")) }
        #endif
        Button {
            filePick = composer.pickGeneration
            importing = true
        } label: {
            Label(l10n("studio.upload.fromFiles"), systemImage: "folder")
        }
        #if os(iOS)
            .buttonStyle(FanousButtonStyle(.secondary))
        #else
            .buttonStyle(FanousButtonStyle(.primary))
        #endif
        .accessibilityIdentifier("upload-files")
        #if os(iOS)
            Button {
                photoPick = composer.pickGeneration
                showingPhotos = true
            } label: {
                Label(l10n("studio.upload.fromPhotos"), systemImage: "photo.on.rectangle")
            }
            .buttonStyle(FanousButtonStyle(.primary))
            .accessibilityIdentifier("upload-photos")
        #endif
    }

    private var filesSection: some View {
        Section {
            ForEach(composer.files) { file in
                FileRow(composer: composer, id: file.id, channelName: session.channel?.displayName(l10n.language) ?? "")
            }
            // The pick actions at the trailing end (owner rule); Photos is the gold one on iPhone and iPad. Below each other
            // where large text leaves no room.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: FanousScale.spacingSm) { pickButtons }
                VStack(alignment: .trailing, spacing: FanousScale.spacingMd) { pickButtons }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        } header: {
            FormHeader(l10n("studio.upload.files"))
        } footer: {
            if composer.files.isEmpty {
                #if os(macOS)
                    FormFooter(l10n("studio.upload.empty"))
                #else
                    FormFooter(l10n("studio.upload.emptyMobile"))
                #endif
            }
        }
    }

    private func sendSection(_ channel: StudioChannel) -> some View {
        Section {
            let problem = composer.problem()
            Text(l10n("studio.upload.channelNote", channel.displayName(l10n.language)))
                .fanousSectionText()
                .accessibilityIdentifier("upload-channel-note")
            if let problem, !composer.files.isEmpty {
                Text(l10n(problem, DisplayFormat.number(Int(UploadComposer.minimumLead / 60), l10n.language))).fanousFont(
                    .caption
                ).foregroundStyle(Fanous.errorText)
                    .accessibilityIdentifier("upload-problem")
            }
            // The tag field can be far from this button.
            ForEach(TagFieldText.messages(composer.tags.problems, l10n), id: \.self) { message in
                Text(message).fanousFont(.caption).foregroundStyle(Fanous.errorText)
                    .accessibilityIdentifier("upload-tag-problem")
            }
            Button {
                guard composer.tags.commitToSave(), let account = session.account else { return }
                Task {
                    let submitted = await session.submitUpload(for: account.id) {
                        guard session.channel?.id == channel.id else { return }
                        session.uploads.enqueue(
                            composer.makeJobs(channel: channel, accountID: account.id, language: l10n.language))
                    }
                    needsSignIn =
                        !submitted && session.account?.id == account.id && !session.accountBusy
                }
            } label: {
                Text(l10n("studio.upload.send", DisplayFormat.number(composer.files.count, l10n.language)))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(FanousButtonStyle(.primary))
            .disabled(problem != nil)
            .accessibilityIdentifier("upload-send")
        }
    }

    /// Keeps the files picked that fit on the device, and says which one did not.
    private func addFiles(_ urls: [URL], from generation: UUID?) {
        var picked: [PickedVideo] = []
        for url in urls {
            switch ImportOutcome({ try Self.importFile(url) }) {
            case .file(let file): if let file { picked.append(file) }
            case .noRoom(let shortfall): noRoom = noRoom ?? shortfall
            }
        }
        composer.add(picked, from: generation)
    }

    #if os(iOS)
        private func loadPhotos(_ items: [PhotosPickerItem], from generation: UUID?) async {
            guard !items.isEmpty else { return }
            loadingPhotos = true
            defer {
                loadingPhotos = false
                photoPicks = []
            }
            for item in items {
                guard let movie = try? await item.loadTransferable(type: PickedMovie.self) else { continue }
                guard let url = movie.url else {
                    // No room for this one: a smaller one picked with it may still fit.
                    noRoom = noRoom ?? movie.noRoom
                    continue
                }
                let staged = await Task.detached { Self.stage(url) }.value
                try? FileManager.default.removeItem(at: url)
                if case .failure(let shortfall)? = staged {
                    noRoom = noRoom ?? shortfall
                    continue
                }
                let moved = try? staged?.get()
                // Copying took a while: the account it was picked under may be gone.
                if let moved, let picked = PickedVideo.make(file: moved, ownsFile: true) {
                    composer.add([picked], from: generation)
                } else if let moved {
                    try? FileManager.default.removeItem(at: moved)
                }
            }
        }
    #endif
}

/// One picked file: its title as the pattern makes it, editable for this file only.
private struct FileRow: View {
    @Environment(\.l10n) private var l10n
    @Bindable var composer: UploadComposer
    let id: UUID
    let channelName: String

    var body: some View {
        // Looked up by id: the list can empty itself (after "Start upload") while this row is still drawn.
        if let index = composer.files.firstIndex(where: { $0.id == id }) {
            row(index, composer.files[index])
        }
    }

    private func row(_ index: Int, _ file: PickedVideo) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: FanousScale.spacingMd) {
            Image(systemName: "film").foregroundStyle(Fanous.accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
                TextField(
                    l10n("studio.upload.titleFor", file.fileName),
                    text: Binding(
                        get: { composer.files.first { $0.id == id }?.titleOverride ?? "" },
                        set: { value in
                            guard let current = composer.files.firstIndex(where: { $0.id == id }) else { return }
                            composer.files[current].titleOverride = value.isEmpty ? nil : value
                        }),
                    prompt: fanousPrompt(composer.title(at: index, channelName: channelName, language: l10n.language))
                )
                .modifier(UploadFieldAlignment())
                .accessibilityIdentifier("upload-title-\(index)")
                Text(
                    verbatim: DisplayFormat.meta(
                        [file.fileName, DisplayFormat.bytes(file.fileSize, l10n.language)], l10n.language)
                )
                .fanousFont(.caption).foregroundStyle(Fanous.textMuted)
            }
            Button {
                composer.remove(file.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Fanous.textSecondary)
            .accessibilityLabel(l10n("studio.upload.removeFile", file.fileName))
        }
    }
}

/// The Collaborators field for every video of the upload. The composer keeps the choice, so it stays with the draft.
private struct UploadCollaborators: View {
    @Bindable var composer: UploadComposer
    @State private var model: CollaboratorsModel

    init(session: StudioSession, composer: UploadComposer, channelID: String) {
        self.composer = composer
        _model = State(
            initialValue: CollaboratorsModel(
                item: nil, channelID: channelID, accountID: session.account?.id, service: session.services.collaborations,
                drafts: composer.settings.collaborators))
    }

    var body: some View {
        CollaboratorsField(model: model)
            .onChange(of: model.drafts) { _, drafts in composer.settings.collaborators = drafts }
            .onChange(of: composer.settings.collaborators) { _, drafts in model.replace(with: drafts) }
    }
}

/// The values every picked file gets.
private struct SetForAllSection: View {
    @Environment(\.l10n) private var l10n
    @Bindable var composer: UploadComposer
    let channel: StudioChannel
    /// Desktop Studio with Core's packaging can encode the renditions too (D11).
    var canPreEncode = false
    let retryPlaylists: () -> Void

    var body: some View {
        Section {
            HStack {
                TextField(
                    l10n("studio.upload.titlePattern"), text: $composer.settings.titlePattern,
                    prompt: fanousPrompt(l10n("studio.upload.titlePattern"))
                )
                .modifier(UploadFieldAlignment())
                .autocorrectionDisabled()
                .accessibilityIdentifier("upload-pattern")
                Menu {
                    ForEach(TitlePattern.tokens, id: \.self) { token in
                        Button(l10n("studio.token.\(token)")) { composer.settings.titlePattern += "{{\(token)}}" }
                    }
                } label: {
                    Label(l10n("studio.upload.insertToken"), systemImage: "curlybraces")
                }
                .accessibilityIdentifier("upload-token")
            }
            if composer.settings.titlePattern.contains("{{episode}}") {
                Stepper(
                    l10n(
                        "studio.upload.firstEpisode",
                        DisplayFormat.number(composer.settings.firstEpisode, l10n.language)),
                    value: $composer.settings.firstEpisode, in: 0...9999)
            }
            TextField(
                l10n("studio.upload.description"), text: $composer.settings.description,
                prompt: fanousPrompt(l10n("studio.upload.description")), axis: .vertical
            )
            .modifier(UploadFieldAlignment())
            .lineLimit(3...8)
            .accessibilityIdentifier("upload-description")
            Picker(l10n("studio.upload.category"), selection: $composer.settings.category) {
                Text(l10n("studio.upload.none")).tag(VideoCategory?.none)
                ForEach(VideoCategory.allCases, id: \.self) { Text(l10n("category.\($0.rawValue)")).tag(VideoCategory?.some($0)) }
            }
            .accessibilityIdentifier("upload-category")
            Picker(l10n("studio.upload.language"), selection: $composer.settings.language) {
                Text(l10n("studio.upload.none")).tag(VideoLanguage?.none)
                ForEach(VideoLanguage.allCases, id: \.self) {
                    Text(l10n("videoLanguage.\($0.rawValue)")).tag(VideoLanguage?.some($0))
                }
            }
            .accessibilityIdentifier("upload-language")
            Picker(l10n("studio.upload.visibility"), selection: $composer.settings.visibility) {
                ForEach(UploadVisibility.allCases, id: \.self) { Text(l10n("visibility.\($0.rawValue)")).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("upload-visibility")
            TagField(model: composer.tags, label: l10n("studio.upload.tags"), identifier: "upload-tags")
        } header: {
            FormHeader(l10n(composer.files.count > 1 ? "studio.upload.setForAll" : "studio.upload.details"))
        } footer: {
            FormFooter(l10n("studio.upload.tokensHelp"))
        }
        .studioRows()
        playlistsSection.studioRows()
        scheduleSection.studioRows()
        if canPreEncode { preEncodeSection.studioRows() }
    }

    /// Off by default; the server always encodes when this is off or anything goes wrong.
    private var preEncodeSection: some View {
        Section {
            Toggle(l10n("studio.upload.preEncode"), isOn: $composer.settings.preEncode)
                .accessibilityIdentifier("upload-preencode")
        } footer: {
            Text(l10n("studio.upload.preEncode.help")).fanousSectionText()
        }
    }

    @ViewBuilder private var playlistsSection: some View {
        Section {
            // The channel's playlists show as soon as the form opens: loading, then the list, empty or retry.
            if composer.playlistsLoading && composer.playlists.isEmpty {
                ProgressView().frame(maxWidth: .infinity).accessibilityLabel(l10n("common.loading"))
            } else if composer.playlistsFailed {
                HStack {
                    Text(l10n("common.error.load")).foregroundStyle(Fanous.errorText)
                    Spacer()
                    Button(l10n("common.retry"), action: retryPlaylists)
                        .accessibilityIdentifier("upload-playlists-retry")
                }
            } else if composer.playlists.isEmpty {
                Text(l10n("studio.upload.noPlaylists")).foregroundStyle(Fanous.textSecondary)
            }
            ForEach(composer.playlists) { playlist in
                Toggle(
                    isOn: Binding(
                        get: { composer.settings.playlistIDs.contains(playlist.id) },
                        set: { _ in composer.togglePlaylist(playlist.id) })
                ) {
                    Label(playlist.displayTitle(l10n.language), systemImage: playlist.isPublic ? "list.bullet" : "lock")
                }
                .accessibilityIdentifier("upload-playlist-\(playlist.id)")
            }
        } header: {
            Text(l10n("studio.upload.playlists")).fanousSectionText()
        }
    }

    @ViewBuilder private var scheduleSection: some View {
        Section {
            Toggle(l10n("studio.upload.schedule"), isOn: $composer.scheduleEnabled)
                .accessibilityIdentifier("upload-schedule")
            if composer.scheduleEnabled {
                DatePicker(
                    l10n("studio.upload.publishAt"),
                    selection: Binding(
                        get: { composer.settings.scheduleAt ?? UploadComposer.earliestSchedule() },
                        set: { composer.settings.scheduleAt = $0 }),
                    in: Date().addingTimeInterval(UploadComposer.minimumLead)...
                )
                .dateFields(l10n)
                .accessibilityIdentifier("upload-publish-at")
                if composer.files.count > 1 {
                    Stepper(
                        DisplayFormat.counted(composer.settings.scheduleIntervalMinutes / 60, "studio.upload.interval", l10n),
                        value: $composer.settings.scheduleIntervalMinutes, in: 0...(7 * 24 * 60), step: 60)
                }
            }
        } footer: {
            if composer.scheduleEnabled { Text(l10n("studio.upload.scheduleHelp")).fanousSectionText() }
        }
    }
}
