#if os(macOS)
    import AUNCoreBridge
    import AppKit
    import Foundation
    import Testing

    @testable import AUNDesign

    /// The launch arguments belong to the whole process, not to one suite of defaults. On the main actor these tests run
    /// one at a time, and never while a test of `AppSettings` (also there) reads the language.
    @MainActor struct AppKitLayoutDirectionTests {
        @Test func arabicMirrorsTheChromeAndKeepsLaunchArguments() throws {
            let defaults = try #require(UserDefaults(suiteName: "AppKitLayoutDirectionTests"))
            let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
            defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
            defaults.setVolatileDomain(["AUNLanguage": "ar"], forName: UserDefaults.argumentDomain)
            AppKitLayoutDirection.match(.ar, defaults: defaults)
            #expect(defaults.bool(forKey: "AppleTextDirection"))
            #expect(defaults.bool(forKey: "NSForceRightToLeftWritingDirection"))
            #expect(defaults.string(forKey: "AUNLanguage") == "ar")
            AppKitLayoutDirection.match(.en, defaults: defaults)
            #expect(!defaults.bool(forKey: "NSForceRightToLeftWritingDirection"))
        }

        @Test func arabicShowsScrollBarsOnlyWhileScrolling() throws {
            let defaults = try #require(UserDefaults(suiteName: "AppKitLayoutDirectionTests"))
            let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
            defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
            // The person's own choice, as macOS passes it: always shown.
            defaults.setVolatileDomain(["AppleShowScrollBars": "Always"], forName: UserDefaults.argumentDomain)
            let own = NSScroller.preferredScrollerStyle
            AppKitLayoutDirection.match(.ar, defaults: defaults)
            #expect(NSScroller.preferredScrollerStyle == .overlay)
            AppKitLayoutDirection.match(.en, defaults: defaults)
            #expect(NSScroller.preferredScrollerStyle == own, "their own again from left to right")
            #expect(defaults.string(forKey: "AppleShowScrollBars") == "Always")
        }

        @Test func aScrollBarLeavesTheOldSideOfAnOpenPage() throws {
            let page = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
            page.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 900))
            page.hasVerticalScroller = true
            page.userInterfaceLayoutDirection = .rightToLeft
            // The bar moves only when its kind changes, and a Mac with a mouse starts with the kind that always shows.
            page.scrollerStyle = .overlay
            page.scrollerStyle = .legacy
            page.tile()
            let bar = try #require(page.verticalScroller)
            #expect(bar.frame.minX < 20, "at the left in a right-to-left page, not at \(bar.frame)")
            page.userInterfaceLayoutDirection = .leftToRight
            AppKitLayoutDirection.useScrollBars(in: page)
            #expect(bar.frame.maxX > 280, "at the right again, not at \(bar.frame)")
            #expect(page.contentView.frame.minX == 0, "no room kept at the left")
        }
    }
#endif
