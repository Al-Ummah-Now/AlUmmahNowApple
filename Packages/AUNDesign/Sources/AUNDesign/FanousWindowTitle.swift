#if os(macOS)
    import SwiftUI

    /// The window's title as a part of the header, beside the sidebar button. The system's own title stays on its old side
    /// when the window changes to a language that is read the other way, and is white instead of the header's text colour.
    /// The system's title also kept the page's own buttons at the far end, which the space after this one does.
    /// Put it after `FanousSidebarToggle`, with `fanousWindowTitleHidden` on the same page. macOS 14 cannot take the
    /// system's title away, so it keeps that one.
    public struct FanousWindowTitle: ToolbarContent {
        private let text: String

        public init(_ text: String) { self.text = text }

        public var body: some ToolbarContent {
            if #available(macOS 26, *) {
                item.sharedBackgroundVisibility(.hidden)
                ToolbarSpacer(.flexible, placement: .navigation)
            } else if #available(macOS 15, *) {
                item
                ToolbarItem(placement: .navigation) { Spacer() }
            }
        }

        private var item: some ToolbarContent {
            ToolbarItem(placement: .navigation) { FanousHeaderTitle(text).id(text) }
        }
    }

    extension View {
        /// No system title in the header; the window keeps its name for the Window menu and VoiceOver.
        @ViewBuilder public func fanousWindowTitleHidden() -> some View {
            if #available(macOS 15, *) { toolbar(removing: .title) } else { self }
        }
    }
#endif
