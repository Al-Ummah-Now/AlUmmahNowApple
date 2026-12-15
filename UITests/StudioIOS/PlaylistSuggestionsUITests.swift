import XCTest

/// Suggested playlists (AUN-PLAYLIST-SUGGEST) on fixtures: review, untick, create, Not now and Show again, and the
/// Suggested row of Choose videos.
final class PlaylistSuggestionsUITests: XCTestCase {
    @MainActor
    func testArabicReviewCreateAndSetAside() {
        let app = launch("ar")
        openSuggested(app, content: "المحتوى")
        let review = app.buttons["suggest.review.fiqh"]
        XCTAssertTrue(review.waitForExistence(timeout: 10))
        review.tap()
        let second = app.buttons["suggest.member.fiqh-2"]
        XCTAssertTrue(second.waitForExistence(timeout: 10))
        scrollTo(second, in: app)
        second.tap()
        let create = app.buttons["suggest.create"]
        scrollTo(create, in: app)
        XCTAssertEqual(plain(create.label), "أنشئ قائمة التشغيل: ١١")
        create.tap()
        XCTAssertTrue(app.staticTexts["suggest.created"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["suggest.review.fiqh"].exists)

        let notNow = app.buttons["suggest.notNow.ramadan"]
        scrollTo(notNow, in: app)
        notNow.tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: notNow)
        waitForExpectations(timeout: 10)
        app.buttons["المؤجَّلة"].firstMatch.tap()
        let showAgain = app.buttons["suggest.showAgain.ramadan"]
        XCTAssertTrue(showAgain.waitForExistence(timeout: 10))
        showAgain.tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: showAgain)
        waitForExpectations(timeout: 10)
    }

    @MainActor
    func testSuggestedRowInChooseVideos() {
        let app = launch("en")
        openPlaylists(app, content: "Content")
        let playlist = app.buttons["playlists.row.fixture-playlist-1"]
        XCTAssertTrue(playlist.waitForExistence(timeout: 10))
        playlist.tap()
        let next = app.buttons["suggest.member.fiqh-4"]
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Next in the series and related videos from this channel"].exists)
        next.tap()
        let add = app.buttons["playlists.add"]
        XCTAssertEqual(plain(add.label), "Add videos (1)")
        add.tap()
        XCTAssertTrue(app.staticTexts["playlists.message"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testHiddenWhenTheSwitchIsOff() {
        let app = launch("en", featuresOff: "playlistSuggestions")
        openPlaylists(app, content: "Content")
        XCTAssertTrue(app.buttons["playlists.row.fixture-playlist-1"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["playlists.suggested"].exists)
        app.buttons["playlists.row.fixture-playlist-1"].tap()
        XCTAssertTrue(app.buttons["playlists.add"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.otherElements["suggest.picker"].exists)
        XCTAssertFalse(app.buttons["suggest.member.fiqh-4"].exists)
    }

    @MainActor
    private func openPlaylists(_ app: XCUIApplication, content: String) {
        let tab = app.buttons[content].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        let entry = app.buttons["content-playlists"]
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        entry.tap()
    }

    @MainActor
    private func openSuggested(_ app: XCUIApplication, content: String) {
        openPlaylists(app, content: content)
        let banner = app.buttons["playlists.suggested"]
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
        banner.tap()
    }

    /// The label without the direction isolates around its number.
    private func plain(_ label: String) -> String {
        label.replacingOccurrences(of: "\u{2068}", with: "").replacingOccurrences(of: "\u{2069}", with: "")
    }

    @MainActor
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        var tries = 0
        while !element.isHittable && tries < 8 {
            app.scrollViews.firstMatch.swipeUp()
            tries += 1
        }
    }

    @MainActor
    private func launch(_ language: String, featuresOff: String = "") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", language,
            "-AUNTheme", "dark", "-AUNFixtureFeaturesOff", featuresOff, "-ApplePersistenceIgnoreState", "YES",
        ]
        app.launch()
        return app
    }
}
