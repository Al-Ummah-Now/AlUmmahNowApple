import GameController
import XCTest

/// The identity menu on iPhone and iPad is a panel of our own (AUNDesign `FanousMenu`): it opens and closes as the
/// system's menu does.
final class IdentityMenuUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private static let rows = [
        "channel-share", "channel-permissions", "channel-invitations", "channel-leave", "identity-help",
        "identity-contact", "identity-privacy", "identity-terms", "accounts-manage",
    ]

    @MainActor
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = StoreScreenshot.launch(
            "en", "light",
            extra: [
                "-AUNFixtureSignedIn", "YES", "-AUNFixtureInvitations", "YES", "-AUNFixtureChannelRole", "admin",
            ] + extra)
        open(app)
        return app
    }

    @MainActor
    private func open(_ app: XCUIApplication) {
        ShareSteps.openIdentityMenu(app)
        XCTAssertTrue(app.buttons["accounts-manage"].waitForExistence(timeout: 10), app.debugDescription)
    }

    @MainActor
    private func assertClosed(_ app: XCUIApplication, _ reason: String) {
        XCTAssertTrue(app.buttons["accounts-manage"].waitForNonExistence(timeout: 10), reason)
        // The panel shrinks back into its button first.
        let button = app.buttons["account-button"].firstMatch
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 10), reason)
    }

    /// A panel beside its button, on iPhone too, with rows tall enough to touch; a tap outside or a choice closes it,
    /// and it opens again.
    @MainActor
    func testClosesOutsideAndAfterAChoice() {
        let app = launch()
        let window = app.windows.firstMatch.frame
        for id in Self.rows {
            let row = app.buttons[id]
            XCTAssertTrue(row.exists, id)
            XCTAssertGreaterThanOrEqual(row.frame.height.rounded(), 44, id)
            XCTAssertLessThan(row.frame.width, min(window.width, 330), "\(id): not a sheet")
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap()
        assertClosed(app, "a tap outside")

        // The confirmation opens once the menu is closed.
        open(app)
        app.buttons["channel-leave"].tap()
        XCTAssertTrue(app.buttons["confirm-cancel"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["accounts-manage"].exists)
        app.buttons["confirm-cancel"].tap()
        XCTAssertTrue(app.buttons["confirm-cancel"].waitForNonExistence(timeout: 10))

        open(app)
        app.buttons["channel-share"].tap()
        XCTAssertTrue(app.buttons["accounts-manage"].waitForNonExistence(timeout: 10))
        let share = app.descendants(matching: .any)["ActivityListView"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 15), app.debugDescription)
    }

    /// Only where the simulator has a hardware keyboard; AUNDesign's `escapeClosesAPopover` tests the handler everywhere.
    @MainActor
    func testEscapeCloses() throws {
        try XCTSkipIf(GCKeyboard.coalesced == nil, "No hardware keyboard is connected")
        let app = launch()
        app.typeKey(.escape, modifierFlags: [])
        assertClosed(app, "Escape")
    }

    /// At the largest text size the last row is reached by scrolling.
    @MainActor
    func testLargestTextScrolls() {
        let app = launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let last = app.buttons["accounts-manage"]
        XCTAssertFalse(last.isHittable)
        let list = app.scrollViews.containing(.button, identifier: "accounts-manage").firstMatch
        for _ in 0..<12 where !last.isHittable { list.swipeUp(velocity: .slow) }
        XCTAssertTrue(last.isHittable, app.debugDescription)
        last.tap()
        XCTAssertTrue(app.descendants(matching: .any)["accounts-done"].firstMatch.waitForExistence(timeout: 10))
    }
}
