#if os(macOS)
    import AppKit
    import SwiftUI

    extension View {
        /// A Mac sheet's page as tall as its content, and no taller than the screen has room for below the window's header:
        /// then it scrolls. A sheet that only follows its content put its last button behind the Dock.
        public func fanousSheetHeight() -> some View { modifier(MacSheetHeight()) }
    }

    private struct MacSheetHeight: ViewModifier {
        /// Read once, as the sheet opens: the window under it is the main one then.
        @State private var most = MacSheetHeight.room()

        func body(content: Content) -> some View {
            HeightLimit(most: most) {
                ScrollView { content }.scrollBounceBehavior(.basedOnSize)
            }
        }

        /// The sheet's own title and buttons.
        private static let edges: CGFloat = 130

        private static func room() -> CGFloat {
            guard let window = NSApp.mainWindow, let screen = window.screen else { return 520 }
            let top = window.frame.minY + window.contentLayoutRect.maxY
            return max(240, top - screen.visibleFrame.minY - edges)
        }
    }

    /// Its content's own height, up to `most`. A frame with a maximum takes all it is offered.
    struct HeightLimit: Layout {
        let most: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            guard let page = subviews.first else { return .zero }
            let own = page.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
            return CGSize(width: own.width, height: min(own.height, most))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
#endif
