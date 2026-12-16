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
    @State private var importing = false
    @State private var choosingFolder = false
    @State private var loading = false
    #if os(iOS)
        @State private var photoPick: PhotosPickerItem?
    #endif

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: FanousScale.spacingMd) {
                    Text(model.video.displayTitle(l10n.language))
                        .fanousFont(.title)
                        .foregroundStyle(Fanous.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    if model.showsProgress {
                        progress
                    } else if model.picked != nil {
                        pickedSection
                    } else {
                        lookForSection
                        if folderSearch { folderSection }
                    }
                    if let error = model.error {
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
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n("studio.reupload.close")) { dismiss() }.accessibilityIdentifier("reupload-close")
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: StudioVideoFileTypes.allowed) { result in
            if case .success(let url) = result { model.picked(UploadView.importFile(url)) }
        }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { Task { await model.search(folder: url) } }
        }
        #if os(iOS)
            .onChange(of: photoPick) { _, item in
                guard let item else { return }
                Task { await loadPhoto(item) }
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
        Text(shown(text, fileName: fileName))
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
                importing = true
            } label: {
                Label(l10n("studio.reupload.browse"), systemImage: "folder")
            }
            .buttonStyle(FanousButtonStyle(.secondary))
            .accessibilityIdentifier("reupload-pick-files")
        #else
            Button {
                if let name = Self.fixturePick { Task { await fixturePick(name) } } else { importing = true }
            } label: {
                Label(l10n("studio.reupload.chooseFile"), systemImage: "doc")
            }
            .buttonStyle(FanousButtonStyle(.primary))
            .accessibilityIdentifier("reupload-pick-files")
        #endif
        if folderSearch {
            Button {
                choosingFolder = true
            } label: {
                Label(l10n("studio.reupload.searchFolder"), systemImage: "folder.badge.magnifyingglass")
            }
            .buttonStyle(FanousButtonStyle(.secondary))
            .accessibilityIdentifier("reupload-search-folder")
        }
    }

    // MARK: A searched folder (Desktop's "Find file")

    @ViewBuilder private var folderSection: some View {
        if let folder = model.folder {
            card("reupload-folder") {
                Text(
                    l10n(
                        "studio.reupload.folderCount", DisplayFormat.number(model.folderFiles.count, l10n.language),
                        shown(folder.lastPathComponent, fileName: true))
                )
                .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                TextField(l10n("studio.reupload.searchPrompt"), text: $model.query)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("reupload-folder-query")
                let results = model.results
                if results.isEmpty {
                    Text(l10n("studio.reupload.noMatches")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                }
                ForEach(results, id: \.url) { hit in
                    Button {
                        model.picked(UploadView.importFile(hit.url))
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(shown(hit.url.lastPathComponent, fileName: true)).fanousFont(.body)
                                .foregroundStyle(Fanous.textPrimary)
                            Text(
                                [
                                    hit.folder.isEmpty ? nil : shown(hit.folder, fileName: true),
                                    DisplayFormat.fileSize(hit.size, l10n.language),
                                    hit.reason.map { l10n("studio.reupload.reason.\($0.rawValue)") },
                                ]
                                .compactMap { $0 }.joined(separator: l10n.language == .ar ? "، " : " · ")
                            )
                            .fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("reupload-hit-\(hit.url.lastPathComponent)")
                }
            }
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
                        systemImage: "checkmark.circle.fill"
                    )
                    .fanousFont(.body).foregroundStyle(Fanous.successText)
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
            model.upload(language: l10n.language)
        }
        .buttonStyle(FanousButtonStyle(.primary))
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
            case .failed?:
                Text(l10n("studio.reupload.failed")).fanousFont(.body).foregroundStyle(Fanous.errorText)
            case .waiting?, .preparing?, nil:
                Text(l10n("studio.reupload.preparing")).fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                ProgressView().progressViewStyle(.linear).tint(Fanous.primary)
            default:
                let fraction = job?.fraction ?? 0
                Text(l10n("studio.reupload.uploading", DisplayFormat.percent(fraction, l10n.language)))
                    .fanousFont(.body).foregroundStyle(Fanous.textPrimary)
                ProgressView(value: fraction).progressViewStyle(.linear).tint(Fanous.primary)
            }
            if job?.state != .done && job?.state != .failed {
                Text(l10n("studio.reupload.background")).fanousFont(.caption).foregroundStyle(Fanous.textSecondary)
            }
        }
        if job?.state == .failed || job?.state == .paused {
            HStack(spacing: FanousScale.spacingSm) {
                Button(l10n("studio.reupload.retry")) { model.retry() }
                    .buttonStyle(FanousButtonStyle(.primary))
                    .accessibilityIdentifier("reupload-retry")
                Button(l10n("studio.reupload.chooseAnother")) { model.chooseAnother() }
                    .buttonStyle(FanousButtonStyle(.secondary))
                    .accessibilityIdentifier("reupload-choose-another")
            }
        }
    }

    // MARK: Picking

    #if os(iOS)
        private func loadPhoto(_ item: PhotosPickerItem) async {
            defer { photoPick = nil }
            guard let movie = try? await item.loadTransferable(type: PickedMovie.self) else {
                model.picked(nil)
                return
            }
            let moved = try? UploadView.copyIntoContainer(movie.url)
            try? FileManager.default.removeItem(at: movie.url)
            model.picked(moved.flatMap { PickedVideo.make(file: $0, ownsFile: true) })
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
