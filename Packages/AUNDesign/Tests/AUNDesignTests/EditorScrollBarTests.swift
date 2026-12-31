#if os(macOS)
    import AppKit
    import SwiftUI
    import Testing

    @testable import AUNDesign

    /// A text editor on the Mac has a scroll bar only while its text is longer than the field, also where the system always
    /// shows scroll bars. The window is never on the screen.
    @MainActor struct EditorScrollBarTests {
        private func showsBar(_ text: String) async throws -> Bool {
            let page = TextEditor(text: .constant(text)).scrollBarOnlyWhenNeeded().frame(width: 300, height: 120)
            let window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 300, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = NSHostingView(rootView: page)
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            let scroll = try #require(editor(in: window.contentView))
            scroll.scrollerStyle = .legacy
            scroll.tile()
            scroll.reflectScrolledClipView(scroll.contentView)
            #expect(scroll.autohidesScrollers)
            return scroll.hasVerticalScroller && scroll.verticalScroller?.isHidden == false
        }

        private func editor(in view: NSView?) -> NSScrollView? {
            if let scroll = view as? NSScrollView, scroll.documentView is NSTextView { return scroll }
            return view?.subviews.lazy.compactMap { self.editor(in: $0) }.first
        }

        @Test func oneLineHasNoBar() async throws { #expect(try await !showsBar("A new lesson tonight.")) }

        @Test func aLongTextHasOne() async throws {
            #expect(try await showsBar(Array(repeating: "A new lesson tonight.", count: 30).joined(separator: "\n")))
        }
    }
#endif
