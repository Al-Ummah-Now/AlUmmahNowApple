import XCTest

/// A tap on a Studio notification opens what it is about, on fixtures: the one that starts the app, and one tapped while
/// every window is closed.
final class StudioNotificationMacTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    func testANotificationOpensItsScreen() {
        let live = "/studio/fixture-channel/content/live/fixture-live-adhkar"
        for (language, argument, action, screen) in [
            ("en", "-AUNOpenNotification", "/studio/video/fixture-content-2/edit", "edit-title"),
            ("ar", "-AUNOpenNotification", live, "live-recording"),
            ("ar", "-AUNOpenNotification", "/settings/channel/fixture-channel/team", "team-member-fixture-creator"),
            ("en", "-AUNOpenNotificationOnceClosed", live, "live-recording"),
            ("ar", "-AUNOpenNotificationOnceClosed", "/studio/video/fixture-content-2/edit", "edit-title"),
        ] {
            let app = StoreScreenshot.launch(
                language, "dark", extra: ["-AUNFixtureSignedIn", "YES", "-AUNWindowHeight", "900", argument, action])
            if argument.hasSuffix("OnceClosed") {
                XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), app.debugDescription)
                app.typeKey("w", modifierFlags: .command)
            }
            XCTAssertTrue(
                app.descendants(matching: .any).matching(identifier: screen).firstMatch.waitForExistence(timeout: 30),
                "\(argument) \(action): \(app.debugDescription)")
            app.terminate()
        }
    }
}
