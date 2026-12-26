#if os(macOS)
    import AVKit
    import AppKit
    import Testing

    @testable import AUNPlayer

    @MainActor
    struct PageScrollTests {
        /// A page with a player at its top, in a window that is never shown.
        private final class Scroll: NSScrollView {
            var turns = 0
            override func scrollWheel(with event: NSEvent) { turns += 1 }
        }

        @MainActor private final class Page {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: .borderless, backing: .buffered, defer: true)
            let scroll = Scroll(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
            let player = AVPlayerView(frame: NSRect(x: 0, y: 0, width: 900, height: 500))

            init(covered: Bool) {
                scroll.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 3000))
                scroll.documentView?.addSubview(player)
                window.contentView?.addSubview(scroll)
                player.controlsStyle = .floating
                if covered { PageScroller.cover(player) }
                player.layoutSubtreeIfNeeded()
            }

            func target() -> NSView? {
                window.contentView?.hitTest(player.convert(NSPoint(x: 450, y: 250), to: window.contentView?.superview))
            }

            /// Sends a scroll to what is under the pointer, as a window does.
            func turnWheel() throws {
                let wheel = try #require(
                    CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 200, wheel2: 0, wheel3: 0))
                let event = try #require(NSEvent(cgEvent: wheel))
                for case let cover as PageScroller in player.subviews { cover.event = { event } }
                try #require(target()).scrollWheel(with: event)
            }
        }

        @Test func scrollingOverACoveredPlayerMovesThePage() throws {
            let page = Page(covered: true)
            try page.turnWheel()
            #expect(page.scroll.turns == 1)
        }

        @Test func theCoverTakesNoClicks() {
            let page = Page(covered: true)
            for case let cover as PageScroller in page.player.subviews { cover.event = { nil } }
            let target = page.target()
            #expect(target != nil && !(target is PageScroller))
        }
    }
#endif
