import XCTest

/// Review pictures of every page after sign-in in the app of one brand, whose window is a queue and the open item, on
/// iPhone, iPad and Mac. They run with `AUN_FRAME_THEMES`.
final class AdminQueueFrames: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] == nil, "Frames only.")
        continueAfterFailure = false
    }

    @MainActor func testDarkEnglish() { shoot("en", "dark") }
    @MainActor func testDarkArabic() { shoot("ar", "dark") }
    @MainActor func testLightEnglish() { shoot("en", "light") }
    @MainActor func testLightArabic() { shoot("ar", "light") }

    @MainActor
    private func shoot(_ language: String, _ theme: String) {
        func keep(_ app: XCUIApplication, _ index: Int, _ name: String) {
            StoreScreenshot.capture(
                app, self, .init(language: language, theme: theme, index: index, name: name), checksEdges: false)
        }
        func launch(_ extra: [String] = []) -> XCUIApplication {
            let app = StoreScreenshot.launch(
                language, theme,
                extra: [
                    "-AUNFixtureSignedIn", "YES", "-AUNFixtureRole", "reviewer", "-AUNFixtureCapturable", "YES",
                    "-AUNFixtureUndoSeconds", "60",
                ] + extra)
            _ = part(app, "queue-tabs")
            return app
        }

        var app = launch()
        _ = part(app, "queue-row-fx-risk")
        #if os(macOS)
            XCTAssertLessThan(app.windows.firstMatch.frame.height, 800, "the window opens at its own height")
            // Away from the header: a button under the pointer shows its tooltip.
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).hover()
            sleep(1)
        #endif
        keep(app, 1, "queue")
        press(app, "account-menu")
        #if os(iOS)
            _ = part(app, "sign-out")
            keep(app, 2, "account")
            press(app, "sign-out")
            _ = part(app, "confirm-cancel")
            keep(app, 3, "sign-out")
            press(app, "confirm-cancel")
        #else
            app.typeKey(.escape, modifierFlags: [])
        #endif
        press(app, "queue-row-fx-risk")
        _ = part(app, "approve")
        keep(app, 4, "review")
        scrollDown(app)
        keep(app, 5, "review-lower")
        for _ in 0..<4 { scrollDown(app) }
        keep(app, 6, "review-end")
        press(app, "reject")
        _ = part(app, "sheet-send")
        keep(app, 7, "reject")
        app.terminate()

        app = launch()
        press(app, "queue-more-lists")
        #if os(macOS)
            // An open Mac menu may be missing from the accessibility tree; the arrow keys reach its first list.
            usleep(500_000)
            app.typeKey(.downArrow, modifierFlags: [])
            app.typeKey(.return, modifierFlags: [])
        #else
            press(app, "queue-list-shadow")
        #endif
        _ = part(app, "queue-row-fx-recorded")
        keep(app, 8, "recorded")
        app.terminate()

        app = launch(["-AUNFixtureOffline", "YES"])
        _ = part(app, "offline")
        keep(app, 9, "offline")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10), app.debugDescription)
        #if os(macOS)
            search.click()
        #else
            search.tap()
        #endif
        search.typeText("zzz")
        _ = part(app, "queue-empty")
        keep(app, 10, "no-matches")
        app.terminate()
    }

    @MainActor @discardableResult
    private func part(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let part = app.descendants(matching: .any).matching(identifier: id).firstMatch
        XCTAssertTrue(part.waitForExistence(timeout: 30), "\(id)\n\(app.debugDescription)")
        return part
    }

    @MainActor
    private func press(_ app: XCUIApplication, _ id: String) {
        #if os(macOS)
            part(app, id).click()
        #else
            part(app, id).tap()
        #endif
    }

    @MainActor
    private func scrollDown(_ app: XCUIApplication) {
        // Over the open item: beside the queue, which is at the right in Arabic.
        let side = part(app, "approve").frame.midX > app.windows.firstMatch.frame.midX ? 0.7 : 0.3
        #if os(macOS)
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.6)).scroll(byDeltaX: 0, deltaY: -480)
        #else
            let from = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.7))
            from.press(
                forDuration: 0.05,
                thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.25)))
        #endif
    }
}
