import XCTest

final class DuplicateLibraryUITests: XCTestCase {
    @MainActor
    func testWatchLaterAndPersonalPlaylistCleanup() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", "en", "-AUNTheme", "dark",
            "-ApplePersistenceIgnoreState", "YES",
        ]
        app.launch()
        let library = app.buttons["viewer-duplicate-library"]
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        library.tap()
        app.buttons["duplicates-watch-later"].tap()
        let remove = app.buttons["Remove duplicates"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10))
        remove.tap()
        app.alerts.buttons["Remove duplicates"].tap()
        XCTAssertTrue(app.staticTexts["No repeated entries found"].waitForExistence(timeout: 10))
        app.buttons["Close"].tap()
        library.tap()
        app.buttons["duplicates-personal"].tap()
        XCTAssertTrue(remove.waitForExistence(timeout: 10))
    }
}
