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

    /// On Apple TV the button with the focus grows, and its ring stands around it: room for both beside the number.
    private static var rowSpacing: Double {
        #if os(tvOS)
            FanousScale.spacingXxxl
        #else
            FanousScale.spacingMd
        #endif
    }

    var body: some View {
        if queue.indices.contains(index) {
            VStack(spacing: FanousScale.spacingMd) {
                PlaylistPlaybackItem(id: queue[index], catalog: catalog) { advance() }
                    .id(index)
                // One line where it fits, which leaves a phone on its side the most room for the video.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Self.rowSpacing) {
                        previous
                        position
                        next
                    }
                    VStack(spacing: FanousScale.spacingMd) {
                        position
                        HStack(spacing: Self.rowSpacing) {
                            previous
                            next
                        }
                    }
                    VStack(spacing: FanousScale.spacingMd) {
                        position
                        previous
                        next
                    }
                }
                .buttonStyle(FanousButtonStyle(.secondary, size: .tenFoot))
            }
            // The words and buttons follow the video; what is left of the screen stays below them.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding()
            .fanousPage()
            .navigationTitle(title)
            #if os(iOS) || os(macOS)
                .fanousHeaderBar()
            #endif
        }
    }

    private var position: some View {
        Text(l10n("viewer.playlist.position", number(index + 1), number(queue.count)))
            .monospacedDigit().foregroundStyle(Fanous.textMuted)
            .accessibilityIdentifier("playlist-player-position")
    }

    private var previous: some View {
        Button {
            index -= 1
        } label: {
            step("viewer.playlist.previous", "backward.end")
        }
        .disabled(index == 0)
        .accessibilityIdentifier("playlist-player-previous")
    }

    private var next: some View {
        Button {
            advance()
        } label: {
            step("viewer.playlist.next", "forward.end")
        }
        .disabled(index + 1 >= queue.count)
        .accessibilityIdentifier("playlist-player-next")
    }

    /// The row runs from right to left in Arabic, and the arrows turn with it: each points away from the number.
    private func step(_ key: String, _ symbol: String) -> some View {
        Label {
            Text(l10n(key))
        } icon: {
            Image(systemName: symbol).flipsForRightToLeftLayoutDirection(true)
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
        VStack(spacing: FanousScale.spacingMd) {
            switch model.state {
            case .loading:
                videoBox(isShort: false) { ProgressView() }
            case .failed:
                ErrorStateView { Task { await load() } }
            case .loaded(let content):
                if content.video.isPlayable && !model.isHeldBack {
                    PlayerSurface(controller: model.player)
                        .aspectRatio(content.video.isShort ? 9 / 16 : 16 / 9, contentMode: .fit)
                        .accessibilityIdentifier("playlist-player")
                } else {
                    videoBox(isShort: content.video.isShort) { Text(l10n("viewer.playlist.unavailable")) }
                }
                Text(content.video.displayTitle(l10n.language)).font(.headline)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("playlist-player-title")
            }
        }
        .task {
            model.player.onItemEnded = onEnd
            await load()
        }
        .onDisappear {
            model.player.onItemEnded = nil
            model.player.stop()
        }
    }

    /// The place a video takes, for what stands there instead of one: as wide as the page, no taller than the screen.
    private func videoBox(isShort: Bool, @ViewBuilder _ content: () -> some View) -> some View {
        Color.clear.aspectRatio(isShort ? 9 / 16 : 16 / 9, contentMode: .fit).overlay(content: content)
    }

    private func load() async {
        await model.load(language: l10n.language, includeRecommendations: false, resume: false)
    }
}
