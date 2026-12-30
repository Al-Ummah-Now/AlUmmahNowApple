import XCTest

/// Review pictures of Studio's sidebar on the Mac and of the page for a new account's profile, in dark and light. They run
/// with `AUN_FRAME_THEMES`.
final class StudioSurfaceFrames: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] == nil, "Frames only.")
        continueAfterFailure = false
    }

    @MainActor
    func testReviewFrames() {
        for language in ["en", "ar"] {
            for theme in ["dark", "light"] {
                #if os(macOS)
                    let home = StoreScreenshot.launch(language, theme, extra: ["-AUNFixtureSignedIn", "YES"])
                    XCTAssertTrue(home.descendants(matching: .any)["dashboard-counts"].firstMatch.waitForExistence(timeout: 30))
                    StoreScreenshot.capture(
                        home, self, .init(language: language, theme: theme, index: 1, name: "sidebar"), checksEdges: false)
                    home.terminate()
                #endif
                let app = StoreScreenshot.launch(
                    language, theme, extra: ["-AUNFixtureSignedIn", "YES", "-AUNFixtureNoProfile", "YES"])
                let name = app.textFields["create-profile-display-name"].firstMatch
                XCTAssertTrue(name.waitForExistence(timeout: 30), app.debugDescription)
                name.typeText(language == "ar" ? "أمينة" : "Amina")
                StoreScreenshot.capture(
                    app, self, .init(language: language, theme: theme, index: 2, name: "create-profile"), checksEdges: false)
                app.terminate()
            }
        }
    }
}
