import AUNCoreBridge
import AUNDesign
import AUNPlayer
import SwiftUI

extension WatchViewModel {
    /// The Short once it is read and can play.
    var shortOnScreen: Video? {
        if case .loaded(let content) = state, content.video.isPlayable { content.video } else { nil }
    }

    /// The Short whose watch is saved to the history.
    var playedID: String? { isHeldBack ? nil : shortOnScreen?.id }
}

extension PlayerController {
    /// Pauses and plays; at its end, from the start again.
    func toggleShort() {
        if !isPlaying, duration > 0, currentTime >= duration - 0.3 { seek(to: 0) }
        togglePlayback()
    }
}

/// The theme's dark colours, whatever the mode: the page is black. A sheet opened from here keeps the app's own.
struct OnBlack: ViewModifier {
    @Environment(\.fanous) private var theme

    func body(content: Content) -> some View {
        content.environment(\.fanous, FanousTheme(theme.id, dark: true)).environment(\.sheetTheme, theme)
    }
}

extension EnvironmentValues {
    /// Whether the app shows its bar at the bottom; nil where nobody says.
    @Entry var hasPhoneBar: Bool?
    /// The app's theme, where a part of a page has another one.
    @Entry var sheetTheme: FanousTheme?
}

/// The moving picture, whole on black, and a play mark while it is paused.
struct ShortSurface: View {
    let playing: WatchViewModel
    #if os(iOS)
        let window: PictureWindow
    #endif

    var body: some View {
        if playing.shortOnScreen != nil, !playing.isHeldBack {
            ZStack {
                #if os(macOS)
                    PlayerSurface(controller: playing.player)
                #else
                    #if os(iOS)
                        FilmPicture(controller: playing.player, window: window).accessibilityHidden(true)
                    #else
                        PlayerSurface(controller: playing.player).picture().accessibilityHidden(true)
                    #endif
                    if playing.player.phase == .ready, !playing.player.isPlaying {
                        Image(systemName: "play.fill")
                            .font(.system(size: 34, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 84, height: 84)
                            .background(Circle().fill(.black.opacity(0.45)))
                            .accessibilityHidden(true)
                    }
                #endif
            }
            .id(ObjectIdentifier(playing))
        }
    }
}

#if os(iOS) || os(macOS)
    /// Over the video: a tap plays and pauses, and a screen reader moves between Shorts.
    struct ShortTouch: View {
        @Environment(\.l10n) private var l10n
        let player: PlayerController?
        let next: () -> Void
        let previous: () -> Void

        var body: some View {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { player?.toggleShort() }
                .accessibilityElement()
                .accessibilityLabel(l10n(player?.isPlaying == true ? "player.pause" : "player.play"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { player?.toggleShort() }
                .accessibilityAdjustableAction { direction in
                    if direction == .increment { next() } else if direction == .decrement { previous() }
                }
                .accessibilityIdentifier("viewer-short-player")
        }
    }
#endif

#if os(tvOS)
    enum ShortFocus: Hashable { case video, above, below }

    /// The remote on the video: select plays and pauses, down is the next Short and up the one before. The lines above and
    /// below take the focus for a moment, so a swipe counts as a press does; with none before, up reaches the header.
    struct ShortRemote: View {
        @Environment(\.l10n) private var l10n
        @FocusState.Binding var focus: ShortFocus?
        let player: PlayerController?
        /// Where the Short did not load, select tries again.
        let retry: (() -> Void)?
        let hasNext: Bool
        let hasPrevious: Bool
        let move: (_ forward: Bool) -> Void

        var body: some View {
            VStack(spacing: 0) {
                if hasPrevious { line(.above) }
                Button {
                    if let retry { retry() } else { player?.toggleShort() }
                } label: {
                    Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(ShortVideoFocus())
                .focused($focus, equals: .video)
                .accessibilityLabel(
                    l10n(retry != nil ? "viewer.short.retry" : player?.isPlaying == true ? "player.pause" : "player.play")
                )
                .accessibilityIdentifier("viewer-short-player")
                if hasNext { line(.below) }
            }
            .onChange(of: focus) { from, now in
                guard now == .above || now == .below else { return }
                // From anywhere else the line only leads to the video.
                if from == .video { move(now == .below) }
                focus = .video
            }
        }

        private func line(_ place: ShortFocus) -> some View {
            Color.clear.frame(height: 2).focusable().focused($focus, equals: place)
                .accessibilityHidden(true)
        }
    }

    /// What went wrong, in the video's place. The remote stays on the video, whose ring is around it: select tries again.
    struct ShortProblem: View {
        @Environment(\.l10n) private var l10n
        let message: String
        var icon = "exclamationmark.triangle"

        var body: some View {
            VStack(spacing: 32) {
                Image(systemName: icon).font(.system(size: 56, weight: .medium)).accessibilityHidden(true)
                Text(message).font(.body).multilineTextAlignment(.center).accessibilityIdentifier("viewer-short-problem")
                Text(l10n("viewer.short.retry"))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 36)
                    .frame(minHeight: 70)
                    .background(Capsule().fill(.white))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.white)
        }
    }

    /// A button beside the video: the ring shows where the remote is, also on a picture and on More, which the system's own
    /// style leaves as they are.
    private struct ShortColumnStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { ShortColumnRing(label: configuration.label) }
    }

    private struct ShortColumnRing: View {
        @Environment(\.isFocused) private var focused
        let label: ButtonStyleConfiguration.Label

        var body: some View {
            label
                .padding(8)
                .frame(minWidth: 96)
                .overlay {
                    if focused { FanousShape.rounded(16).strokeBorder(Fanous.focusRing, lineWidth: 6) }
                }
                .contentShape(Rectangle())
        }
    }

    private struct ShortVideoFocus: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { ShortVideoRing(label: configuration.label) }
    }

    private struct ShortVideoRing: View {
        @Environment(\.isFocused) private var focused
        let label: ButtonStyleConfiguration.Label

        var body: some View {
            label.overlay {
                if focused { FanousShape.rounded(12).strokeBorder(Fanous.focusRing, lineWidth: 6) }
            }
        }
    }
#endif

extension View {
    /// The look of a button in the column beside the video. Set on each button, so a page opened from one keeps its own.
    func shortColumnButton() -> some View {
        #if os(tvOS)
            buttonStyle(ShortColumnStyle())
        #else
            self
        #endif
    }
}
