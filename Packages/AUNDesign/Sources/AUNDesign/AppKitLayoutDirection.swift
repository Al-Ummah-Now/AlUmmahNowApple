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
            // With scroll bars always shown, a right-to-left SwiftUI scroll view takes mouse clicks and accessibility
            // positions one scroll bar width (17 points) to the side of what it draws, and one more after each
            // scroll. Scroll bars that show while scrolling, over the content, take no width and move nothing.
            if language.isRTL {
                // What the person chose, read before it is covered, comes back with a left-to-right language.
                if defaults === UserDefaults.standard { answerForScrollBars(startingRightToLeft: true) }
                arguments["AppleShowScrollBars"] = "WhenScrolling"
            }
            defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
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
        /// The person's own scroll bars, once `NSScroller` is answered for.
        @MainActor private static var ownScrollBars: NSScroller.Style?
        @MainActor private static var scrollBars = NSScroller.Style.overlay

        /// The app, its windows' title bars and new scroll views take the new direction. Nothing happens before the first
        /// change: at launch the direction is AppKit's own.
        @MainActor static func turn(to language: AppLanguage) {
            if turned == nil {
                startedRightToLeft = NSApp?.userInterfaceLayoutDirection == .rightToLeft
                answerForAppKit()
                answerForScrollBars(startingRightToLeft: false)
            }
            turned = language.isRTL ? .rightToLeft : .leftToRight
            // As at launch: without a width of their own from right to left, else as the person has them.
            scrollBars = language.isRTL ? .overlay : ownScrollBars ?? .overlay
            for window in NSApp?.windows ?? [] { window.contentView.map(useScrollBars) }
            // SwiftUI's open pages keep the room for the bars they had until they are told.
            NotificationCenter.default.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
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

        /// The header's buttons take their new places only when the toolbar is laid out anew.
        @MainActor static func layOutToolbars() async {
            // Several windows turn together; the first one's call does it for all.
            guard !laysOutToolbars else { return }
            laysOutToolbars = true
            defer { laysOutToolbars = false }
            let windows = NSApp.windows.filter { $0.isVisible && $0.toolbar != nil }
            // A window without a title keeps its buttons where they are, so the title shows for as long.
            let looks = windows.map { ($0.toolbarStyle, $0.titleVisibility) }
            for window in windows {
                window.toolbarStyle = .expanded
                window.titleVisibility = .visible
            }
            await settle()
            for (window, look) in zip(windows, looks) { (window.toolbarStyle, window.titleVisibility) = look }
            // The room kept for the traffic lights stays on their old side until they are away for a moment.
            let lights = windows.flatMap { window in
                [.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
            }
            .filter { !$0.isHidden }
            for light in lights { light.isHidden = true }
            await settle()
            for light in lights { light.isHidden = false }
            // The buttons above the sidebar change sides only when the title bar is built anew, which the content's share of
            // it brings about.
            for window in windows {
                window.styleMask.formSymmetricDifference(.fullSizeContentView)
                window.styleMask.formSymmetricDifference(.fullSizeContentView)
            }
        }

        @MainActor private static func useScrollBars(in view: NSView) {
            (view as? NSScrollView)?.scrollerStyle = scrollBars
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
        }

        @MainActor private static func answerForScrollBars(startingRightToLeft: Bool) {
            guard ownScrollBars == nil else { return }
            let own = NSScroller.preferredScrollerStyle
            ownScrollBars = own
            scrollBars = startingRightToLeft ? .overlay : own
            let style: @convention(block) (AnyObject) -> Int = { _ in
                MainActor.assumeIsolated { scrollBars.rawValue }
            }
            guard let method = class_getClassMethod(NSScroller.self, #selector(getter: NSScroller.preferredScrollerStyle))
            else { return }
            method_setImplementation(method, imp_implementationWithBlock(style))
        }
    }
#endif
