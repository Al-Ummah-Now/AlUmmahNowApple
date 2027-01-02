import AUNCoreBridge
import AUNDesign
import AVKit
import SwiftUI

#if os(iOS)
    import SafariServices
#endif

#if os(tvOS)
    /// The channels credited on what plays, as a button in the player's own bar.
    public struct PlayerCredit {
        let title: String
        let open: @MainActor () -> Void

        public init(title: String, open: @escaping @MainActor () -> Void) {
            self.title = title
            self.open = open
        }
    }
#endif

#if os(iOS) || os(tvOS)
    /// AVKit's player view: gives PiP, AirPlay, fullscreen and system transport controls.
    public struct PlayerSurface: UIViewControllerRepresentable {
        let controller: PlayerController
        let reportTitle: String?
        let reportIdentifier: String
        let onReport: (@MainActor () -> Void)?
        #if os(tvOS)
            var credit: PlayerCredit?
            var isPicture = false
        #endif
        @Environment(\.fanous) private var theme
        @Environment(\.l10n) private var l10n

        public init(
            controller: PlayerController, reportTitle: String? = nil, reportIdentifier: String = "tv-report-video",
            onReport: (@MainActor () -> Void)? = nil
        ) {
            self.controller = controller
            self.reportTitle = reportTitle
            self.reportIdentifier = reportIdentifier
            self.onReport = onReport
        }

        #if os(tvOS)
            /// The surface with the credit's button, first in the bar.
            public func credit(_ credit: PlayerCredit?) -> PlayerSurface {
                var surface = self
                surface.credit = credit
                return surface
            }

            /// Only the moving picture: no controls, no captions, and nothing to focus. The page around it has them
            /// (`FilmPicture` on iPhone and iPad).
            public func picture() -> PlayerSurface {
                var surface = self
                surface.isPicture = true
                return surface
            }
        #endif

        public func makeCoordinator() -> Coordinator { Coordinator(controller: controller) }

        public func makeUIViewController(context: Context) -> AVPlayerViewController {
            let view = AVPlayerViewController()
            view.player = controller.player
            view.speeds = []
            #if os(iOS)
                view.updatesNowPlayingInfoCenter = false
                view.allowsPictureInPicturePlayback = !controller.isPrivateMedia
                view.canStartPictureInPictureAutomaticallyFromInline = !controller.isPrivateMedia
                view.delegate = context.coordinator
                context.coordinator.attach(view)
            #endif
            #if os(tvOS)
                if isPicture {
                    view.showsPlaybackControls = false
                    view.view.isUserInteractionEnabled = false
                    view.view.backgroundColor = .black
                    return view
                }
            #endif
            #if os(iOS)
                let container = SubtitleTouchView(frame: view.view.bounds)
                container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                var subtitles = SubtitleOverlay(controller: controller)
                subtitles.creditFrameChanged = { [weak container] in container?.creditFrame = $0 }
                subtitles.openCredit = { [weak view] url in
                    guard let view, view.presentedViewController == nil, SafeInput.isSafeExternalURL(url) else { return }
                    let browser = SFSafariViewController(url: url)
                    browser.modalPresentationStyle = .overFullScreen
                    view.present(browser, animated: true)
                }
                context.coordinator.subtitleOverlay = installOverlay(subtitles, in: container, on: view)
                view.view.addSubview(container)
            #elseif os(tvOS)
                if let content = view.contentOverlayView {
                    context.coordinator.subtitleOverlay = installOverlay(
                        SubtitleOverlay(controller: controller), in: content, on: view)
                }
            #endif
            return view
        }

        private func installOverlay(
            _ subtitles: SubtitleOverlay, in container: UIView, on playerView: AVPlayerViewController
        ) -> UIHostingController<SubtitleOverlay> {
            var subtitles = subtitles
            subtitles.hostedTheme = theme
            let overlay = UIHostingController(rootView: subtitles)
            playerView.addChild(overlay)
            overlay.view.backgroundColor = .clear
            #if os(tvOS)
                overlay.view.isUserInteractionEnabled = false
            #endif
            overlay.view.frame = container.bounds
            overlay.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.addSubview(overlay.view)
            overlay.didMove(toParent: playerView)
            return overlay
        }

        public static func dismantleUIViewController(_ view: AVPlayerViewController, coordinator: Coordinator) {
            #if os(iOS)
                coordinator.detach()
            #endif
        }

        public func updateUIViewController(_ view: AVPlayerViewController, context: Context) {
            if let overlay = context.coordinator.subtitleOverlay, overlay.rootView.hostedTheme != theme {
                overlay.rootView.hostedTheme = theme
            }
            #if os(tvOS)
                if isPicture { return }
                view.transportBarCustomMenuItems = TransportMenus.items(
                    controller: controller, l10n: l10n, reportTitle: reportTitle,
                    reportIdentifier: reportIdentifier, onReport: onReport, credit: credit)
            #endif
        }

        @MainActor
        public final class Coordinator: NSObject {
            let controller: PlayerController
            fileprivate weak var subtitleOverlay: UIHostingController<SubtitleOverlay>?
            #if os(iOS)
                private weak var view: AVPlayerViewController?
                private var isInPictureInPicture = false
                private var tokens: [NSObjectProtocol] = []
            #endif

            init(controller: PlayerController) { self.controller = controller }

            #if os(iOS)
                /// iOS pauses a video attached to a view in the background. Detaching keeps the audio playing.
                func attach(_ view: AVPlayerViewController) {
                    self.view = view
                    let center = NotificationCenter.default
                    tokens.append(
                        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) {
                            [weak self] _ in
                            MainActor.assumeIsolated {
                                guard let self, !self.isInPictureInPicture else { return }
                                self.view?.player = nil
                            }
                        })
                    tokens.append(
                        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) {
                            [weak self] _ in
                            MainActor.assumeIsolated {
                                guard let self else { return }
                                self.view?.player = self.controller.player
                            }
                        })
                }

                func detach() {
                    controller.isFullScreen = false
                    for token in tokens { NotificationCenter.default.removeObserver(token) }
                    tokens.removeAll()
                }
            #endif
        }
    }

    #if os(iOS)
        /// Keeps AVKit's native hit testing outside the credit button.
        private final class SubtitleTouchView: UIView {
            var creditFrame: CGRect = .null

            override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
                creditFrame.contains(point)
            }
        }

        extension PlayerSurface.Coordinator: AVPlayerViewControllerDelegate {
            nonisolated public func playerViewControllerWillStartPictureInPicture(_ view: AVPlayerViewController) {
                MainActor.assumeIsolated { setPictureInPicture(true) }
            }

            nonisolated public func playerViewControllerDidStopPictureInPicture(_ view: AVPlayerViewController) {
                MainActor.assumeIsolated { setPictureInPicture(false) }
            }

            /// The page lies under the full-screen player as if nothing had changed, so only AVKit tells.
            nonisolated public func playerViewController(
                _ view: AVPlayerViewController,
                willBeginFullScreenPresentationWithAnimationCoordinator coordinator: any UIViewControllerTransitionCoordinator
            ) {
                MainActor.assumeIsolated {
                    controller.isFullScreen = true
                    coordinator.animate(alongsideTransition: nil) { [controller] in
                        if $0.isCancelled { controller.isFullScreen = false }
                    }
                }
            }

            /// A swipe down can stop halfway: the page is back only when the move is complete.
            nonisolated public func playerViewController(
                _ view: AVPlayerViewController,
                willEndFullScreenPresentationWithAnimationCoordinator coordinator: any UIViewControllerTransitionCoordinator
            ) {
                MainActor.assumeIsolated {
                    _ = coordinator.animate(alongsideTransition: nil) { [controller] in
                        if !$0.isCancelled { controller.isFullScreen = false }
                    }
                }
            }

            private func setPictureInPicture(_ active: Bool) { isInPictureInPicture = active }
        }
    #endif
