import XCTest

/// The phone's bar, and iPad's menu, as a viewer uses them.
final class ViewerBarTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    @MainActor private func launch(_ language: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            ["-AUNUseFixtures", "YES", "-AUNFixturePlayable", "YES", "-AUNLanguage", language] + extra
        app.launch()
        return app
    }

    @MainActor private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @MainActor func testFiveButtonsForAGuestAndForAnAccount() throws {
        try XCTSkipUnless(isPhone, "iPad has the menu")
        for (language, names) in [
            ("en", ["Home", "Shorts", "Subscriptions", "You", "More"]),
            ("ar", ["الرئيسية", "المقاطع القصيرة", "الاشتراكات", "أنت", "المزيد"]),
        ] {
            for account in ["NO", "YES"] {
                let app = launch(language, ["-AUNFixtureSignedIn", account])
                let bar = app.tabBars.firstMatch
                XCTAssertTrue(bar.waitForExistence(timeout: 30))
                let places = names.map { bar.buttons[$0].frame.midX }
                XCTAssertEqual(places, language == "en" ? places.sorted() : places.sorted(by: >), "\(names)")
                XCTAssertEqual(Set(places).count, 5)
                for (name, page) in zip(names[2...3], ["subscriptions", "you"]) {
                    bar.buttons[name].tap()
                    // A guest signs in on the page itself: nothing opens over it.
                    if account == "NO" {
                        XCTAssertTrue(element(app, "page-sign-in").waitForExistence(timeout: 10), page)
                        XCTAssertTrue(bar.buttons[name].isSelected)
                    } else {
                        XCTAssertTrue(
                            app.navigationBars[page == "you" ? names[3] : names[2]].waitForExistence(timeout: 10)
                                || element(app, "library").exists, page)
                        XCTAssertFalse(element(app, "page-sign-in").exists)
                    }
                    XCTAssertTrue(element(app, "search-button").exists, page)
                }
                app.terminate()
            }
        }
    }

    @MainActor func testExploreIsFirstInMoreAndHomeAndSearchLinkToIt() throws {
        try XCTSkipUnless(isPhone, "iPad has the menu")
        let app = launch("en")
        app.tabBars.buttons["More"].tap()
        let explore = element(app, "more-explore")
        XCTAssertTrue(explore.waitForExistence(timeout: 15))
        XCTAssertFalse(app.collectionViews.buttons["Shorts"].exists, "Shorts is in the bar")
        for row in app.collectionViews.firstMatch.buttons.allElementsBoundByIndex where row.exists {
            XCTAssertGreaterThanOrEqual(row.frame.minY, explore.frame.minY)
        }
        explore.tap()
        XCTAssertTrue(app.navigationBars["Explore"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.tabBars.buttons["More"].isSelected)
        app.tabBars.buttons["Home"].tap()
        element(app, "search-button").tap()
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.searchFields.firstMatch.isHittable)
        element(app, "search-explore").tap()
        XCTAssertTrue(app.navigationBars["Explore"].waitForExistence(timeout: 15))
    }

    @MainActor func testAnAppOpenedOnExploreShowsIt() {
        let app = launch("en", ["-AUNReviewDestination", "explore"])
        XCTAssertTrue(app.navigationBars["Explore"].waitForExistence(timeout: 30))
        if isPhone { XCTAssertTrue(app.tabBars.buttons["More"].isSelected) }
    }

    /// Shorts opens the player at the newest without Back, and pressing it again goes back to the newest.
    @MainActor func testShortsOpensThePlayerAtTheNewest() {
        let app = launch("en")
        let shorts = isPhone ? app.tabBars.buttons["Shorts"] : element(app, "section-shorts")
        if !isPhone, !shorts.waitForExistence(timeout: 5) { app.navigationBars.buttons.firstMatch.tap() }
        XCTAssertTrue(shorts.waitForExistence(timeout: 15))
        shorts.tap()
        XCTAssertTrue(element(app, "viewer-short-player").waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Ramadan reminders"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.navigationBars.buttons["Back"].exists)
        let player = element(app, "viewer-short-player")
        player.swipeUp()
        XCTAssertTrue(app.staticTexts["Ramadan reminders"].firstMatch.waitForNonExistence(timeout: 10))
        shorts.tap()
        XCTAssertTrue(app.staticTexts["Ramadan reminders"].firstMatch.waitForExistence(timeout: 10))
    }
}
