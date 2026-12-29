import XCTest

/// A tap on a Studio notification opens what it is about, on fixtures: the one that starts the app, and from the bell.
final class StudioNotificationUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String, _ extra: [String]) -> XCUIApplication {
        StoreScreenshot.launch(language, "dark", extra: ["-AUNFixtureSignedIn", "YES"] + extra)
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    func testANotificationThatStartsTheAppOpensItsScreen() {
        for (language, action, screen) in [
            ("en", "/studio/video/fixture-content-2/edit", "edit-title"),
            ("ar", "/studio/video/fixture-content-2/edit", "edit-title"),
            ("en", "/studio/fixture-channel/content/live/fixture-live-adhkar", "live-recording"),
            ("ar", "/settings/channel/fixture-channel/team", "team-member-fixture-creator"),
            ("en", "/settings/channel-invites", "invitation-accept-fixture-invitation-1"),
        ] {
            let app = launch(language, ["-AUNFixtureInvitations", "YES", "-AUNOpenNotification", action])
            XCTAssertTrue(element(app, screen).waitForExistence(timeout: 30), "\(action): \(app.debugDescription)")
            app.terminate()
        }
    }

    @MainActor
    func testTheBellsListOpensTheVideo() {
        for language in ["en", "ar"] {
            let app = launch(language, [])
            let bell = app.buttons["notifications-bell"].firstMatch
            XCTAssertTrue(bell.waitForExistence(timeout: 30), app.debugDescription)
            bell.tap()
            let row = app.buttons["notification-fixture-upload"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 20), app.debugDescription)
            row.tap()
            XCTAssertTrue(element(app, "edit-title").waitForExistence(timeout: 30), app.debugDescription)
            app.terminate()
        }
    }

    /// The list opened right after launch stays open while the rest of Studio comes in: the tabs that wait for the
    /// channels and for what the account may use.
    @MainActor
    private func assertTheListStays(late answer: String) {
        let app = launch("en", ["-AUNFixtureLate", answer])
        let bell = app.buttons["notifications-bell"].firstMatch
        XCTAssertTrue(bell.waitForExistence(timeout: 30), app.debugDescription)
        let tabs = app.tabBars.buttons.count
        bell.tap()
        let row = app.buttons["notification-fixture-upload"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "late \(answer): the list never opened")
        // Longer than the answer takes.
        XCTAssertFalse(row.waitForNonExistence(timeout: 12), "late \(answer): the list closed by itself")
        app.buttons["notifications-done"].firstMatch.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 10))
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertGreaterThan(app.tabBars.buttons.count, tabs, "late \(answer): a tab came while the list was open")
        }
        app.terminate()
    }

    @MainActor
    func testTheListStaysOpenWhileTheFeaturesComeIn() { assertTheListStays(late: "features") }

    @MainActor
    func testTheListStaysOpenWhileTheChannelsComeIn() { assertTheListStays(late: "channels") }
}
