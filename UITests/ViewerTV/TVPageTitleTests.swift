import XCTest

/// A page's title scrolls with the page: it never stays over what scrolled, and Up brings it back.
final class TVPageTitleTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    func testEnglishChannelNameScrollsAway() { checkChannel("en", name: "Al Ummah Now") }

    @MainActor
    func testArabicChannelNameScrollsAway() { checkChannel("ar", name: "الأمة الآن") }

    @MainActor
    func testEnglishPagesStartWithTheirTitle() { checkPages("en") }

    @MainActor
    func testArabicPagesStartWithTheirTitle() { checkPages("ar") }

    /// The channel's page is taller than the screen. Its name stands under the banner, so nothing else repeats it.
    @MainActor
    private func checkChannel(_ language: String, name: String) {
        let app = open("channel", language)
        let names = app.staticTexts.matching(NSPredicate(format: "label == %@", name))
        let home = app.descendants(matching: .any)["viewer-channel-tab-home"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 30), app.debugDescription)
        // The remote starts on the first button of the page, with the whole header on screen.
        TVPage.press(.up, times: 6)
        XCTAssertEqual(names.count, 1, "the name is shown twice: \(app.debugDescription)")
        let top = names.firstMatch.frame
        XCTAssertGreaterThanOrEqual(top.minY, 0)

        TVPage.press(.down, times: 4)
        let after = names.allElementsBoundByIndex.map(\.frame)
        XCTAssertFalse(after.contains { abs($0.minY - top.minY) < 60 }, "the name stayed at \(top): \(after)")

        TVPage.press(.up, times: 8)
        XCTAssertEqual(names.firstMatch.frame.minY, top.minY, accuracy: 4)
    }

    @MainActor
    private func checkPages(_ language: String) {
        let long = ["topic", "calendar", "subscriptions", "manage-playlists", "duplicates", "post"]
        for name in long + ["short-comments", "help", "filters"] {
            let app = open(name, language)
            let title = app.staticTexts["tv-page-title"]
            XCTAssertTrue(title.waitForExistence(timeout: 20), "\(name): \(app.debugDescription)")
            let top = title.frame
            XCTAssertGreaterThanOrEqual(top.minY, 0, name)
            let downs = max(6, TVPage.all(language).first { $0.name == name }!.downs)
            TVPage.press(.down, times: downs)
            // These are longer than the screen, so by now they scrolled.
            if long.contains(name), title.exists {
                XCTAssertLessThan(title.frame.minY, top.minY - 60, "\(name): the title stayed")
            }
            TVPage.press(.up, times: downs + 4)
            XCTAssertTrue(title.waitForExistence(timeout: 10), "\(name): Up did not bring the title back")
            XCTAssertEqual(title.frame.minY, top.minY, accuracy: 4, name)
            app.terminate()
        }
    }

    @MainActor
    private func open(_ name: String, _ language: String) -> XCUIApplication {
        let page = TVPage.all(language).first { $0.name == name }!
        let app = StoreScreenshot.launch(language, "dark", extra: page.arguments + TVPage.longPages)
        XCTAssertTrue(page.open(app, language: language), "\(name) was not reached: \(app.debugDescription)")
        return app
    }
}
