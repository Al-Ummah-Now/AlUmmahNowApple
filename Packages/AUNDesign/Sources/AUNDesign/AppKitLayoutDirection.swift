#if os(macOS)
    import AUNCoreBridge
    import AppKit
    import SwiftUI

    /// The Mac window chrome (traffic lights, title bar, toolbar) follows the app's language, not the system's.
    ///
    /// SwiftUI's `layoutDirection` mirrors only the content. With AppKit left-to-right under a right-to-left
    /// split view, the window toolbar loses its items (no channel switcher, no account button) in Arabic.
    /// AppKit reads its direction once, at launch, so `match` runs before the first window. For a language picked while the
    /// app runs, `turn` gives AppKit the new direction and `TurningSplitView` turns the open window over.
    public enum AppKitLayoutDirection {
        @MainActor public static func match(_ language: AppLanguage, defaults: UserDefaults = .standard) {
            var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
            arguments["AppleTextDirection"] = language.isRTL
            arguments["NSForceRightToLeftWritingDirection"] = language.isRTL
            defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
            showScrollBars(for: language)
        }

        /// What AppKit answers since the language changed; it cannot be told, only answered for.
        @MainActor private static var turned: NSUserInterfaceLayoutDirection?
        /// The language changed since launch.
        @MainActor static var hasTurned: Bool { turned != nil }
        @MainActor private(set) static var startedRightToLeft = false
        /// AppKit's first direction again for a moment, for a new split view in an app that started right to left.
        @MainActor static var isBackAtStart = false
        @MainActor private static var answer: NSUserInterfaceLayoutDirection {
            isBackAtStart && startedRightToLeft ? .rightToLeft : turned ?? .leftToRight
        }
        @MainActor private static var laysOutToolbars = false
        @MainActor private static var laysOutToolbarsAgain = false
        @MainActor private static var hidesScrollBars = false
        @MainActor private static var answersForScrollBars = false
        @MainActor private static var tellsOfScrollBars = false

        /// The app, its windows' title bars and new scroll views take the new direction. Nothing happens before the first
        /// change: at launch the direction is AppKit's own.
        @MainActor static func turn(to language: AppLanguage) {
            if turned == nil {
                startedRightToLeft = NSApp?.userInterfaceLayoutDirection == .rightToLeft
                answerForAppKit()
            }
            turned = language.isRTL ? .rightToLeft : .leftToRight
            // As at launch, and in the pages that are open.
            showScrollBars(for: language)
            showScrollBarsInOpenPages()
        }

        /// Until AppKit has laid the window out, before the next step. On a busy Mac the time alone may pass without a
        /// layout, so the main run loop also has to come to rest: windows are laid out just before it does.
        @MainActor static func settle() async {
            await rest()
            // Not part of the caller's task: a step may not be cut short when its view goes away.
            await Task { try? await Task.sleep(for: .milliseconds(100)) }.value
            await rest()
        }

        @MainActor private static func rest() async {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                let activity = CFRunLoopActivity.beforeWaiting.rawValue
                let observer = CFRunLoopObserverCreateWithHandler(nil, activity, false, .max) { _, _ in done.resume() }
                CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            }
        }

        /// A taller header makes a window higher for a moment. Where the window filled the screen, AppKit moved it down and
        /// left it there, its end behind the Dock. So every window goes back to where it was before `work`.
        @MainActor static func keepingWindowsInPlace(_ work: @MainActor () async -> Void) async {
            let places = NSApp.windows.filter { $0.isVisible && $0.sheetParent == nil && $0.toolbar != nil }
                .map { (window: $0, frame: $0.frame) }
            await work()
            for _ in 0..<2 {
                for (window, frame) in places where window.isVisible && window.frame != frame {
                    window.setFrame(frame, display: true)
                }
                await settle()
            }
        }

        /// The header's buttons take their new places only when the toolbar is laid out anew.
        @MainActor static func layOutToolbars() async {
            // Several windows turn together; the first one's call does it for all. A page that came meanwhile, for example by
            // signing in, brought its own header buttons, so they are all laid out once more.
            guard !laysOutToolbars else {
                laysOutToolbarsAgain = true
                return
            }
            laysOutToolbars = true
            defer { laysOutToolbars = false }
            repeat {
                laysOutToolbarsAgain = false
                await keepingWindowsInPlace { await layOutToolbarsInWindows() }
            } while laysOutToolbarsAgain
        }

        @MainActor private static func layOutToolbarsInWindows() async {
            let windows = NSApp.windows.filter { $0.isVisible && $0.toolbar != nil }
            // A window without a title keeps its buttons where they are, so the title shows for as long.
            let looks = windows.map { ($0.toolbarStyle, $0.titleVisibility) }
            for window in windows {
                window.toolbarStyle = .expanded
                window.titleVisibility = .visible
            }
            await settle()
            for (window, look) in zip(windows, looks) { (window.toolbarStyle, window.titleVisibility) = look }
            // The buttons above the sidebar change sides only when the title bar is built anew, which the content's share of
            // it brings about.
            for window in windows {
                window.styleMask.formSymmetricDifference(.fullSizeContentView)
                window.styleMask.formSymmetricDifference(.fullSizeContentView)
            }
            TitlebarRoom.match(isTurned: turned != nil && (turned == .rightToLeft) != startedRightToLeft)
            // Again, now that every page has the new direction.
            showScrollBarsInOpenPages()
        }

        @MainActor private static func showScrollBarsInOpenPages() {
            for window in NSApp?.windows ?? [] { window.contentView.map(useScrollBars) }
            tellsOfScrollBars = true
            NotificationCenter.default.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
            tellsOfScrollBars = false
        }

        /// `tile` puts the scroll bar on its side, also where the kind of scroll bar stays the same.
        @MainActor static func useScrollBars(in view: NSView) {
            if let page = view as? NSScrollView {
                if let turned, page.userInterfaceLayoutDirection != turned { page.userInterfaceLayoutDirection = turned }
                page.scrollerStyle = NSScroller.preferredScrollerStyle
                page.tile()
            }
            view.subviews.forEach(useScrollBars)
        }

        @MainActor private static func answerForAppKit() {
            let direction: @convention(block) (AnyObject) -> Int = { _ in
                MainActor.assumeIsolated { answer }.rawValue
            }
            for (type, getter) in [
                (NSApplication.self as AnyClass, #selector(getter: NSApplication.userInterfaceLayoutDirection)),
                (NSWindow.self as AnyClass, #selector(getter: NSWindow.windowTitlebarLayoutDirection)),
            ] {
                guard let method = class_getInstanceMethod(type, getter) else { continue }
                method_setImplementation(method, imp_implementationWithBlock(direction))
            }
            placeScrollBars()
        }

        /// AppKit settles the scroll bars' side for the whole app when it lays out the first one that always shows, and
        /// asks neither the app nor the page again: with a mouse, a page turned to English kept the bar, and the room for
        /// it, at the left. So each page's bar is put on its side after AppKit has laid the page out.
        @MainActor private static func placeScrollBars() {
            let tile = #selector(NSScrollView.tile)
            guard let method = class_getInstanceMethod(NSScrollView.self, tile) else { return }
            typealias Tile = @convention(c) (NSScrollView, Selector) -> Void
            let own = unsafeBitCast(method_getImplementation(method), to: Tile.self)
            let placed: @convention(block) (NSScrollView) -> Void = { page in
                own(page, tile)
                MainActor.assumeIsolated {
                    if let turned { putScrollBar(of: page, atLeft: turned == .rightToLeft) }
                }
            }
            method_setImplementation(method, imp_implementationWithBlock(placed))
        }

        @MainActor static func putScrollBar(of page: NSScrollView, atLeft: Bool) {
            guard let bar = page.verticalScroller, bar.frame.width > 0, bar.frame.width < page.bounds.width,
                (bar.frame.midX < page.bounds.midX) != atLeft
            else { return }
            let parts: [NSView?] = [bar, page.contentView, page.horizontalScroller]
            for part in parts.compactMap({ $0 }) {
                part.setFrameOrigin(NSPoint(x: page.bounds.width - part.frame.maxX, y: part.frame.minY))
            }
        }

        /// With scroll bars always shown, a right-to-left SwiftUI scroll view takes mouse clicks and accessibility positions
        /// one scroll bar width (17 points) to the side of what it draws, and one more after each scroll. Scroll bars that
        /// show while scrolling, over the content, take no width and move nothing. From left to right they are the person's
        /// own, asked for each time: AppKit knows them only some time after the start.
        @MainActor private static func showScrollBars(for language: AppLanguage) {
            hidesScrollBars = language.isRTL
            let getter = #selector(getter: NSScroller.preferredScrollerStyle)
            guard language.isRTL, !answersForScrollBars, let method = class_getClassMethod(NSScroller.self, getter) else {
                return
            }
            answersForScrollBars = true
            typealias Getter = @convention(c) (AnyObject, Selector) -> Int
            let own = unsafeBitCast(method_getImplementation(method), to: Getter.self)
            let style: @convention(block) (AnyObject) -> Int = { scroller in
                MainActor.assumeIsolated { hidesScrollBars } ? NSScroller.Style.overlay.rawValue : own(scroller, getter)
            }
            method_setImplementation(method, imp_implementationWithBlock(style))
            // Soon after the start, and when a mouse comes or goes, AppKit gives the open pages its own choice without
            // asking.
            NotificationCenter.default.addObserver(
                forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: nil
            ) { _ in
                MainActor.assumeIsolated {
                    guard hidesScrollBars, !tellsOfScrollBars else { return }
                    DispatchQueue.main.async { showScrollBarsInOpenPages() }
                }
            }
        }
    }
#endif
