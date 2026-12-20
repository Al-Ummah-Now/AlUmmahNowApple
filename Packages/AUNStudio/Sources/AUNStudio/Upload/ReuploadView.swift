import AUNCoreBridge
import AUNDesign
import SwiftUI

#if os(iOS)
    import PhotosUI
#endif

/// "Upload again" for one failed video: what to look for, the pickers (and, on the Mac and iPad, a folder searched by
/// name as Desktop's "Find file"), the picked file's check, then its upload in the queue.
struct ReuploadView: View {
    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let session: StudioSession
    @State var model: ReuploadModel
    @State private var needsSignIn = false
    @State private var importing = false
    enum ImportMode { case file, folder }
    @State private var mode = ImportMode.file
    @State private var pickTask: Task<Void, Never>?
    #if os(iOS)
        @State private var photoPick: PhotosPickerItem?
    #endif

    private var blocked: String? {
        if let refusal = session.accountState { return StudioFailure.refusalMessage(refusal) }
        if let gate = session.creatorTerms.gate { return gate.updated ? "studio.terms.updatedBody" : "studio.terms.body" }
        if session.uploads.termsBlocked.contains(model.accountID) { return "studio.terms.body" }
        return session.uploads.accountBlocks[model.accountID].flatMap(StudioFailure.refusalMessage)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                    Text(model.video.displayTitle(l10n.language))
                        .fanousFont(.title)
                        .foregroundStyle(Fanous.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    if model.importingHit {
                        ProgressView(l10n("studio.reupload.preparing")).fanousFont(.body)
                    } else if model.showsProgress {
                        progress
                    } else if model.picked != nil {
                        pickedSection
                    } else {
                        lookForSection
                        if folderSearch { folderSection }
                    }
                    if let blocked { Text(l10n(blocked)).fanousFont(.body).foregroundStyle(Fanous.textSecondary) }
                    if let noRoom = model.noRoom {
                        Text(noRoom.message(l10n)).fanousFont(.body).foregroundStyle(Fanous.errorText)
                            .accessibilityIdentifier("reupload-no-room")
                    } else if let error = model.error {
                        Text(l10n(error)).fanousFont(.body).foregroundStyle(Fanous.errorText)
                            .accessibilityIdentifier("reupload-error")
                    }
                }
                .padding(FanousScale.spacingLg)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .fanousPage()
            .navigationTitle(l10n("studio.reupload.title"))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                #if os(iOS)
                    ToolbarItem(placement: .principal) {
                        Text(l10n("studio.reupload.title"))
                            .font(.headline).foregroundStyle(Fanous.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                    }
                #endif
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n("studio.reupload.close")) { dismiss() }.accessibilityIdentifier("reupload-close")
                }
            }
        }
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
        .fileImporter(isPresented: $importing, allowedContentTypes: mode == .folder ? [.folder] : StudioVideoFileTypes.allowed) {
            result in
            switch result {
            case .success(let url):
                pickTask?.cancel()
                if mode == .folder {
                    pickTask = Task { await model.search(folder: url) }
                } else {
                    pickTask = Task { await model.pickFile(url) }
                }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { model.picked(nil) }
            }
        }
        .uploadSignInPrompt($needsSignIn, session: session)
        .onDisappear {
            pickTask?.cancel()
            model.discardPick()
        }
        #if os(iOS)
            .onChange(of: photoPick) { _, item in
                guard let item else { return }
                pickTask?.cancel()
                pickTask = Task { await loadPhoto(item) }
            }
        #endif
        .accessibilityIdentifier("reupload")
    }

    /// The Mac and the iPad can read a folder the person chooses: its files are searched by name. The iPad goes by its
    /// idiom, since a form sheet is compact even on a large screen.
    private var folderSearch: Bool {
        #if os(macOS)
            true
        #else
            UIDevice.current.userInterfaceIdiom == .pad || sizeClass == .regular
        #endif
    }

    /// A file name reads left to right in every language; a title keeps its own direction.
    private func shown(_ text: String, fileName: Bool) -> String { fileName ? "\u{2066}\(text)\u{2069}" : text }

    /// A file name under the video's title, so smaller than it (body, as on Android): one line cut in the middle, where
    /// the extension and the camera's number stay; it wraps at accessibility text sizes. A title shown in its place
    /// gets two lines.
    private func nameText(_ text: String, fileName: Bool = true) -> some View {
        Text(text)
            .environment(\.layoutDirection, fileName || !l10n.language.isRTL ? .leftToRight : .rightToLeft)
            .fanousFont(.body).fontWeight(.semibold).foregroundStyle(Fanous.textPrimary)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : fileName ? 1 : 2)
            .truncationMode(fileName ? .middle : .tail)
    }

    private func card<Content: View>(_ id: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingSm) { content() }
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(FanousSurfaceKind(kind: .card, shape: .rounded(16)))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(id)
    }

    // MARK: Look for

    @ViewBuilder private var lookForSection: some View {
        Text(l10n("studio.reupload.intro")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
        card("reupload-look-for") {
            Label(l10n("studio.reupload.lookFor"), systemImage: "magnifyingglass")
                .fanousFont(.label).foregroundStyle(Fanous.textSecondary)
            nameText(model.lookFor, fileName: model.lookForIsFileName)
                .textSelection(.enabled)
                .accessibilityIdentifier("reupload-look-for-name")
            Text(
                model.video.fileSize.map { l10n("studio.reupload.lookForHintSize", DisplayFormat.fileSize($0, l10n.language)) }
                    ?? l10n("studio.reupload.lookForHint")
            )
            .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
        }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: FanousScale.spacingSm) { pickButtons }
            VStack(alignment: .leading, spacing: FanousScale.spacingSm) { pickButtons }
        }
    }

    @ViewBuilder private var pickButtons: some View {
        #if os(iOS)
            if let name = Self.fixturePick {
                Button {
                    Task { await fixturePick(name) }
                } label: {
                    Label(l10n("studio.reupload.fromVideos"), systemImage: "photo.on.rectangle")
                }
                .buttonStyle(FanousButtonStyle(.primary))
                .accessibilityIdentifier("reupload-pick-videos")
            } else {
                PhotosPicker(selection: $photoPick, matching: .videos, preferredItemEncoding: .current) {
                    Label(l10n("studio.reupload.fromVideos"), systemImage: "photo.on.rectangle")
                }
                .buttonStyle(FanousButtonStyle(.primary))
                .accessibilityIdentifier("reupload-pick-videos")
            }
            Button {
                mode = .file
                importing = true
            } label: {
                Label(l10n("studio.reupload.browse"), systemImage: "folder")
            }
            .buttonStyle(FanousButtonStyle(.secondary))
            .accessibilityIdentifier("reupload-pick-files")
        #else
            Button {
                if let name = Self.fixturePick {
                    Task { await fixturePick(name) }
                } else {
                    mode = .file
                    importing = true
                }
            } label: {
                Label(l10n("studio.reupload.chooseFile"), systemImage: "doc")
            }
            .buttonStyle(FanousButtonStyle(.primary))
            .accessibilityIdentifier("reupload-pick-files")
        #endif
        if folderSearch {
            Button {
                mode = .folder
                importing = true
            } label: {
                Label(l10n("studio.reupload.searchFolder"), systemImage: "magnifyingglass")
            }
            .buttonStyle(FanousButtonStyle(.secondary))
            .accessibilityIdentifier("reupload-search-folder")
        }
    }

    // MARK: The picked file

    @ViewBuilder private var pickedSection: some View {
        if let file = model.picked {
            card("reupload-picked") {
                Text(l10n("studio.reupload.picked")).fanousFont(.label).foregroundStyle(Fanous.textSecondary)
                nameText(file.fileName)
                Text(DisplayFormat.fileSize(file.fileSize, l10n.language)).fanousFont(.caption)
                    .foregroundStyle(Fanous.textSecondary)
                if let check = model.check, !check.warn {
                    Label(
                        l10n(check.reason.map { "studio.reupload.reason.\($0.rawValue)" } ?? "studio.reupload.unknown"),
                        systemImage: check.reason == nil ? "info.circle" : "checkmark.circle.fill"
                    )
                    .fanousFont(.body).foregroundStyle(check.reason == nil ? Fanous.textSecondary : Fanous.successText)
                    .accessibilityIdentifier("reupload-match")
                }
            }
            if let check = model.check, check.warn { mismatch(check, file: file) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: FanousScale.spacingSm) { pickedButtons }
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) { pickedButtons }
            }
        }
    }

    /// A warning, not an error: the file can still be sent. Amber (the theme's accent) as the web's warning boxes.
    private func mismatch(_ check: ReuploadCheck, file: PickedVideo) -> some View {
        VStack(alignment: .leading, spacing: FanousScale.spacingXs) {
            Label {
                Text(l10n("studio.reupload.warnTitle")).foregroundStyle(Fanous.textPrimary)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Fanous.accent)
            }
            .fanousFont(.label)
            if check.sizeDiffers, let known = model.video.fileSize {
                Text(
                    l10n(
                        "studio.reupload.warnSize", DisplayFormat.fileSize(file.fileSize, l10n.language),
                        DisplayFormat.fileSize(known, l10n.language)))
            }
            if check.nameDiffers {
                Text(l10n("studio.reupload.warnName", shown(model.lookFor, fileName: model.lookForIsFileName)))
            }
            Text(l10n("studio.reupload.warnHint")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
        }
        .fanousFont(.body)
        .foregroundStyle(Fanous.textPrimary)
        .padding(FanousScale.spacingLg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 16).fill(Fanous.accent.opacity(0.16))
            RoundedRectangle(cornerRadius: 16).strokeBorder(Fanous.accent, lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("reupload-mismatch")
    }

    @ViewBuilder private var pickedButtons: some View {
        Button(l10n(model.check?.warn == true ? "studio.reupload.uploadAnyway" : "studio.reupload.upload")) {
            Task {
                let submitted = await session.submitUpload(for: model.accountID) { model.upload(language: l10n.language) }
                needsSignIn =
                    !submitted && session.account?.id == model.accountID && !session.accountBusy
            }
        }
        .buttonStyle(FanousButtonStyle(.primary))
        .disabled(blocked != nil)
        .accessibilityIdentifier("reupload-upload")
        Button(l10n("studio.reupload.chooseAnother")) { model.chooseAnother() }
            .buttonStyle(FanousButtonStyle(.secondary))
            .accessibilityIdentifier("reupload-choose-another")
    }

    // MARK: The upload

    @ViewBuilder private var progress: some View {
        let job = model.job
        card("reupload-progress") {
            if let job { nameText(job.fileName) }
            switch job?.state {
            case .done?:
                Text(l10n("studio.reupload.done")).fanousFont(.body).foregroundStyle(Fanous.successText)
            case .paused?:
                Text(l10n(job?.failure ?? "studio.upload.state.paused")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
            case .failed?:
                Text(l10n(job?.failure ?? "studio.reupload.failed")).fanousFont(.body).foregroundStyle(Fanous.errorText)
            case .waiting?, .preparing?, nil:
                Text(l10n("studio.reupload.preparing")).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                ProgressView().progressViewStyle(.linear).tint(Fanous.primary).accessibilityHidden(true)
            default:
                let fraction = job?.fraction ?? 0
                Text(l10n("studio.reupload.uploading", DisplayFormat.percent(fraction, l10n.language)))
                    .fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                    .accessibilityHidden(true)
                ProgressView(value: fraction).progressViewStyle(.linear).tint(Fanous.primary)
                    .accessibilityLabel(l10n("studio.reupload.title"))
                    .accessibilityValue(DisplayFormat.percent(fraction, l10n.language))
                    .accessibilityIdentifier("reupload-upload-percent")
            }
            if job?.state != .done && job?.state != .failed && job?.state != .paused {
                Text(l10n("studio.reupload.background")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
            }
        }
        if job?.state == .failed || job?.state == .paused {
            ViewThatFits(in: .horizontal) {
                HStack { recoveryButtons }
                VStack(alignment: .leading, spacing: FanousScale.spacingSm) { recoveryButtons }
            }
        }
    }

    @ViewBuilder private var recoveryButtons: some View {
        Button(l10n(model.job?.state == .paused ? "studio.upload.resume" : "studio.reupload.retry")) {
            guard let job = model.job else { return }
            Task {
                needsSignIn = await !session.resumeUpload(job) && session.account?.id == job.accountID && !session.accountBusy
            }
        }
        .buttonStyle(FanousButtonStyle(.primary))
        .disabled(blocked != nil)
        .accessibilityIdentifier("reupload-retry")
        Button(l10n("studio.reupload.chooseAnother")) { model.chooseAnother() }
            .buttonStyle(FanousButtonStyle(.secondary))
            .accessibilityIdentifier("reupload-choose-another")
    }

    // MARK: Picking

    #if os(iOS)
        private func loadPhoto(_ item: PhotosPickerItem) async {
            defer { if !Task.isCancelled { photoPick = nil } }
            guard let movie = try? await item.loadTransferable(type: PickedMovie.self) else {
                if !Task.isCancelled { model.picked(nil) }
                return
            }
            guard let url = movie.url else {
                if !Task.isCancelled, let noRoom = movie.noRoom { model.picked(noRoom: noRoom) }
                return
            }
            defer { try? FileManager.default.removeItem(at: url) }
            guard !Task.isCancelled else { return }
            let copy = Task.detached { UploadView.stage(url) }
            let staged = await withTaskCancellationHandler {
                await copy.value
            } onCancel: {
                copy.cancel()
            }
            guard !Task.isCancelled else {
                if case .success(let moved)? = staged { try? FileManager.default.removeItem(at: moved) }
                return
            }
            switch staged {
            case .success(let moved): model.pickedCopy(moved)
            case .failure(let noRoom): model.picked(noRoom: noRoom)
            case nil: model.pickedCopy(nil)
            }
        }
    #endif

    /// UI tests and review frames never drive the system pickers: `-AUNReuploadSamplePick <name>` (debug builds on
    /// fixtures) picks a file of that name, `-AUNReuploadSampleBytes` long (512 MB unless given).
    static var fixturePick: String? {
        #if DEBUG
            UserDefaults.standard.string(forKey: "AUNReuploadSamplePick").flatMap { $0.isEmpty ? nil : $0 }
        #else
            nil
        #endif
    }

    /// A sparse file of a phone video's size: it takes no space on disk, and a review frame shows a real file's size.
    private func fixturePick(_ name: String) async {
        let given = Int64(UserDefaults.standard.integer(forKey: "AUNReuploadSampleBytes"))
        let bytes: Int64 = given > 0 ? given : 512_000_000
        let folder = FileManager.default.temporaryDirectory.appending(path: "reupload-\(UUID().uuidString)")
        let file = folder.appending(path: SafeInput.sanitizeFileName(name, fallback: "upload.mp4"))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file.path(), contents: nil)
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: UInt64(bytes))
            try handle.close()
            model.picked(PickedVideo.make(file: file, ownsFile: true))
        } catch {
            model.picked(nil)
        }
    }
}

