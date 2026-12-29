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
        ]
        app.launch()
        app.openUpload(language)
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
    }

    @MainActor
    private func says(_ app: XCUIApplication) -> String {
        let state = element(app, "upload-state-0")
        return state.waitForExistence(timeout: 30) ? state.value as? String ?? "" : "no row"
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 1.5)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "frame_\(UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")_\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testANewTimeIsChosenAtTheRow() {
        let app = launch("en")
        XCTAssertEqual(says(app), "The publish time has passed. Choose a new one.")
        let choose = app.buttons["upload-choose-time-0"]
        reveal(choose, in: app)
        choose.tap()
        let save = app.buttons["upload-new-time-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 15))
        save.tap()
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
            choose.tap()
            XCTAssertTrue(app.buttons["upload-new-time-save"].waitForExistence(timeout: 15))
            keep(app, "timePassed-choose-\(language)-dark")
            app.terminate()
        }
    }
}
