#if os(macOS)
    import AUNCoreBridge
    import Foundation

    /// The Mac window chrome (traffic lights, title bar, toolbar) follows the app's language, not the system's.
    ///
    /// SwiftUI's `layoutDirection` mirrors only the content. With AppKit left-to-right under a right-to-left
    /// split view, the window toolbar loses its items (no channel switcher, no account button) in Arabic.
    /// AppKit reads its direction once, at launch, so this runs before the first window; a language change
    /// in the app mirrors the chrome on the next launch.
    public enum AppKitLayoutDirection {
        public static func match(_ language: AppLanguage, defaults: UserDefaults = .standard) {
            var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
            arguments["AppleTextDirection"] = language.isRTL
            arguments["NSForceRightToLeftWritingDirection"] = language.isRTL
            // With scroll bars always shown, a right-to-left SwiftUI scroll view takes mouse clicks and accessibility
            // positions one scroll bar width (17 points) to the side of what it draws, and one more after each
            // scroll. Scroll bars that show while scrolling, over the content, take no width and move nothing.
            if language.isRTL { arguments["AppleShowScrollBars"] = "WhenScrolling" }
            defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        }
    }
#endif
