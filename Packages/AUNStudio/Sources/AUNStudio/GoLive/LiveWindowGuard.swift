#if os(macOS)
    import AppKit
    import SwiftUI

    /// Asks before a stream goes off air because its window closes or the app quits.
    @MainActor
    public enum LiveQuitGuard {
        /// Shows the question; set while a stream is on air.
        static var ask: (() -> Void)?

        /// True when a stream is on air: the question is on screen now, and quitting waits for its answer.
        public static func blocks() -> Bool {
            guard let ask else { return false }
            ask()
            return true
        }
    }

    struct LiveWindowGuard: NSViewRepresentable {
        let isOnAir: Bool
        let ask: () -> Void

        func makeCoordinator() -> Delegate { Delegate() }
        func makeNSView(context: Context) -> NSView { NSView() }

        func updateNSView(_ view: NSView, context: Context) {
            let delegate = context.coordinator
            delegate.ask = isOnAir ? ask : nil
            LiveQuitGuard.ask = delegate.ask
            guard isOnAir else { return delegate.release() }
            // The view joins its window after the first update.
            DispatchQueue.main.async { delegate.watch(view.window) }
        }

        static func dismantleNSView(_ view: NSView, coordinator: Delegate) {
            LiveQuitGuard.ask = nil
            coordinator.release()
        }

        /// Stands in front of the window's own delegate for one question and passes everything else on.
        @MainActor
        final class Delegate: NSObject, NSWindowDelegate {
            var ask: (() -> Void)?
            private weak var window: NSWindow?
            /// AppKit asks a window's delegate on the main thread only.
            nonisolated(unsafe) private weak var original: (any NSWindowDelegate)?

            func watch(_ window: NSWindow?) {
                guard ask != nil, let window, window.delegate !== self else { return }
                self.window = window
                original = window.delegate
                window.delegate = self
            }

            func release() {
                ask = nil
                if let window, window.delegate === self { window.delegate = original }
                window = nil
            }

            func windowShouldClose(_ sender: NSWindow) -> Bool {
                if let ask {
                    ask()
                    return false
                }
                return original?.windowShouldClose?(sender) ?? true
            }

            nonisolated override func responds(to selector: Selector!) -> Bool {
                super.responds(to: selector) || original?.responds(to: selector) == true
            }

            nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
                original?.responds(to: selector) == true ? original : nil
            }
        }
    }

    extension View {
        /// Ending the Mac's stream asks first, also when the window closes on it; `show` opens the Live page.
        func guardsLiveStream(of session: StudioSession, confirmsEnd: Binding<Bool>, show: @escaping () -> Void) -> some View {
            confirmsLiveEnd(confirmsEnd) { Task { await session.live?.end() } }
                .background {
                    LiveWindowGuard(isOnAir: session.live?.isOnAir == true) {
                        show()
                        confirmsEnd.wrappedValue = true
                    }
                }
        }
    }
#endif
