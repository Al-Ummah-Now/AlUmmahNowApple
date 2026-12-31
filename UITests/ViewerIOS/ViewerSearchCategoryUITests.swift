import XCTest

/// The search filter's Category row is there only while the server offers categories.
@MainActor
final class ViewerSearchCategoryUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testCategoryRowNeedsCategories() {
        for (language, query, filters, category, sort) in [
            ("en", "Kahf", "Filters", "Category", "Sort by"), ("ar", "الكهف", "المرشحات", "التصنيف", "الترتيب"),
        ] {
            for off in [false, true] {
                let app = XCUIApplication()
                app.launchArguments = [
                    "-AUNUseFixtures", "YES", "-AUNLanguage", language, "-AUNTheme", "dark", "-AUNReviewDestination", "search",
                    "-AUNReviewQuery", query, "-AUNFixtureCategoriesOff", off ? "YES" : "NO",
                ]
                app.launch()
                let open = app.buttons[filters].firstMatch
                XCTAssertTrue(open.waitForExistence(timeout: 30), app.debugDescription)
                open.tap()
                func row(_ title: String) -> XCUIElement {
                    app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
                }
                XCTAssertTrue(row(sort).waitForExistence(timeout: 15), app.debugDescription)
                // With categories the row comes once they are read; without, it never does.
                XCTAssertEqual(row(category).waitForExistence(timeout: off ? 3 : 15), !off, app.debugDescription)
                let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                shot.name = "viewer-search-categories-\(off ? "off" : "on")-\(language)"
                shot.lifetime = .keepAlways
                add(shot)
                app.terminate()
            }
        }
    }
}
