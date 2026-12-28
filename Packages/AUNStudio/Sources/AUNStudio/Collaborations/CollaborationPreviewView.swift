import AUNCoreBridge
import AUNDesign
import AUNPlayer
import SwiftUI

/// The video of an invitation, to watch before answering. It may still be private, so the player keeps it in this window:
/// no sharing, no AirPlay and nothing on the lock screen.
struct CollaborationPreviewView: View {
    private enum Phase { case loading, ready, notReady, unavailable }

    @Environment(\.l10n) private var l10n
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    let model: CollaborationsModel
    let row: Collaboration
    /// Closes the preview and asks about declining.
    let decline: () -> Void
    @State private var player: PlayerController
    @State private var phase = Phase.loading
    @State private var captions: [CollaborationPreview.Caption] = []

    init(model: CollaborationsModel, row: Collaboration, decline: @escaping () -> Void) {
        self.model = model
        self.row = row
        self.decline = decline
        _player = State(
            initialValue: PlayerController(
                subtitleLoader: { address in
                    try await model.caption(
                        .init(language: "", label: "", url: address.absoluteString))
                }, privateMedia: true))
    }

    private var title: String { row.item?.displayTitle(l10n.language) ?? "" }

    private var isWide: Bool {
        #if os(iOS)
            horizontalSizeClass == .regular
        #else
            true
        #endif
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: FanousScale.spacingLg) {
                    screen
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .background(.black)
                        .clipShape(FanousShape.rounded(12))
                    if !captions.isEmpty, phase == .ready { captionMenu }
                    Text(title).fanousFont(.headline).foregroundStyle(Fanous.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    CollaborationChannelLine(channel: row.ownerChannel, key: "studio.collab.invitedBy")
                    Text(l10n("studio.collab.invitationsHelp")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                    if row.canAnswer {
                        CollaborationAnswerButtons(title: title, isWide: isWide, canAccept: true, decline: decline) {
                            dismiss()
                            Task { await model.answer(row, .accept, title: title) }
                        }
                    } else {
                        Text(l10n("studio.collab.ownerDecides")).fanousFont(.body).foregroundStyle(Fanous.textSecondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(FanousScale.spacingLg)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .fanousPage()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("collab-preview")
            .navigationTitle(l10n("studio.collab.preview"))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                #if os(iOS)
                    ToolbarItem(placement: .principal) {
                        Text(l10n("studio.collab.preview")).fanousFont(.headline).foregroundStyle(Fanous.textPrimary)
                    }
                #endif
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n("common.done")) { dismiss() }.accessibilityIdentifier("collab-preview-done")
                }
            }
        }
        #if os(macOS)
            .frame(width: 640, height: 640)
        #endif
        .task { await open() }
        .onDisappear { player.stop() }
    }

    @ViewBuilder private var screen: some View {
        switch phase {
        case .loading: ProgressView().tint(.white).accessibilityLabel(l10n("common.loading"))
        case .ready: AUNPlayer.PlayerSurface(controller: player)
        case .notReady: message("studio.collab.notReady")
        case .unavailable: message("studio.collab.noItem")
        }
    }

    private func message(_ key: String) -> some View {
        Text(l10n(key)).fanousFont(.body).foregroundStyle(.white).multilineTextAlignment(.center)
            .padding(FanousScale.spacingLg)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("collab-preview-message")
    }

    private var captionMenu: some View {
        Menu {
            Picker(
                l10n("player.subtitles"),
                selection: Binding(get: { player.selectedSubtitleID }, set: { player.selectSubtitle(id: $0) })
            ) {
                Text(l10n("player.subtitles.off")).tag(String?.none)
                ForEach(captions, id: \.language) { Text(label($0)).tag(String?.some($0.language)) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Label(
                DisplayFormat.meta(
                    [
                        l10n("player.subtitles"),
                        captions.first { $0.language == player.selectedSubtitleID }.map(label) ?? l10n("player.subtitles.off"),
                    ], l10n.language), systemImage: "captions.bubble")
        }
        .menuStyle(.button)
        .buttonStyle(FanousButtonStyle(.secondary))
        .fixedSize()
        .accessibilityIdentifier("collab-captions")
    }

    private func label(_ caption: CollaborationPreview.Caption) -> String {
        caption.labelLocalized?.value(for: l10n.language, fallback: caption.label) ?? caption.label
    }

    private func open() async {
        // An address to play lasts a while only, so opening asks for a fresh one.
        guard let preview = await model.refreshPreview(row) else {
            if !Task.isCancelled { phase = .unavailable }
            return
        }
        guard let address = preview.playUrl else {
            phase = .notReady
            return
        }
        captions = preview.captions
        let tracks = preview.captions.compactMap { caption in
            URL(string: caption.url).map {
                SubtitleTrack(
                    id: caption.language, language: caption.language, label: label(caption), url: $0,
                    isDefault: caption.isDefault)
            }
        }
        player.load(PlaybackItem(url: address, title: title, subtitles: tracks), autoplay: false)
        let chosen = preview.captions.first(where: \.isDefault)
        if let chosen { player.selectSubtitle(id: chosen.language) }
        phase = .ready
    }
}
