#if os(macOS)
    import AppKit

    /// The room for the traffic lights in a window's header after the app changed to a language read the other way.
    ///
    /// AppKit keeps the direction it started in and takes a header of the other direction for one that runs against the
    /// system: it then swaps the room at the header's two ends. The lights' room went to the far end, where the page's own
    /// buttons stopped short of the edge, and with the sidebar closed its button lay under the lights. AppKit also counts
    /// the title bar's accessories at both ends, so one without content gives the lights their room back, and one that
    /// counts as less than nothing takes it away from the far end.
    @MainActor enum TitlebarRoom {
        private static var isTurned = false
        private static var watches = false
        /// The windows that were given the room. No other is asked for its title bar's parts: AppKit raises an exception for
        /// a window without a title bar, such as a popover or the one the system opens beside a text field.
        private static let given = NSHashTable<NSWindow>.weakObjects()

        /// Swaps the two ends back in every window, or leaves them to AppKit when its headers have the direction the app
        /// started in.
        static func match(isTurned: Bool) {
            Self.isTurned = isTurned
            NSApp?.windows.forEach(match)
            guard isTurned, !watches else { return }
            watches = true
            // Windows opened later. A full screen has no lights in its header.
            watch(NSWindow.didBecomeKeyNotification, match)
            watch(NSWindow.didExitFullScreenNotification, match)
            watch(NSWindow.willEnterFullScreenNotification, clear)
        }

        private static func watch(_ name: Notification.Name, _ act: @escaping @MainActor (NSWindow) -> Void) {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                guard let window = note.object as? NSWindow else { return }
                MainActor.assumeIsolated { act(window) }
            }
        }

        private static func clear(_ window: NSWindow) {
            guard given.contains(window) else { return }
            given.remove(window)
            for at in window.titlebarAccessoryViewControllers.indices.reversed()
            where window.titlebarAccessoryViewControllers[at] is Accessory {
                window.removeTitlebarAccessoryViewController(at: at)
            }
        }

        static func match(_ window: NSWindow) {
            guard isTurned else { return clear(window) }
            guard window.toolbar != nil, !window.styleMask.contains(.fullScreen),
                !window.titlebarAccessoryViewControllers.contains(where: { $0 is Accessory }), let room = lightsRoom(window)
            else { return }
            given.add(window)
            window.addTitlebarAccessoryViewController(Accessory(room, at: .trailing))
            window.addTitlebarAccessoryViewController(Accessory(-room, at: .leading))
        }

        /// From the window's edge to the end of the lights, with AppKit's own space after them.
        private static func lightsRoom(_ window: NSWindow) -> CGFloat? {
            let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            let lights = kinds.compactMap { window.standardWindowButton($0) }.map { $0.convert($0.bounds, to: nil) }
            guard let first = lights.first, window.standardWindowButton(.closeButton)?.isHidden == false else { return nil }
            let all = lights.reduce(first) { $0.union($1) }
            return min(all.maxX, window.frame.width - all.minX) + 9
        }

        private final class Accessory: NSTitlebarAccessoryViewController {
            init(_ width: CGFloat, at end: NSLayoutConstraint.Attribute) {
                super.init(nibName: nil, bundle: nil)
                view = Room(width)
                layoutAttribute = end
            }

            @available(*, unavailable) required init?(coder: NSCoder) { nil }
        }

        /// Nothing to see, to click or to read aloud.
        private final class Room: NSView {
            private let width: CGFloat

            init(_ width: CGFloat) {
                self.width = width
                super.init(frame: NSRect(x: 0, y: 0, width: abs(width), height: 1))
            }

            @available(*, unavailable) required init?(coder: NSCoder) { nil }

            override var frame: NSRect {
                get {
                    var frame = super.frame
                    if width < 0 { frame.size.width = width }
                    return frame
                }
                set { super.frame = newValue }
            }

            /// AppKit's own view around it would take the clicks meant for the header's buttons. A hidden one still counts.
            override func viewDidMoveToSuperview() {
                super.viewDidMoveToSuperview()
                if let superview, superview.subviews == [self] { superview.isHidden = true }
            }
        }
    }
#endif
