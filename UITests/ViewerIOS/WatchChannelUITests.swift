import XCTest

/// The watch page's channel row (the web's): the channel's logo and Arabic name on an Arabic page, its subscriber count
/// and Subscribe, and the name opening the channel's page. Owner report 2026-12-18: no logo, an English channel name
/// under an Arabic title, and no way to the channel.
final class WatchChannelUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testArabicWatchPageNamesTheChannelInArabicAndOpensIt() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNOpenVideo", FixtureIDs.firstVideo, "-AUNLanguage", "ar", "-AUNTheme", "dark",
        ]
        app.launch()
        let link = app.buttons["watch-channel-link"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertEqual(link.label, "الأمة الآن")
        XCTAssertFalse(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Al Ummah Now")).firstMatch.exists,
            "no English channel name on the Arabic page")
        XCTAssertTrue(app.staticTexts["watch-channel-subscribers"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["اشتراك"].firstMatch.waitForExistence(timeout: 10))
        link.tap()
        XCTAssertTrue(
            app.buttons["viewer-channel-tab-home"].firstMatch.waitForExistence(timeout: 20), app.debugDescription)
    }
}
