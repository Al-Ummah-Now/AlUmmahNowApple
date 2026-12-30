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

        /// AppKit has settled the side for the whole process by the first page; the change itself has to move the bar.
        @Test func aChangeOfLanguageMovesTheScrollBarOfAnOpenPage() throws {
            let page = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
            page.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 900))
            page.hasVerticalScroller = true
            let bar = try #require(page.verticalScroller)
            defer { AppKitLayoutDirection.turn(to: .en) }
            for (language, isLeft) in [(AppLanguage.en, false), (.ar, true), (.en, false)] {
                AppKitLayoutDirection.turn(to: language)
                page.scrollerStyle = .legacy
                page.tile()
                #expect((bar.frame.midX < 150) == isLeft, "\(language): \(bar.frame)")
                #expect((page.contentView.frame.minX > 0) == isLeft, "\(language): \(page.contentView.frame)")
            }
        }

        @Test func anAlwaysVisibleScrollBarChangesSidesWithItsRoom() throws {
            let page = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
            page.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 900))
            page.hasVerticalScroller = true
            page.scrollerStyle = .legacy
            page.tile()
            let bar = try #require(page.verticalScroller)
            let width = bar.frame.width
            // Twice each: a page that is right stays as it is.
            for atLeft in [true, true, false, false, true] {
                AppKitLayoutDirection.putScrollBar(of: page, atLeft: atLeft)
                #expect(bar.frame.minX == (atLeft ? 0 : 300 - width))
                #expect(page.contentView.frame.minX == (atLeft ? width : 0), "the room is on the bar's side")
                #expect(page.contentView.frame.width == 300 - width)
            }
        }
    }
#endif
