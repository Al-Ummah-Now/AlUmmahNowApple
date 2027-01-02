import CoreGraphics
import Foundation

#if os(macOS)
    import AppKit
    import SwiftUI
#endif

/// UI automation (`-AUNWindowHeight <points>`, `-AUNWatchWindowHeight <points>`): a Mac window opens at that height
/// instead of its default. Viewer review frames can also set a width with `-AUNWindowWidth`.
public enum AutomationWindow {
    /// The main window's height: the automation value when there is one, else `standard`.
    public static func height(_ standard: CGFloat) -> CGFloat { value("AUNWindowHeight") ?? standard }

    /// The watch window's height (the Viewer opens each video in its own window).
    public static func watchHeight(_ standard: CGFloat) -> CGFloat { value("AUNWatchWindowHeight") ?? standard }

    public static func width(_ standard: CGFloat) -> CGFloat { value("AUNWindowWidth") ?? standard }

    #if os(macOS)
        /// Anchors the review window to its trailing display edge so native menus stay inside the full frame.
        @MainActor @ViewBuilder public static func reviewPlacement(height: CGFloat, rightToLeft: Bool) -> some View {
            if let width = value("AUNWindowWidth") {
                ReviewPlacement(size: CGSize(width: width, height: height), rightToLeft: rightToLeft)
            }
        }

        private struct ReviewPlacement: NSViewRepresentable {
            let size: CGSize
            let rightToLeft: Bool

            func makeNSView(context: Context) -> Anchor {
                let anchor = Anchor()
                anchor.size = size
                anchor.rightToLeft = rightToLeft
                return anchor
            }

            func updateNSView(_ view: Anchor, context: Context) { view.rightToLeft = rightToLeft }

            final class Anchor: NSView {
                var size = CGSize.zero
                var rightToLeft = false

                override func viewDidMoveToWindow() {
                    super.viewDidMoveToWindow()
                    DispatchQueue.main.async { [weak self] in
                        guard let self, let window else { return }
                        let screen =
                            NSScreen.screens.first {
                                $0.backingScaleFactor >= 2 && $0.visibleFrame.width >= size.width
                                    && $0.visibleFrame.height >= size.height
                            } ?? window.screen
                        guard let visible = screen?.visibleFrame else { return }
                        let x = rightToLeft ? visible.minX : visible.maxX - size.width
                        let frame = CGRect(x: x, y: visible.maxY - size.height, width: size.width, height: size.height)
                        window.setFrame(frame, display: true)
                    }
                }
            }
        }
    #endif

    /// Under an automation height, forgets the window frames AppKit saved on earlier launches: a saved frame wins over
    /// the default size, so a launch reopened at the previous launch's height. Call before any window opens.
    public static func forgetSavedFrames() {
        guard value("AUNWindowHeight") != nil || value("AUNWatchWindowHeight") != nil else { return }
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("NSWindow Frame") {
            defaults.removeObject(forKey: key)
        }
    }

    private static func value(_ key: String) -> CGFloat? {
        let points = UserDefaults.standard.double(forKey: key)
        return points > 0 ? CGFloat(points) : nil
    }
}

#if os(iOS)
    import SwiftUI

    /// UI automation (`-AUNNarrowUpright YES`): an iPad window is narrow while it is upright, as one made smaller is. A test
    /// turns the device, as it cannot drag a window's edge. `-AUNNarrowWidth <points>` also draws the app that wide.
    public struct AutomationNarrow: ViewModifier {
        private static let isOn = UserDefaults.standard.bool(forKey: "AUNNarrowUpright")
        private static let width = UserDefaults.standard.double(forKey: "AUNNarrowWidth")

        public init() {}

        public func body(content: Content) -> some View {
            if Self.isOn {
                content.frame(width: Self.width > 0 ? Self.width : nil).onGeometryChange(for: Bool.self) {
                    $0.size.width + $0.safeAreaInsets.leading + $0.safeAreaInsets.trailing
                        < $0.size.height + $0.safeAreaInsets.top + $0.safeAreaInsets.bottom
                } action: { isUpright in
                    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                        for window in scene.windows {
                            window.traitOverrides.horizontalSizeClass = isUpright ? .compact : .regular
                        }
                    }
                }
            } else {
                content
            }
        }
    }
#endif

/// UI automation (`-AUNHideScrollIndicators YES`, set by every screenshot run): scroll views draw no indicators. A
/// landing scroll (`-AUNScrollTo`) shows the overlay scroller, and a frame could catch it mid-fade.
public enum AutomationScrollIndicators {
    public static var hidden: Bool { UserDefaults.standard.bool(forKey: "AUNHideScrollIndicators") }
}
