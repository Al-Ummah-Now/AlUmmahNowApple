#if os(macOS)
    import AUNCoreBridge
    import AppKit
    import SwiftUI
    import Testing

    @testable import AUNFeatures
    @testable import AUNPlayer

    @MainActor
    struct WatchPageScrollTests {
        /// The part of the player that takes scrolling, once the page has loaded.
        private func cover(in view: NSView) -> PageScroller? {
            if let found = view as? PageScroller { return found }
            return view.subviews.lazy.compactMap { cover(in: $0) }.first
        }

        /// The watch page with the player beside the details, and above them where the window is narrow.
        @Test(arguments: [1000.0, 600.0]) func scrollingOverTheVideoMovesTheWatchPage(width: Double) async throws {
            let size = NSRect(x: 0, y: 0, width: width, height: 420)
            let window = NSWindow(contentRect: size, styleMask: .borderless, backing: .buffered, defer: true)
            let site = try #require(URL(string: "https://fixtures.invalid"))
            let page = WatchView(videoID: "fixture-1", catalog: FixtureCatalogService(), webBaseURL: site)
            let host = NSHostingView(rootView: page)
            window.contentView = host
            host.frame = size
            var found: PageScroller?
            for _ in 0..<250 where found == nil {
                host.layoutSubtreeIfNeeded()
                found = cover(in: host)
                if found == nil { try await Task.sleep(for: .milliseconds(20)) }
            }
            let cover = try #require(found)
            let wheel = try #require(
                CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -100, wheel2: 0, wheel3: 0))
            let event = try #require(NSEvent(cgEvent: wheel))
            cover.event = { event }
            #expect(cover.hitTest(cover.convert(NSPoint(x: 20, y: 20), to: cover.superview)) === cover)

            let scroll = try #require(cover.enclosingScrollView)
            let top = scroll.contentView.bounds.minY
            cover.scrollWheel(with: event)
            for _ in 0..<100 where scroll.contentView.bounds.minY == top { try await Task.sleep(for: .milliseconds(20)) }
            #expect(scroll.contentView.bounds.minY > top)
        }
    }
#endif
