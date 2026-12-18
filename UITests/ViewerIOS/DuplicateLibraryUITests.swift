import XCTest

final class DuplicateLibraryUITests: XCTestCase {
    @MainActor
    func testWatchLaterAndPersonalPlaylistCleanup() {
        let app = launch()
        openMore(app)
        let library = app.buttons["viewer-manage-playlists"]
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        library.tap()
        clean(app, collection: "duplicates-watch-later")
        // The system may abbreviate the back title on a smaller viewport.
        let back = app.navigationBars["Remove duplicates"].buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        back.tap()
        clean(app, collection: "duplicates-personal")
    }

    @MainActor
    func testViewerDuplicatesAreHiddenWhenFeatureIsOff() {
        let app = launch(featuresOff: "duplicates")
        XCTAssertTrue(app.buttons["notifications-bell"].waitForExistence(timeout: 10))
        openMore(app)
        XCTAssertFalse(app.buttons["viewer-manage-playlists"].exists)
    }

    @MainActor
    private func openMore(_ app: XCUIApplication) {
        let tab = app.tabBars.buttons["More"]
        let destination = tab.exists ? tab : app.cells.containing(.staticText, identifier: "More").firstMatch
        XCTAssertTrue(destination.waitForExistence(timeout: 10))
        destination.tap()
    }

    @MainActor
    private func clean(_ app: XCUIApplication, collection: String) {
        let row = app.buttons[collection]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let remove = app.buttons["Remove duplicates"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10))
        remove.tap()
        let confirm = app.alerts.buttons["Remove duplicates"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["No repeated entries found"].waitForExistence(timeout: 10))
    }

    @MainActor
    private func launch(featuresOff: String = "") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", "en", "-AUNTheme", "dark",
            "-AUNFixtureFeaturesOff", featuresOff, "-ApplePersistenceIgnoreState", "YES",
        ]
        app.launch()
        return app
    }
}
