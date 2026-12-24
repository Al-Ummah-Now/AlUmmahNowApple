import XCTest

/// The Dashboard's tiles open the videos they count, and a failed video says why with what to do next, on fixtures.
/// The review frames run with `AUN_FRAME_THEMES` (for example `dark`) in both languages.
final class DashboardTilesUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private static let retry = "fixture-failed-seerah"

    @MainActor
    private func launch(_ language: String, theme: String = "dark", failed: Bool = true, extra: [String] = []) -> XCUIApplication
    {
        let app = XCUIApplication()
        app.launchArguments =
            [
                "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", language, "-AUNTheme", theme,
                "-ApplePersistenceIgnoreState", "YES", "-AUNFixtureFailedUploads", failed ? "YES" : "NO",
            ] + extra
        app.launch()
        app.openStudioTab(named: language == "ar" ? "لوحة التحكم" : "Dashboard")
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func tile(_ app: XCUIApplication, _ status: String) -> XCUIElement {
        let tile = app.buttons["dashboard-count-\(status)"].firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 30), "the \(status) tile is a button")
        return tile
    }

    @MainActor
    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "frame_\(UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")_\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testATileOpensItsStatusAndAFailedVideoCanBeProcessedAgain() {
        let app = launch("en")
        let failed = tile(app, "failed")
        XCTAssertEqual(failed.label, "Failed")
        XCTAssertEqual(failed.value as? String, "3")
        XCTAssertGreaterThanOrEqual(failed.frame.height, 44)
        failed.tap()
        XCTAssertTrue(element(app, "content-card-\(Self.retry)").waitForExistence(timeout: 20))
        XCTAssertFalse(element(app, "content-card-fixture-content-1").exists, "only failed videos")
        XCTAssertEqual(element(app, "failure-reason-\(Self.retry)").label, "Processing took too long and stopped.")
        app.buttons["retry-\(Self.retry)"].firstMatch.tap()
        XCTAssertTrue(element(app, "content-card-\(Self.retry)").waitForNonExistence(timeout: 20), "it is processing again")
    }

    @MainActor
    func testATileAtZeroOpensItsEmptyListInArabic() {
        let app = launch("ar", failed: false)
        let failed = tile(app, "failed")
        XCTAssertEqual(failed.label, "فشلت")
        XCTAssertEqual(failed.value as? String, "٠")
        failed.tap()
        XCTAssertTrue(app.staticTexts["لا توجد عمليات رفع فاشلة."].firstMatch.waitForExistence(timeout: 20))
        app.openStudioTab(named: "لوحة التحكم")
        tile(app, "drafts").tap()
        XCTAssertTrue(element(app, "content-card-fixture-content-9").waitForExistence(timeout: 20))
    }

    @MainActor
    func testFrames() throws {
        let themes = (ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] ?? "").split(separator: ",").map(String.init)
        try XCTSkipIf(themes.isEmpty, "review frames run from scripts/ci.sh frames")
        for theme in themes {
            for language in ["en", "ar"] {
                var app = launch(language, theme: theme)
                _ = tile(app, "failed")
                XCTAssertTrue(app.buttons["dashboard-recent-all"].firstMatch.waitForExistence(timeout: 20))
                keep("dashboard-\(language)-\(theme)")
                tile(app, "failed").tap()
                XCTAssertTrue(app.buttons["retry-\(Self.retry)"].firstMatch.waitForExistence(timeout: 20))
                keep("failed-list-\(language)-\(theme)")
                app.terminate()

                app = launch(language, theme: theme, failed: false)
                tile(app, "failed").tap()
                let empty = language == "ar" ? "لا توجد عمليات رفع فاشلة." : "No failed uploads."
                XCTAssertTrue(app.staticTexts[empty].firstMatch.waitForExistence(timeout: 20))
                keep("failed-empty-\(language)-\(theme)")
                app.terminate()

                app = launch(
                    language, theme: theme,
                    extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
                _ = tile(app, "failed")
                keep("dashboard-large-text-\(language)-\(theme)")
                app.terminate()
            }
        }
    }
}
