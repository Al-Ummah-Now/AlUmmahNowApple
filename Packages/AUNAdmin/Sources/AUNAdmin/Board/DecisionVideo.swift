import AUNCoreBridge
import AUNDesign
import AUNPlayer
import SwiftUI

/// The video of the open item, in the private player. Its copies' addresses are asked for when somebody opens the
/// video, and go with the page.
@MainActor @Observable
final class DecisionVideo {
    enum State: Equatable { case closed, opening, open, nothing, failed }

    private(set) var state: State = .closed
    let player = PlayerController(subtitleLoader: { _ in "" }, privateMedia: true)
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var start: Double?

    /// Plays from `seconds`, or from the start; a video that is open already only moves.
    func open(at seconds: Double? = nil, _ addresses: @escaping @MainActor () async throws -> [URL]) {
        if state == .open, player.phase != .failed {
            if let seconds { player.seek(to: seconds) }
            return player.play()
        }
        start = seconds
        guard state != .opening else { return }
        state = .opening
        opening = Task { [weak self] in
            do {
                let found = try await addresses()
                guard !Task.isCancelled else { return }
                self?.play(found)
            } catch {
                guard !Task.isCancelled else { return }
                AUNLog.admin.error("No address for the item's video: \(type(of: error))")
                self?.state = .failed
            }
        }
    }

    private func play(_ copies: [URL]) {
        guard let first = copies.first else { return state = .nothing }
        player.load(PlaybackItem(url: first, title: "", startAt: start, others: Array(copies.dropFirst())))
        state = .open
    }

    /// Back to the blurred picture, with nothing of the video left.
    func close() {
        opening?.cancel()
        player.stop()
        start = nil
        state = .closed
    }
}

/// The picture, blurred, until somebody opens the video; then the player in its place.
/// The player on a page that scrolls. On the Mac the page moves also with the pointer on the video.
struct AdminPlayer: View {
    let controller: PlayerController

    var body: some View {
        #if os(macOS)
            PlayerSurface(controller: controller, scrollsPage: true)
        #else
            PlayerSurface(controller: controller)
        #endif
    }
}

struct DecisionVideoView: View {
    @Environment(\.l10n) private var l10n
    let video: DecisionVideo
    let picture: URL?
    let open: () -> Void

    private var hasFailed: Bool { video.state == .failed || (video.state == .open && video.player.phase == .failed) }

    var body: some View {
        if video.state == .open, !hasFailed {
            AdminPlayer(controller: video.player).aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .accessibilityElement(children: .contain).accessibilityIdentifier("decision-player")
        } else {
            Button(action: open) {
                BlurredStill(url: picture, isShown: false) { label }
            }
            .buttonStyle(.plain).disabled(video.state == .opening || video.state == .nothing)
            .accessibilityIdentifier("decision-video")
        }
    }

    @ViewBuilder private var label: some View {
        if video.state == .opening {
            ProgressView().accessibilityLabel(l10n("common.loading"))
        } else {
            Image(systemName: hasFailed ? "arrow.clockwise" : video.state == .nothing ? "video.slash" : "play.fill")
                .font(.system(size: 26)).foregroundStyle(Fanous.accent).accessibilityHidden(true)
            Text(
                l10n(
                    hasFailed ? "admin.video.failed" : video.state == .nothing ? "admin.review.noStream" : "admin.video.watch")
            )
            .fanousFont(.label).foregroundStyle(Fanous.textPrimary).multilineTextAlignment(.center)
        }
    }
}

/// A video's picture in its frame, blurred under `label` until it is shown. Kept in memory only.
struct BlurredStill<Label: View>: View {
    let url: URL?
    let isShown: Bool
    @ViewBuilder let label: Label
    @State private var image: Image?

    var body: some View {
        Color.clear.aspectRatio(16 / 9, contentMode: .fit)
            .background { FanousSurfaceKind(kind: .raised, shape: .rounded(18)) }
            .overlay {
                if let image { image.resizable().scaledToFill().blur(radius: isShown ? 0 : 28, opaque: true) }
            }
            .overlay {
                if !isShown {
                    VStack(spacing: FanousScale.spacingSm) { label }
                        .padding(FanousScale.spacingMd)
                        .background { FanousSurfaceKind(kind: .card, shape: .rounded(14)) }
                        .padding(FanousScale.spacingMd)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .contentShape(Rectangle())
            .task(id: url) {
                guard let url else { return image = nil }
                image = await PrivateImage.load(url)
            }
    }
}

/// A moment of the video: takes the player there.
struct PlayFrom: View {
    @Environment(\.l10n) private var l10n
    let seconds: Double
    let play: (Double) -> Void

    var body: some View {
        Button {
            play(seconds)
        } label: {
            Label(l10n("admin.video.playAt", DisplayFormat.duration(seconds, l10n.language)), systemImage: "play.circle")
                .fanousFont(.label).foregroundStyle(Fanous.accent).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("play-from-\(Int(seconds))")
    }
}
