import AUNCoreBridge
import AUNDesign
import SwiftUI

#if os(iOS)
    import PhotosUI
#endif

/// "Choose the video": the upload's file is gone, so it is picked again. Only the same file is taken, and it goes on from what is saved.
struct ChooseVideoButton: View {
    @Environment(\.l10n) private var l10n
    let job: UploadJob
    let queue: UploadQueue
    @State private var choosesFile = false
    @State private var isReading = false
    @State private var noRoom: NotEnoughSpace?
    #if os(iOS)
        @State private var asksWhere = false
        @State private var choosesPhoto = false
        @State private var photo: PhotosPickerItem?
    #endif

    var body: some View {
        Button {
            #if os(iOS)
                asksWhere = true
            #else
                choosesFile = true
            #endif
        } label: {
            HStack(spacing: FanousScale.spacingSm) {
                if isReading { ProgressView().controlSize(.small).accessibilityLabel(l10n("common.loading")) }
                Text(l10n("studio.upload.chooseVideo"))
            }
        }
        .buttonStyle(FanousButtonStyle(.primary))
        .disabled(isReading)
        .accessibilityIdentifier("upload-choose-\(job.index)")
        #if os(iOS)
            .confirmationDialog(l10n("studio.upload.chooseVideo"), isPresented: $asksWhere) {
                Button(l10n("studio.upload.fromPhotos")) { choosesPhoto = true }
                Button(l10n("studio.upload.fromFiles")) { choosesFile = true }
                Button(l10n("common.cancel"), role: .cancel) {}
            }
            .photosPicker(isPresented: $choosesPhoto, selection: $photo, matching: .videos, preferredItemEncoding: .current)
            .onChange(of: photo) { _, item in
                if let item { Task { await take(item) } }
            }
        #endif
        .fileImporter(isPresented: $choosesFile, allowedContentTypes: StudioVideoFileTypes.allowed) { result in
            if case .success(let url) = result { Task { await take(url) } }
        }
        .alert(
            l10n("studio.upload.noRoom.title"), isPresented: Binding(get: { noRoom != nil }, set: { if !$0 { noRoom = nil } }),
            presenting: noRoom
        ) { _ in
            Button(l10n("common.done")) {}
        } message: { noRoom in
            Text(noRoom.message(l10n))
        }
    }

    private func take(_ url: URL) async {
        isReading = true
        defer { isReading = false }
        await use(await Task.detached { UploadView.ImportOutcome { try UploadView.importFile(url) } }.value)
    }

    private func use(_ outcome: UploadView.ImportOutcome) async {
        switch outcome {
        case .file(let file):
            guard let file, await !queue.choose(file, for: job.id) else { return }
            AccessibilityNotification.Announcement(l10n("studio.upload.error.gone.same")).post()
        case .noRoom(let shortfall): noRoom = shortfall
        }
    }

    #if os(iOS)
        private func take(_ item: PhotosPickerItem) async {
            isReading = true
            defer {
                isReading = false
                photo = nil
            }
            guard let movie = try? await item.loadTransferable(type: PickedMovie.self) else { return }
            guard let url = movie.url else {
                noRoom = movie.noRoom
                return
            }
            let staged = await Task.detached { UploadView.stage(url) }.value
            try? FileManager.default.removeItem(at: url)
            switch staged {
            case .success(let moved): await use(.file(PickedVideo.make(file: moved, ownsFile: true)))
            case .failure(let shortfall): noRoom = shortfall
            case nil: break
            }
        }
    #endif
}
