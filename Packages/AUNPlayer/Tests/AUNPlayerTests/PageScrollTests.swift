#if os(macOS)
    import AVKit
    import AppKit
    import SwiftUI
    import Testing

    @testable import AUNPlayer

    @MainActor
    struct PageScrollTests {
        /// A page with a player at its top, in a window that is never shown.
        @MainActor private final class Page {
            private let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: .borderless, backing: .buffered,
                defer: true)
            private let controller = PlayerController(subtitleLoader: { _ in "" })
            private let cover: PageScroller
            var player: NSView? { cover.superview }
            var scroll: NSScrollView? { cover.enclosingScrollView }

            init(scrolls: Bool) throws {
                let player = PlayerSurface(controller: controller).frame(width: 900, height: 500)
                let long = ScrollView {
                    VStack(spacing: 0) {
                        player
                        Color.clear.frame(height: 2500)
                    }
                }
                let page = scrolls ? AnyView(long) : AnyView(player)
                let host = NSHostingView(rootView: page)
                window.contentView = host
                host.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
                host.layoutSubtreeIfNeeded()
                cover = try #require(Self.cover(in: host))
            }

            private static func cover(in view: NSView) -> PageScroller? {
                if let found = view as? PageScroller { return found }
                return view.subviews.lazy.compactMap { cover(in: $0) }.first
            }

            /// What `event` goes to with the pointer on the player, as a window looks it up.
            func target(of event: NSEvent?) throws -> NSView {
                cover.event = { event }
                let content = try #require(window.contentView)
                let point = cover.convert(NSPoint(x: 450, y: 250), to: nil)
                return try #require(content.hitTest(content.superview?.convert(point, from: nil) ?? point))
            }
        }

        private func wheel() throws -> NSEvent {
            let wheel = try #require(
                CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -200, wheel2: 0, wheel3: 0))
            return try #require(NSEvent(cgEvent: wheel))
        }

        @Test func scrollingOverThePlayerMovesThePage() async throws {
            let page = try Page(scrolls: true)
            let scroll = try #require(page.scroll)
            let event = try wheel()
            let top = scroll.contentView.bounds.minY
            let target = try page.target(of: event)
            // Without a video AVKit hands scrolling on by itself, so that the page moves does not say enough.
            #expect(target is PageScroller)
            target.scrollWheel(with: event)
            for _ in 0..<50 where scroll.contentView.bounds.minY == top { try await Task.sleep(for: .milliseconds(20)) }
            #expect(scroll.contentView.bounds.minY > top)
        }

        /// The viewer app's shorts and playlists fill their window.
        @Test func aPlayerOnAPageThatDoesNotScrollKeepsItsScrolling() throws {
            let target = try Page(scrolls: false).target(of: wheel())
            #expect(!(target is PageScroller))
        }

        @Test func clicksGoToThePlayer() throws {
            let page = try Page(scrolls: true)
            let target = try page.target(of: nil)
            #expect(!(target is PageScroller))
            #expect(target.isDescendant(of: try #require(page.player)))
        }
    }
#endif
