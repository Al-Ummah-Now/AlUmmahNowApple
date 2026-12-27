import XCTest

/// A notification opens what it is about, from the list and from the system, on fixtures.
final class ViewerNotificationUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String, _ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            [
                "-AUNUseFixtures", "YES", "-AUNLanguage", language, "-AUNTheme", "dark", "-AUNFixtureSignedIn", "YES",
                "-AUNFixtureNotifications", "YES",
            ] + extra
        app.launch()
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @MainActor
    private func open(_ key: String, in app: XCUIApplication) {
        let bell = app.buttons["notifications-bell"].firstMatch
        XCTAssertTrue(bell.waitForExistence(timeout: 30), app.debugDescription)
        bell.tap()
        let row = app.buttons["notification-fixture-\(key)"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), app.debugDescription)
        row.tap()
    }

    @MainActor
    func testEachKindInTheListOpensItsPage() {
        for (key, page) in [
            ("newPost", "post-post-2"), ("commentReply", "post-post-1"), ("newVideo", "watch-title"),
            ("newSubscriber", "viewer-channel-tab-home"),
        ] {
            let app = launch(key == "newPost" ? "ar" : "en", [])
            open(key, in: app)
            XCTAssertTrue(element(app, page).waitForExistence(timeout: 30), "\(key): \(app.debugDescription)")
            app.terminate()
        }
    }

    @MainActor
    func testASystemNotificationOpensThePostWithItsComments() {
        let app = launch("en", ["-AUNOpenNotification", "/post/post-2"])
        XCTAssertTrue(element(app, "post-post-2").waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(element(app, "comments-count").waitForExistence(timeout: 20), app.debugDescription)
        element(app, "post-channel-post-2").tap()
        XCTAssertTrue(element(app, "viewer-channel-tab-home").waitForExistence(timeout: 30), app.debugDescription)
    }

    @MainActor
    func testAPostThatIsNotThereSaysSo() {
        for (language, title) in [("en", "Post not found"), ("ar", "لم نعثر على هذا المنشور")] {
            let app = launch(language, ["-AUNOpenPost", "not-there"])
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 30), app.debugDescription)
            app.terminate()
        }
    }
}
