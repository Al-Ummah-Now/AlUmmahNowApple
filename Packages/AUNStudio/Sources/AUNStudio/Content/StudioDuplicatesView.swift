import AUNCoreBridge
import AUNDesign
import SwiftUI

struct StudioDuplicatesView: View {
    @Environment(\.l10n) private var l10n
    let session: StudioSession
    let service: any DuplicateServicing
    let channelID: String
    @State private var playlistChannel: String?

    var body: some View {
        NavigationStack {
            DuplicatesView(
                model: DuplicatesModel(
                    service: service, channelID: channelID, onFeatureOff: { await session.duplicatesFeatureOff() }),
                channels: session.channels
            ) { playlistChannel = $0 }
            .navigationDestination(
                isPresented: Binding(
                    get: { playlistChannel != nil }, set: { if !$0 { playlistChannel = nil } }
                )
            ) {
                if let playlistChannel {
                    DuplicatePlaylistList(session: session, service: service, channelID: playlistChannel)
                }
            }
        }
        .environment(\.layoutDirection, l10n.language.isRTL ? .rightToLeft : .leftToRight)
    }
}

private struct DuplicatePlaylistList: View {
    @Environment(\.l10n) private var l10n
    let session: StudioSession
    let service: any DuplicateServicing
    let channelID: String
    @State private var playlists: [StudioPlaylist]?
    @State private var failed = false
    @State private var selection: StudioPlaylist?

    var body: some View {
        List {
            if failed {
                Text(l10n("duplicates.error"))
                Button(l10n("duplicates.retry")) { Task { await load() } }
            } else if let playlists {
                ForEach(playlists) { playlist in
                    Button {
                        selection = playlist
                    } label: {
                        VStack(alignment: .leading) {
                            Text(playlist.titleLocalized?.value(for: l10n.language, fallback: playlist.title) ?? playlist.title)
                            Text(l10n("duplicates.find")).font(.subheadline)
                        }
                    }
                    .accessibilityIdentifier("duplicates.playlist.\(playlist.id)")
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(l10n("duplicates.playlists"))
        .fanousHeaderBar()
        .task { await load() }
        .navigationDestination(item: $selection) { playlist in
            DuplicatesView(
                model: DuplicatesModel(
                    service: service, collection: .channel(playlist.id),
                    onFeatureOff: { await session.duplicatesFeatureOff() })
            )
            .id(playlist.id)
        }
    }

    private func load() async {
        failed = false
        do {
            playlists = try await session.services.studio.playlists(channelID: channelID, accountID: session.account?.id)
        } catch {
            failed = !Task.isCancelled
        }
    }
}