#elseif os(macOS)
    public struct PlayerSurface: View {
        let controller: PlayerController

        public init(controller: PlayerController) { self.controller = controller }

        public var body: some View {
            ZStack {
                PlayerViewBridge(player: controller.player, isPrivate: controller.isPrivateMedia)
                SubtitleOverlay(controller: controller)
            }
        }
    }

    private struct PlayerViewBridge: NSViewRepresentable {
        let player: AVPlayer
        let isPrivate: Bool

        func makeNSView(context: Context) -> AVPlayerView {
            let view = AVPlayerView()
            view.player = player
            view.controlsStyle = .floating
            view.allowsPictureInPicturePlayback = !isPrivate
            // Private media never offers the share menu (save, AirDrop, Messages).
            if isPrivate { view.showsSharingServiceButton = false }
            view.speeds = []
            PageScroller.cover(view)
            return view
        }

        func updateNSView(_ view: AVPlayerView, context: Context) {}
    }

    /// Lies over a player on a page that scrolls and takes only scrolling, which it hands on to the page: AVKit alone winds
    /// the video with it, and a page that is mostly player then does not scroll. Clicks go to the player, and so does
    /// scrolling where no page scrolls around it.
    final class PageScroller: NSView {
        /// The event the pointer's target is looked up for.
        var event: () -> NSEvent? = { NSApp.currentEvent }

        static func cover(_ player: AVPlayerView) {
            let scroller = PageScroller(frame: player.bounds)
            scroller.autoresizingMask = [.width, .height]
            player.addSubview(scroller, positioned: .above, relativeTo: nil)
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            enclosingScrollView != nil && event()?.type == .scrollWheel ? super.hitTest(point) : nil
        }

        override func scrollWheel(with event: NSEvent) {
            // The next responder is the player, which would wind the video.
            superview?.superview?.scrollWheel(with: event)
        }
    }
#endif
