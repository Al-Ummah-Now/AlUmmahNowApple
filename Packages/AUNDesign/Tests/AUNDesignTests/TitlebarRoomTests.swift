#if os(macOS)
    import AppKit
    import Testing

    @testable import AUNDesign

    /// The header's room after a change of direction. The window is never shown.
    @MainActor @Suite(.serialized) struct TitlebarRoomTests {
        private func makeWindow(toolbar: Bool) -> NSWindow {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 500),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered,
                defer: true)
            window.isReleasedWhenClosed = false
            if toolbar { window.toolbar = NSToolbar(identifier: "TitlebarRoomTests") }
            return window
        }

        @Test func aTurnedWindowSwapsTheRoomOnceAndGivesItBack() throws {
            let window = makeWindow(toolbar: true)
            defer { TitlebarRoom.match(isTurned: false) }
            TitlebarRoom.match(isTurned: true)
            TitlebarRoom.match(window)
            TitlebarRoom.match(window)
            let added = window.titlebarAccessoryViewControllers
            #expect(added.count == 2)
            // Not `width`, which is never below nothing.
            let widths = added.map(\.view.frame.size.width).sorted()
            let last = try #require(widths.last)
            #expect(last > 50, "the lights and a space")
            #expect(widths == [-last, last], "as much away as there is added: \(added.map(\.view.frame))")

            TitlebarRoom.match(isTurned: false)
            TitlebarRoom.match(window)
            #expect(window.titlebarAccessoryViewControllers.isEmpty)
        }

        /// The system opens such a window beside a text field, and a popover is one. AppKit raises an exception when it is
        /// asked for its title bar's parts.
        @Test func aWindowWithoutATitleBarIsNotAskedForOne() {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 80, height: 40), styleMask: [.borderless], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            defer { TitlebarRoom.match(isTurned: false) }
            for isTurned in [true, false] {
                TitlebarRoom.match(isTurned: isTurned)
                TitlebarRoom.match(window)
            }
            #expect(window.toolbar == nil)
        }

        @Test func aWindowWithoutAHeaderIsLeftAlone() {
            let window = makeWindow(toolbar: false)
            defer { TitlebarRoom.match(isTurned: false) }
            TitlebarRoom.match(isTurned: true)
            TitlebarRoom.match(window)
            #expect(window.titlebarAccessoryViewControllers.isEmpty)
        }
    }
#endif
