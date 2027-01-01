#if os(iOS)
    import AUNCoreBridge
    import AUNDesign
    import AVKit
    import Combine
    import SwiftUI

    /// The small window of a page that draws its own controls. AVKit's player view has a button for it only among its own.
    @MainActor @Observable
    public final class PictureWindow: NSObject {
        /// This device has it, and the video on screen may go there.
        public private(set) var isPossible = false
        public private(set) var isOpen = false
        @ObservationIgnored private var controller: AVPictureInPictureController?
        @ObservationIgnored private var changes: AnyCancellable?

        public func toggle() {
            guard let controller else { return }
            if controller.isPictureInPictureActive {
                controller.stopPictureInPicture()
            } else {
                controller.startPictureInPicture()
            }
        }

        fileprivate func follow(_ layer: AVPlayerLayer, isPrivate: Bool) {
            guard !isPrivate, AVPictureInPictureController.isPictureInPictureSupported(),
                let controller = AVPictureInPictureController(playerLayer: layer)
            else { return }
            controller.delegate = self
            controller.canStartPictureInPictureAutomaticallyFromInline = true
            self.controller = controller
            changes = controller.publisher(for: \.isPictureInPicturePossible)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] possible in
                    MainActor.assumeIsolated { self?.isPossible = possible }
                }
        }

        /// The next video's layer can be there before the last one's has gone.
        fileprivate func leave(_ layer: AVPlayerLayer) {
            guard controller?.playerLayer === layer else { return }
            changes = nil
            controller = nil
            (isPossible, isOpen) = (false, false)
        }
    }

    extension PictureWindow: AVPictureInPictureControllerDelegate {
        nonisolated public func pictureInPictureControllerWillStartPictureInPicture(_: AVPictureInPictureController) {
            MainActor.assumeIsolated { isOpen = true }
        }

        nonisolated public func pictureInPictureController(
            _: AVPictureInPictureController, failedToStartPictureInPictureWithError error: any Error
        ) {
            AUNLog.player.error("Picture in picture failed: \(error)")
            MainActor.assumeIsolated { isOpen = false }
        }

        nonisolated public func pictureInPictureControllerDidStopPictureInPicture(_: AVPictureInPictureController) {
            MainActor.assumeIsolated { isOpen = false }
        }

        nonisolated public func pictureInPictureController(
            _: AVPictureInPictureController,
            restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
        ) {
            completionHandler(true)
        }
    }

    /// Only the moving picture, whole: no controls, no captions and nothing to touch. The page around it has them.
    public struct FilmPicture: UIViewRepresentable {
        let controller: PlayerController
        let window: PictureWindow

        public init(controller: PlayerController, window: PictureWindow) {
            self.controller = controller
            self.window = window
        }

        public func makeUIView(context: Context) -> FilmView { FilmView(controller: controller, window: window) }
        public func updateUIView(_ view: FilmView, context: Context) {}
        public static func dismantleUIView(_ view: FilmView, coordinator: ()) { view.end() }
    }

    public final class FilmView: UIView {
        private let controller: PlayerController
        private let smallWindow: PictureWindow
        private var moves: Set<AnyCancellable> = []

        override public static var layerClass: AnyClass { AVPlayerLayer.self }
        private var film: AVPlayerLayer? { layer as? AVPlayerLayer }

        init(controller: PlayerController, window: PictureWindow) {
            self.controller = controller
            smallWindow = window
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            backgroundColor = .black
            guard let film else { return }
            film.videoGravity = .resizeAspect
            film.player = controller.player
            window.follow(film, isPrivate: controller.isPrivateMedia)
            // iOS pauses a video on screen when the app leaves it. Without the picture the sound goes on.
            let center = NotificationCenter.default
            center.publisher(for: UIApplication.didEnterBackgroundNotification).sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.smallWindow.isOpen else { return }
                    self.film?.player = nil
                }
            }.store(in: &moves)
            center.publisher(for: UIApplication.willEnterForegroundNotification).sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.film?.player = self.controller.player
                }
            }.store(in: &moves)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        fileprivate func end() {
            moves.removeAll()
            guard let film else { return }
            smallWindow.leave(film)
            film.player = nil
        }
    }

    /// One line along the bottom of such a picture: the timeline, AirPlay and the small window.
    public struct FilmBar: View {
        @Environment(\.l10n) private var l10n
        let controller: PlayerController
        let knownDuration: Double?
        let window: PictureWindow

        public init(controller: PlayerController, knownDuration: Double?, window: PictureWindow) {
            self.controller = controller
            self.knownDuration = knownDuration
            self.window = window
        }

        public var body: some View {
            HStack(spacing: 0) {
                PlayerTimeline(controller: controller, knownDuration: knownDuration)
                if !controller.isPrivateMedia {
                    RoutePicker(color: .white)
                        .frame(width: 44, height: 44)
                        .accessibilityIdentifier("film-airplay")
                }
                if window.isPossible {
                    Button(action: window.toggle) {
                        Image(systemName: window.isOpen ? "pip.exit" : "pip.enter")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                            .accessibilityLabel(l10n("player.pictureInPicture"))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(window.isOpen ? .isSelected : [])
                    .accessibilityIdentifier("film-picture-in-picture")
                }
            }
        }
    }
#endif
