import XCTest

/// Review frames of a channel's page while it is live, with only streams to come, and with none; its Live tab; its Home
/// with the creator's live and community sections; and the account sheet's "Your channels".
@MainActor
enum ViewerChannelLiveFrames {
    static func record(_ test: XCTestCase, language: String, theme: String) {
        let channel = ["-AUNOpenChannel", "fixture-channel"]
        func shot(_ index: Int, _ name: String) -> StoreScreenshot.Shot {
            .init(language: language, theme: theme, index: index, name: name)
        }

        let live = launch(language, theme, channel + ["-AUNFixtureChannelLive", "live"])
        XCTAssertTrue(any(live, "channel-live-now").waitForExistence(timeout: 30), live.debugDescription)
        capture(live, test, shot(80, "channel-live"))
        openLiveTab(live)
        XCTAssertTrue(any(live, "channel-live-tab").waitForExistence(timeout: 20), live.debugDescription)
        capture(live, test, shot(81, "channel-live-tab"))
        live.terminate()

        let coming = launch(language, theme, channel + ["-AUNFixtureChannelLive", "upcoming"])
        openLiveTab(coming)
        XCTAssertTrue(any(coming, "channel-live-tab").waitForExistence(timeout: 20), coming.debugDescription)
        XCTAssertFalse(any(coming, "channel-live-now").exists)
        capture(coming, test, shot(82, "channel-upcoming"))
        coming.terminate()

        let none = launch(language, theme, channel)
        XCTAssertTrue(any(none, "viewer-channel-tab-home").waitForExistence(timeout: 30), none.debugDescription)
        XCTAssertFalse(any(none, "viewer-channel-tab-live").exists)
        capture(none, test, shot(83, "channel-no-live"))
        none.terminate()

        // The creator's own sections show the stream, so the card above the tabs does not repeat it.
        let sections = launch(
            language, theme,
            channel + ["-AUNFixtureChannelLive", "live", "-AUNFixtureHomeSections", "YES"])
        XCTAssertTrue(
            any(sections, "viewer-channel-tab-home").waitForExistence(timeout: 30), sections.debugDescription)
        let card = any(sections, "live-card-\(FixtureIDs.live)")
        reveal(card, in: sections)
        XCTAssertFalse(any(sections, "channel-live-now").exists, sections.debugDescription)
        capture(sections, test, shot(84, "channel-home-live"))
        let post = sections.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "section-post-")
        ).firstMatch
        reveal(post, in: sections)
        capture(sections, test, shot(85, "channel-home-posts"))
        // Clearing the frame's edges may have moved the card.
        reveal(post, in: sections)
        open(post, in: sections)
        XCTAssertTrue(any(sections, "post-page").waitForExistence(timeout: 20), sections.debugDescription)
        StoreScreenshot.capture(sections, test, shot(86, "channel-post"))
        sections.terminate()

        #if !os(tvOS)
            // Apple TV has no sign-in, so no account sheet.
            #if os(macOS)
                // The page behind the sheet does not scroll, so the window ends between its rows.
                let account = StoreScreenshot.launch(
                    language, theme,
                    extra: [
                        "-AUNFixtureSignedIn", "YES", "-AUNWindowHeight", "\(Int(StoreScreenshot.viewerTrendingHeight))",
                    ])
            #else
                let account = launch(language, theme, ["-AUNFixtureSignedIn", "YES"])
            #endif
            ViewerNavigationFrames.open(account.buttons["account-button"].firstMatch, in: account)
            let row = account.descendants(matching: .any).matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "your-channel-")
            ).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 20), account.debugDescription)
            StoreScreenshot.capture(account, test, shot(87, "your-channels"))
            ViewerNavigationFrames.open(row, in: account)
            XCTAssertTrue(
                any(account, "viewer-channel-tab-home").waitForExistence(timeout: 30), account.debugDescription)
            account.terminate()
        #endif
    }

    private static func launch(_ language: String, _ theme: String, _ extra: [String]) -> XCUIApplication {
        #if os(macOS)
            // At the top of the screen, clear of the Dock, and narrow enough that the cover leaves room for the page.
            let window = ["-AUNWindowWidth", "900", "-AUNWindowHeight", "800", "-AUNWatchWindowHeight", "800"]
        #else
            let window: [String] = []
        #endif
        return StoreScreenshot.launch(language, theme, extra: extra + window)
    }

    /// Scrolls until no text is cut by an edge of the screen or window.
    private static func capture(_ app: XCUIApplication, _ test: XCTestCase, _ shot: StoreScreenshot.Shot) {
        #if os(tvOS)
            StoreScreenshot.capture(app, test, shot)
        #else
            ViewerNavigationFrames.captureLifting(app, test, shot)
        #endif
    }

    private static func any(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private static func openLiveTab(_ app: XCUIApplication) {
        open(any(app, "viewer-channel-tab-live"), in: app)
    }

    /// On Apple TV the tabs and a section's cards are rows, so focus goes to the row first and then along it.
    private static func open(_ element: XCUIElement, in app: XCUIApplication) {
        #if os(tvOS)
            XCTAssertTrue(element.waitForExistence(timeout: 30), app.debugDescription)
            for _ in 0..<24 where !element.hasFocus {
                let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
                guard focused.exists else {
                    XCUIRemote.shared.press(.down)
                    continue
                }
                let from = focused.frame
                let to = element.frame
                if from.maxY <= to.minY {
                    XCUIRemote.shared.press(.down)
                } else if from.minY >= to.maxY {
                    XCUIRemote.shared.press(.up)
                } else {
                    XCUIRemote.shared.press(from.midX > to.midX ? .left : .right)
                }
            }
            XCTAssertTrue(element.hasFocus, app.debugDescription)
            XCUIRemote.shared.press(.select)
        #else
            ViewerNavigationFrames.open(element, in: app)
        #endif
    }

    private static func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<14 {
            if element.waitForExistence(timeout: 2), element.isHittable, isWhole(element, in: app) { return }
            #if os(tvOS)
                XCUIRemote.shared.press(.down)
            #elseif os(macOS)
                app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.65))
                    .scroll(byDeltaX: 0, deltaY: -260)
            #else
                app.swipeUp(velocity: .slow)
            #endif
        }
        XCTAssertTrue(element.exists, app.debugDescription)
    }

    /// Clear of the bottom of the screen: a card whose top edge shows is hittable already.
    private static func isWhole(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        #if os(tvOS)
            let gap: CGFloat = 0
        #else
            let gap: CGFloat = 60
        #endif
        return element.frame.maxY <= app.windows.firstMatch.frame.maxY - gap
    }
}
