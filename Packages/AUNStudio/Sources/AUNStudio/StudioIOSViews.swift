#if os(iOS)
    import AUNCoreBridge
    import AUNDesign
    import AVFoundation
    import PhotosUI
    import SwiftUI
    import UniformTypeIdentifiers

    /// A video from Photos, copied out of the file the system hands over (which it deletes afterwards). [url] is nil
    /// and [noRoom] says why when the copy does not fit on the device: the import doesn't throw it, because the
    /// picker would not pass the error on as it is.
    struct PickedMovie: Transferable {
        let url: URL?
        var noRoom: NotEnoughSpace?

        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(importedContentType: .movie) { received in
                try copy(received.file)
            }
        }

        /// Copies [file] into the temporary folder, after checking that it fits with [StagingSpace.margin] to spare.
        static func copy(_ file: URL, freeBytes: (URL) -> Int64? = StagingSpace.freeBytes) throws -> PickedMovie {
            let folder = FileManager.default.temporaryDirectory
            let name = file.lastPathComponent
            let size = StagingSpace.fileSize(at: file)
            if let size, let free = freeBytes(folder),
                let shortfall = StagingSpace.shortfall(fileName: name, size: size, free: free)
            {
                return PickedMovie(url: nil, noRoom: shortfall)
            }
            let copy = folder.appending(path: "\(UUID().uuidString)-\(name)")
            do {
                try FileManager.default.copyItem(at: file, to: copy)
            } catch {
                try? FileManager.default.removeItem(at: copy)
                guard StagingSpace.isOutOfSpace(error) else { throw error }
                let free = freeBytes(folder) ?? 0
                return PickedMovie(
                    url: nil,
                    noRoom: NotEnoughSpace(fileName: name, needed: (size ?? 0) + StagingSpace.margin, free: free))
            }
            return PickedMovie(url: copy)
        }
    }

    struct MobileEditorView: View {
        @Environment(\.l10n) private var l10n
        @State private var list = EditDecisionList()
        @State private var picks: [PhotosPickerItem] = []
        @State private var exporting = false
        @State private var exported: URL?

        var body: some View {
            List {
                ForEach(Array(list.clips.enumerated()), id: \.element.id) { index, clip in
                    HStack {
                        Text(DisplayFormat.number(index + 1, l10n.language)).monospacedDigit().foregroundStyle(Fanous.link)
                        Text(DisplayFormat.duration(clip.duration, l10n.language)).monospacedDigit()
                        Spacer()
                        Button {
                            list.move(id: clip.id, by: -1)
                        } label: {
                            Image(systemName: "chevron.up")
                        }
                        .accessibilityLabel(l10n("studio.editor.moveUp"))
                        Button {
                            list.move(id: clip.id, by: 1)
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .accessibilityLabel(l10n("studio.editor.moveDown"))
                    }
                    .buttonStyle(.borderless)
                    .swipeActions {
                        Button(l10n("studio.editor.delete"), role: .destructive) { list.rippleDelete(id: clip.id) }
                    }
                }
                if list.clips.isEmpty {
                    Text(l10n("studio.editor.empty")).foregroundStyle(Fanous.textSecondary).accessibilityIdentifier(
                        "editor-empty")
                }
                if let exported {
                    ShareLink(item: exported) { Text(l10n("studio.editor.exported")) }
                }
            }
            .navigationTitle(l10n("studio.editor.title"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    PhotosPicker(selection: $picks, matching: .videos) { Text(l10n("studio.editor.import")) }
                        .accessibilityIdentifier("editor-import")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(l10n(exporting ? "studio.editor.exporting" : "studio.editor.export")) { Task { await export() } }
                        .disabled(list.clips.isEmpty || exporting)
                }
            }
            .onChange(of: picks) { _, items in Task { await load(items) } }
        }

        private func load(_ items: [PhotosPickerItem]) async {
            for item in items {
                guard let movie = try? await item.loadTransferable(type: PickedMovie.self), let url = movie.url,
                    let duration = try? await AVURLAsset(url: url).load(.duration).seconds
                else { continue }
                list.append(EditClip(source: url, duration: duration))
            }
            picks = []
        }

        private func export() async {
            exporting = true
            defer { exporting = false }
            let output = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
            do {
                try await CompositionBuilder.export(list, to: output)
                exported = output
            } catch {
                AUNLog.studio.error("Export failed: \(error)")
            }
        }
    }
#endif
