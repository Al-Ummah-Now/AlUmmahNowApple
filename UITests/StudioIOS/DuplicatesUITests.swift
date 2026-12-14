import XCTest

final class DuplicatesUITests: XCTestCase {
    @MainActor
    func testArabicDuplicateRemovalAndRestore() {
        let app = launch("ar")
        openContent(app, label: "المحتوى")
        let entry = app.buttons["content-duplicates"]
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        entry.tap()
        let compare = app.buttons["duplicates.compare.exact"]
        XCTAssertTrue(compare.waitForExistence(timeout: 10))
        compare.tap()
        let select = app.buttons["حدّد للإزالة"]
        XCTAssertTrue(select.waitForExistence(timeout: 10))
        if !select.isHittable { app.scrollViews.firstMatch.swipeUp() }
        select.tap()
        app.buttons["انقل إلى سلة المحذوفات"].tap()
        // The move is a job. When it finishes, the list reloads behind a spinner. A tab tap during that reload was
        // dropped on CI (the tab stayed on duplicates), so switch tabs once the remaining groups are back.
        let finished = app.staticTexts.matching(
            NSPredicate(format: "identifier == 'duplicates.job' AND label == %@", "اكتملت العملية"))
        XCTAssertTrue(finished.firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["duplicates.compare.likely"].waitForExistence(timeout: 10))
        let trash = app.buttons["سلة المحذوفات"]
        XCTAssertTrue(trash.waitForExistence(timeout: 10))
        trash.tap()
        let restore = app.buttons["استعادة"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 10))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: restore)
        waitForExpectations(timeout: 10)
        restore.tap()
        XCTAssertTrue(app.staticTexts["سلة المحذوفات فارغة"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testExactBulkUsesConfirmationAndLeavesLikelyCopies() {
        let app = launch("en")
        openContent(app, label: "Content")
        app.buttons["content-duplicates"].tap()
        let bulk = app.buttons["Remove all exact duplicates"]
        XCTAssertTrue(bulk.waitForExistence(timeout: 10))
        bulk.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10))
        app.alerts.buttons["Move to trash"].tap()
        XCTAssertTrue(app.buttons["duplicates.compare.likely"].waitForExistence(timeout: 10))
        let exact = app.buttons["duplicates.compare.exact"]
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: exact)
        waitForExpectations(timeout: 10)
    }

    @MainActor
    func testStudioPlaylistCleanup() {
        let app = launch("en")
        openContent(app, label: "Content")
        app.buttons["content-duplicates"].tap()
        let playlists = app.buttons["duplicates-open-playlists"]
        XCTAssertTrue(playlists.waitForExistence(timeout: 10))
        playlists.tap()
        app.buttons["duplicates.playlist.fixture-playlist-1"].tap()
        let remove = app.buttons["Remove duplicates"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10))
        remove.tap()
        app.alerts.buttons["Remove duplicates"].tap()
        XCTAssertTrue(app.staticTexts["No repeated entries found"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testStudioDuplicatesAreHiddenWhenFeatureIsOff() {
        let app = launch("en", featuresOff: "studioDuplicates")
        openContent(app, label: "Content")
        XCTAssertTrue(
            app.otherElements["content-status"].firstMatch.waitForExistence(timeout: 15)
                || app.buttons["status-all"].firstMatch.exists)
        XCTAssertFalse(app.buttons["content-duplicates"].exists)
    }

    @MainActor
    private func openContent(_ app: XCUIApplication, label: String) {
        let content = app.buttons[label].firstMatch
        XCTAssertTrue(content.waitForExistence(timeout: 15))
        content.tap()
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
