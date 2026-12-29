import XCTest

/// An uploaded video whose publish time passed while it waited: the row says so and takes a new time. The review frames
/// run with `AUN_FRAME_THEMES`.
final class StudioUploadTimeUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", language, "-AUNTheme", "dark",
            "-ApplePersistenceIgnoreState", "YES", "-AUNFixtureUploads", "timePassed",
            "-AUNStudioSection", "upload",
        ]
        app.launch()
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<12 where !(element.exists && element.isHittable) {
            app.windows.firstMatch.scroll(byDeltaX: 0, deltaY: -250)
        }
    }

    @MainActor
    private func says(_ app: XCUIApplication) -> String {
        let state = element(app, "upload-state-0")
        return state.waitForExistence(timeout: 30) ? state.value as? String ?? "" : "no row"
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 1.5)
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = "frame_mac_\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testANewTimeIsChosenAtTheRow() {
        let app = launch("en")
        XCTAssertEqual(says(app), "The publish time has passed. Choose a new one.")
        let choose = app.buttons["upload-choose-time-0"]
        reveal(choose, in: app)
        choose.click()
        let save = app.buttons["upload-new-time-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 15))
        save.click()
        XCTAssertTrue(save.waitForNonExistence(timeout: 15))
        XCTAssertTrue(says(app).hasPrefix("Uploaded. Publishes"), says(app))
        XCTAssertFalse(choose.exists)
    }

    @MainActor
    func testReviewFrames() throws {
        guard ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] != nil else {
            throw XCTSkip("Frames only when AUN_FRAME_THEMES is set.")
        }
        for language in ["en", "ar"] {
            let app = launch(language)
            let choose = app.buttons["upload-choose-time-0"]
            XCTAssertTrue(element(app, "upload-state-0").waitForExistence(timeout: 30))
            reveal(element(app, "upload-state-1"), in: app)
            keep(app, "timePassed-\(language)-dark")
            reveal(choose, in: app)
            choose.click()
            XCTAssertTrue(app.buttons["upload-new-time-save"].waitForExistence(timeout: 15))
            keep(app, "timePassed-choose-\(language)-dark")
            app.terminate()
        }
    }
}