extension ReuploadView {
    // MARK: A searched folder (Desktop's "Find file")

    @ViewBuilder private var folderSection: some View {
        if let folder = model.folder {
            card("reupload-folder") {
                let count = model.folderFiles.count
                Text(
                    l10n(
                        "studio.reupload.folderCount.\(DisplayFormat.pluralCategory(count, l10n.language))",
                        DisplayFormat.isolate(folder.lastPathComponent), DisplayFormat.number(count, l10n.language))
                )
                .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                HStack {
                    Image(systemName: "magnifyingglass").accessibilityHidden(true)
                    TextField(
                        l10n("studio.reupload.searchPrompt"), text: $model.query,
                        prompt: fanousPrompt(l10n("studio.reupload.searchPrompt"))
                    )
                    .textFieldStyle(.plain).fanousFieldAlignment()
                    .foregroundStyle(Fanous.textPrimary)
                    .accessibilityIdentifier("reupload-folder-query")
                    if !model.query.isEmpty {
                        Button {
                            model.query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.plain).accessibilityLabel(l10n("studio.reupload.clearFilter"))
                    }
                }
                .fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                .padding(FanousScale.spacingSm)
                .fanousMaterial(.control) { .rounded($0.sm) }
                let results = model.results
                if results.isEmpty {
                    Text(l10n("studio.reupload.noMatches")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                }
                ForEach(results, id: \.url) { hit in
                    Button {
                        pickTask?.cancel()
                        pickTask = Task { await model.pickFolderHit(hit.url) }
                    } label: {
                        let exact = hit.reason == .nameAndSize
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(shown(hit.url.lastPathComponent, fileName: true)).fanousFont(.body)
                                    .foregroundStyle(Fanous.textPrimary)
                                Text(
                                    DisplayFormat.meta(
                                        [
                                            hit.folder.isEmpty ? nil : hit.folder,
                                            DisplayFormat.fileSize(hit.size, l10n.language),
                                        ], l10n.language)
                                )
                                .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                                if let reason = hit.reason {
                                    Label(
                                        l10n("studio.reupload.reason.\(reason.rawValue)"),
                                        systemImage: exact ? "checkmark.circle.fill" : "info.circle"
                                    )
                                    .fanousFont(.caption).foregroundStyle(exact ? Fanous.successText : Fanous.textSecondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.forward").foregroundStyle(Fanous.textSecondary).accessibilityHidden(true)
                        }
                        .padding(FanousScale.spacingSm)
                        .fanousMaterial(.raised) { .rounded($0.sm) }
                        .accessibilityElement(children: .combine)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("reupload-hit-\(hit.url.lastPathComponent)")
                }
            }
        }
    }
}
