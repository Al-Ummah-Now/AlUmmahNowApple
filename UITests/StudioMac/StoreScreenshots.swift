import XCTest

/// Mac screenshots for Studio (scripts/screenshots.sh); skipped in normal test runs.
final class StoreScreenshots: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(StoreScreenshot.enabled, "store screenshots run from scripts/screenshots.sh")
        continueAfterFailure = false
    }

    /// Each section with the window height (points) at which its frame ends below whole content: the window bottom is
    /// a crop, so it falls in the gap between two cards, never through one (UITests/Shared/FrameEdges.swift). The width
    /// stays 1100, so the layout above the edge is the same as at the default height. Every launch names its height
    /// (680 is the default): a launch without one once opened at the previous launch's height. A section with a
    /// `scrollTo` opens in its own launch with `-AUNScrollTo`, so the landing never touches another section.
    private let sections: [(name: String, height: CGFloat, scrollTo: String?)] = [
        // Between Recent uploads (to 584) and Drafts and scheduled (from 600), and above the line of the sidebar's
        // Editor row (the row from 584, its line from 590).
        ("home", 590, nil),
        // Videos opens on All: ten videos. The cards are 82 points apart, but each takes 84 with its border and
        // shadow, so no window edge falls between two of them. The frame lands on the fourth card and ends on the
        // list's last one: seven cards whole, the last card's shadow ending above the window bottom.
        ("content", 740, "fixture-content-9"),
        ("upload", 680, nil),
        // Between the daily chart (to 648) and Top videos (from 665).
        ("analytics", 656, nil),
        ("encode", 680, nil),
    ]

    /// The lower analytics frame: the daily chart scrolled to the top with its table open (`-AUNScrollTo
    /// analytics-table`), as on iPhone and iPad. The table is taller than any window, so the bottom edge falls between
    /// two of its rows (to 669 and from 681) at the default height.
    private let lowerHeight: CGFloat = 680

    @MainActor
    func launch(_ language: String, _ theme: String, height: CGFloat, extra: [String] = []) -> XCUIApplication {
        let size = ["-AUNWindowHeight", "\(Int(height))"]
        // Up to three launches until the window has that height; the frame is never taken at another.
        for _ in 0..<3 {
            let app = StoreScreenshot.launch(language, theme, extra: ["-AUNFixtureSignedIn", "YES"] + size + extra)
            XCTAssertTrue(app.descendants(matching: .any)["section-home"].waitForExistence(timeout: 30))
            if StoreScreenshot.frontWindow(app, isTall: height) { return app }
            app.terminate()
        }
        XCTFail("the window never opened \(Int(height)) points tall")
        return XCUIApplication()
    }

    @MainActor
    func testNotificationScreenshots() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                let inbox = launch(language, theme, height: language == "ar" ? 770 : 790)
                let bell = inbox.buttons["notifications-bell"].firstMatch
                let count = language == "ar" ? "٢" : "2"
                XCTAssertTrue(bell.waitForExistence(timeout: 15))
                expectation(for: NSPredicate(format: "value == %@", count), evaluatedWith: bell)
                waitForExpectations(timeout: 10)
                StoreScreenshot.capture(inbox, self, .init(language: language, theme: theme, index: 20, name: "bell"))
                bell.click()
                XCTAssertTrue(inbox.buttons["notifications-mark-all-read"].firstMatch.waitForExistence(timeout: 10))
                StoreScreenshot.capture(inbox, self, .init(language: language, theme: theme, index: 21, name: "inbox"))
                inbox.buttons["notifications-done"].firstMatch.click()
                // Opening the inbox marks what it showed seen, so the badge clears, as on the web.
                XCTAssertTrue(bell.waitForExistence(timeout: 10))
                expectation(for: NSPredicate(format: "value == ''"), evaluatedWith: bell)
                waitForExpectations(timeout: 10)
                inbox.terminate()

                let empty = launch(
                    language, theme, height: language == "ar" ? 770 : 790, extra: ["-AUNFixtureNoNotifications", "YES"])
                let quietBell = empty.buttons["notifications-bell"].firstMatch
                XCTAssertTrue(quietBell.waitForExistence(timeout: 15))
                XCTAssertFalse(empty.descendants(matching: .any)["notifications-badge"].exists)
                quietBell.click()
                XCTAssertTrue(empty.buttons["notifications-done"].firstMatch.waitForExistence(timeout: 10))
                XCTAssertFalse(empty.buttons["notifications-mark-all-read"].exists)
                StoreScreenshot.capture(empty, self, .init(language: language, theme: theme, index: 22, name: "inbox-empty"))
                empty.terminate()
            }
        }
    }

    @MainActor
    func testStoreScreenshots() {
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                // One launch per window height and landing: a window keeps the size it opened at.
                var app: XCUIApplication?
                var open: (height: CGFloat, scrollTo: String?)?
                for (index, section) in sections.enumerated() {
                    if open?.height != section.height || open?.scrollTo != section.scrollTo {
                        app?.terminate()
                        let landing = section.scrollTo.map { ["-AUNScrollTo", $0] } ?? []
                        app = launch(language, theme, height: section.height, extra: landing)
                        open = (section.height, section.scrollTo)
                    }
                    guard let app else { continue }
                    app.descendants(matching: .any)["section-\(section.name)"].click()
                    StoreScreenshot.capture(
                        app, self, .init(language: language, theme: theme, index: index + 1, name: section.name))
                }
                app?.terminate()
                if StoreScreenshot.reviewShots {
                    let lower = launch(language, theme, height: lowerHeight, extra: ["-AUNScrollTo", "analytics-table"])
                    lower.descendants(matching: .any)["section-analytics"].click()
                    StoreScreenshot.capture(
                        lower, self, .init(language: language, theme: theme, index: 6, name: "analytics-lower"))
                    lower.terminate()
                }
            }
        }
    }
}
