import XCTest

/// The Dashboard's waiting comments on the Mac, on fixtures: a long one opens in place, a changed one is whole. Its
/// windows are kept in the result bundle as review frames.
final class StudioHeldCommentsMacTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    func testALongTextCanBeReadToItsEnd() {
        for language in ["en", "ar"] {
            let isArabic = language == "ar"
            let app = StoreScreenshot.launch(
                language, "dark",
                extra: [
                    "-AUNFixtureSignedIn", "YES", "-AUNWindowHeight", "900", "-AUNFixtureEditedComment", "YES",
                    "-AUNFixtureLongComment", "YES",
                ])
            func element(_ id: String) -> XCUIElement {
                app.descendants(matching: .any).matching(identifier: id).firstMatch
            }
            let long = element("held-text-fixture-held-long")
            XCTAssertTrue(long.waitForExistence(timeout: 30), app.debugDescription)
            show(element("held-actions-fixture-held-edit"), in: app)
            let more = element("held-text-fixture-held-long-more")
            XCTAssertTrue(more.waitForExistence(timeout: 10), app.debugDescription)
            let short = long.frame.height
            let shortComment = element("held-text-fixture-held-1").frame.height
            XCTAssertGreaterThan(short, shortComment * 1.4, "three lines, where the short comment has one or two")
            XCTAssertFalse(element("held-text-fixture-held-1-more").exists)
            XCTAssertFalse(element("held-text-fixture-held-edit-more").exists, "a changed text is whole from the start")
            keep(app, "held-long-\(language)-dark")
            more.click()
            expectation(for: NSPredicate { _, _ in long.frame.height > short + 10 }, evaluatedWith: nil)
            waitForExpectations(timeout: 10)
            keep(app, "held-long-open-\(language)-dark")
            more.click()

            element("held-actions-fixture-held-edit").click()
            let approve = app.menuItems.matching(NSPredicate(format: "title == %@", isArabic ? "موافقة" : "Approve"))
                .firstMatch
            XCTAssertTrue(approve.waitForExistence(timeout: 10), app.debugDescription)
            approve.click()
            let newer = app.descendants(matching: .any).matching(
                NSPredicate(
                    format: "identifier == %@ AND (label CONTAINS %@ OR value CONTAINS %@)", "held-text-fixture-held-edit",
                    isArabic ? "أسفل المرئي" : "under the video", isArabic ? "أسفل المرئي" : "under the video")
            ).firstMatch
            XCTAssertTrue(newer.waitForExistence(timeout: 10), app.debugDescription)
            XCTAssertFalse(element("held-text-fixture-held-edit-more").exists)
            show(element("held-actions-fixture-held-edit"), in: app)
            keep(app, "held-long-changed-\(language)-dark")
            app.terminate()
        }
    }

    /// Scrolls the page until the element is in the window's upper half, so what it belongs to shows below it.
    @MainActor
    private func show(_ element: XCUIElement, in app: XCUIApplication) {
        let window = app.windows.firstMatch
        let page = window.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        for _ in 0..<12 where element.frame.minY > window.frame.midY { page.scroll(byDeltaX: 0, deltaY: -160) }
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = "frame_mac_\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
