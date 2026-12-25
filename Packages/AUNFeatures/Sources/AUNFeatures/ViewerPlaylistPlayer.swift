import AUNCoreBridge
import AUNDesign
import AUNPlayer
import SwiftUI

struct ViewerPlaylistPlayer: View {
    @Environment(\.l10n) private var l10n
    @State private var index = 0

    let title: String
    let queue: [String]
    let catalog: any CatalogServicing

    var body: some View {
        if queue.indices.contains(index) {
            VStack {
                PlaylistPlaybackItem(id: queue[index], catalog: catalog) { advance() }
                    .id(index)
                HStack {
                    Button {
                        index -= 1
                    } label: {
                        Label(l10n("viewer.playlist.previous"), systemImage: "backward.end")
                    }
                    .disabled(index == 0)
                    Text(l10n("viewer.playlist.position", number(index + 1), number(queue.count)))
                        .monospacedDigit()
                    Button {
                        advance()
                    } label: {
                        Label(l10n("viewer.playlist.next"), systemImage: "forward.end")
                    }
                    .disabled(index + 1 >= queue.count)
                }
                .buttonStyle(.bordered)
            }
            .padding()
            .fanousPage()
            .navigationTitle(title)
            #if os(iOS) || os(macOS)
                .fanousHeaderBar()
            #endif
        }
    }

    private func number(_ value: Int) -> String { DisplayFormat.number(value, l10n.language) }

    private func advance() {
        if index + 1 < queue.count { index += 1 }
    }
}

private struct PlaylistPlaybackItem: View {
    @Environment(\.l10n) private var l10n
    @State private var model: WatchViewModel
    let onEnd: @MainActor () -> Void

    init(id: String, catalog: any CatalogServicing, onEnd: @escaping @MainActor () -> Void) {
        _model = State(initialValue: WatchViewModel(videoID: id, catalog: catalog))
        self.onEnd = onEnd
    }

    var body: some View {
        VStack {
            switch model.state {
            case .loading:
                ProgressView()
            case .failed:
                ErrorStateView { Task { await load() } }
            case .loaded(let content):
                if content.video.isPlayable && !model.isHeldBack {
                    PlayerSurface(controller: model.player)
                } else {
                    Text(l10n("viewer.playlist.unavailable"))
                }
                Text(content.video.displayTitle(l10n.language)).font(.headline)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            model.player.onItemEnded = onEnd
            await load()
        }
        .onDisappear {
            model.player.onItemEnded = nil
            model.player.stop()
        }
    }

    private func load() async {
        await model.load(language: l10n.language, includeRecommendations: false, resume: false)
    }
}
