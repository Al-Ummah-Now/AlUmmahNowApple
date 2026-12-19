import XCTest

/// App Store screenshots for Studio on iPhone and iPad (scripts/screenshots.sh); skipped in normal test runs.
final class StoreScreenshots: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(StoreScreenshot.enabled, "store screenshots run from scripts/screenshots.sh")
        continueAfterFailure = false
    }

    /// Tab titles (AUNDesign en/ar `studio.*.title`).
    private let tabs: [String: [(key: String, label: String)]] = [
        "en": [("content", "Content"), ("upload", "Upload"), ("analytics", "Analytics")],
        "ar": [("content", "المحتوى"), ("upload", "رفع"), ("analytics", "التحليلات")],
    ]

    /// The Dashboard tab's title (`studio.home.title`).
    private let dashboard = ["en": "Dashboard", "ar": "لوحة التحكم"]

    @MainActor
    private func open(_ app: XCUIApplication, tab: String) {
        // iPhone has a bottom tab bar; iPad opens on the sidebar, whose rows are cells (or buttons on some releases).
        let candidates = [
            app.tabBars.buttons[tab], app.buttons[tab].firstMatch, app.cells[tab].firstMatch,
            app.cells.containing(.staticText, identifier: tab).firstMatch,
        ]
        // Uptime, not the wall clock: CI holds the clock at 09:41 for the status bar (scripts/screenshots.sh).
        let deadline = ProcessInfo.processInfo.systemUptime + 15
        while ProcessInfo.processInfo.systemUptime < deadline {
            if let hit = candidates.first(where: { $0.exists && $0.isHittable }) {
                hit.tap()
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTFail("no tab named \(tab)")
    }

    /// Where each frame scrolls (`-AUNScrollTo`), so it ends on whole content (UITests/Shared/FrameEdges.swift): the
    /// last line clears the iPhone tab bar or the iPad screen bottom with a gap, and no row is cut. `nil` is the top of
    /// the page. The table's rows are 36 points apart, so the lower frame lands a few points past the chart's edge.
    private struct Scroll {
        let dashboard: String?
        let content: String?
        let analytics: String?
        let lower: String
        /// The playlist's Choose videos frame (ShareSteps).
        let playlist: String?
    }

    private var scroll: Scroll {
        UIDevice.current.userInterfaceIdiom == .pad
            // iPad: the dashboard and analytics fit. The lower frame sits 36 points lower than where its card met the
            // header's gold line: the "All time" line shows under the gold line with the card under it, and the last
            // row's line box ends 8 points above the screen bottom (its glyphs 13), the next row just below it. Between
            // the two, either the "All time" line straddled the header or a row straddled the screen bottom.
            ? Scroll(dashboard: nil, content: nil, analytics: nil, lower: "analytics-table+-21", playlist: nil)
            // iPhone: at the top, a comment straddled the tab bar whatever the offset, so the dashboard starts at its
            // sections and ends between the comments and the drafts. 12 points in: English wraps the second comment to
            // two lines, whose last ended at 874 against the bar at 873; it now ends at 862, and Arabic's "Drafts and
            // scheduled" starts at 881, under the bar. Analytics starts under the range chips (56
            // points down): with the chips whole, the chart's dates met the tab bar's hairline, and they now end 42
            // points above it, with "Show as a table" just clear of the bar. The lower frame moves 12, so Nov 5 clears.
            // Content lands on its third card: from the top, the sixth card's date line met the tab bar in both
            // languages (the status chips take two rows), and no offset clears both ends. From the third card the
            // seventh ends 96 points above the bar, the first two wholly above the list. Choose videos lands on
            // "Your videos" 4 points in: the Suggested row above ends at the header, the ninth row ends 4 points
            // above the Add bar (862) and the tenth starts under it.
            : Scroll(
                dashboard: "dashboard-sections+12", content: "fixture-content-3", analytics: "analytics-range+56",
                lower: "analytics-table+12", playlist: "playlist-videos+4")
    }

    @MainActor
    private func launch(_ language: String, _ theme: String, scrollTo: String?, extra: [String] = []) -> XCUIApplication {
        let target = scrollTo.map { ["-AUNScrollTo", $0] } ?? []
        let app = StoreScreenshot.launch(language, theme, extra: ["-AUNFixtureSignedIn", "YES"] + target + extra)
        XCTAssertTrue(
            app.descendants(matching: .any).matching(identifier: "account-button").firstMatch.waitForExistence(timeout: 30))
        return app
    }

    @MainActor
    func testNotificationScreenshots() throws {
        try XCTSkipUnless(StoreScreenshot.reviewShots)
        for language in StoreScreenshot.languages {
            for theme in StoreScreenshot.themes {
                let inbox = launch(language, theme, scrollTo: scroll.dashboard)
                open(inbox, tab: (tabs[language] ?? tabs["en"]!)[0].label)
                open(inbox, tab: dashboard[language] ?? "Dashboard")
                let bell = inbox.buttons["notifications-bell"].firstMatch
                let count = language == "ar" ? "٢" : "2"
                XCTAssertTrue(bell.waitForExistence(timeout: 15))
                expectation(for: NSPredicate(format: "value == %@", count), evaluatedWith: bell)
                waitForExpectations(timeout: 10)
                StoreScreenshot.capture(inbox, self, .init(language: language, theme: theme, index: 20, name: "bell"))
                bell.tap()
                XCTAssertTrue(inbox.buttons["notifications-mark-all-read"].firstMatch.waitForExistence(timeout: 10))
                StoreScreenshot.capture(inbox, self, .init(language: language, theme: theme, index: 21, name: "inbox"))
                inbox.buttons["notifications-done"].firstMatch.tap()
                // Opening the inbox marks what it showed seen, so the badge clears, as on the web.
                XCTAssertTrue(bell.waitForExistence(timeout: 10))
                expectation(for: NSPredicate(format: "value == ''"), evaluatedWith: bell)
                waitForExpectations(timeout: 10)
                inbox.terminate()

                let empty = launch(language, theme, scrollTo: scroll.dashboard, extra: ["-AUNFixtureNoNotifications", "YES"])
                open(empty, tab: (tabs[language] ?? tabs["en"]!)[0].label)
                open(empty, tab: dashboard[language] ?? "Dashboard")
                let quietBell = empty.buttons["notifications-bell"].firstMatch
                XCTAssertTrue(quietBell.waitForExistence(timeout: 15))
                XCTAssertFalse(empty.descendants(matching: .any)["notifications-badge"].exists)
                quietBell.tap()
                XCTAssertTrue(empty.buttons["notifications-done"].firstMatch.waitForExistence(timeout: 10))
                XCTAssertFalse(empty.buttons["notifications-mark-all-read"].exists)
                StoreScreenshot.capture(empty, self, .init(language: language, theme: theme, index: 22, name: "inbox-empty"))
                empty.terminate()
            }
        }
    }

    @MainActor
    func testStoreScreenshots() {
        let scroll = scroll
        for language in StoreScreenshot.languages {
            let tabs = tabs[language] ?? tabs["en"]!
            for theme in StoreScreenshot.themes {
                let app = launch(language, theme, scrollTo: scroll.dashboard)
                // iPad opens with the sidebar over the page. Choosing another tab closes it, as a person would, and the
                // top tab bar brings Dashboard back, so the frame shows the whole dashboard. iPhone just switches tabs.
                open(app, tab: tabs[0].label)
                open(app, tab: dashboard[language] ?? "Dashboard")
                StoreScreenshot.capture(app, self, .init(language: language, theme: theme, index: 1, name: "dashboard"))
                for (offset, tab) in tabs.enumerated()
                where (scroll.analytics == nil || tab.key != "analytics") && (scroll.content == nil || tab.key != "content") {
                    open(app, tab: tab.label)
                    StoreScreenshot.capture(app, self, .init(language: language, theme: theme, index: offset + 2, name: tab.key))
                }
                app.terminate()
                if let target = scroll.content {
                    let content = launch(language, theme, scrollTo: target)
                    open(content, tab: tabs[0].label)
                    StoreScreenshot.capture(content, self, .init(language: language, theme: theme, index: 2, name: "content"))
                    content.terminate()
                }
                if let target = scroll.analytics {
                    let analytics = launch(language, theme, scrollTo: target)
                    open(analytics, tab: tabs[2].label)
                    StoreScreenshot.capture(analytics, self, .init(language: language, theme: theme, index: 4, name: "analytics"))
                    analytics.terminate()
                }
                if StoreScreenshot.reviewShots {
                    // Analytics scrolled to the daily chart with its table open (`-AUNScrollTo analytics-table`).
                    let lower = launch(language, theme, scrollTo: scroll.lower)
                    open(lower, tab: tabs[2].label)
                    StoreScreenshot.capture(
                        lower, self, .init(language: language, theme: theme, index: 5, name: "analytics-lower"))
                    lower.terminate()
                    ShareSteps.captureFrames(self, language: language, theme: theme, first: 6, playlistScroll: scroll.playlist)
                }
            }
        }
    }
}
