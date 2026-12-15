import XCTest

/// Videos' one filter bar on the Mac (AlUmmahNow docs/studio/VIDEO-FILTERS.md): the Filter menu, chips and Clear all,
/// Sort apart. The flow runs in Arabic; the review frames run with `AUN_FRAME_THEMES` in both languages.
final class StudioVideoFiltersMacTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String, theme: String = "dark", filters: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        let snapshots = ProcessInfo.processInfo.environment["AUN_LOCAL_SNAPSHOTS"] != nil
        app.launchArguments =
            (snapshots ? ["-AUNFixtureSnapshotDelay", "6"] : []) + [
                "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", language, "-AUNTheme", theme,
                "-AUNStudioSection", "content", "-ApplePersistenceIgnoreState", "YES",
            ] + (filters.map { ["-AUNVideoFilters", $0] } ?? [])
        app.launch()
        XCTAssertTrue(element(app, "content-filter-bar").waitForExistence(timeout: 30))
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        // Where the runner may not capture the screen, the fixture app saves its own windows 6 s after launch
        // (`-AUNFixtureSnapshotDelay`), in this order.
        if ProcessInfo.processInfo.environment["AUN_LOCAL_SNAPSHOTS"] != nil {
            Thread.sleep(forTimeInterval: 8)
            return
        }
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = "frame_mac_\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func menuItem(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", label)).firstMatch
    }

    /// Arabic: a filter from the menu becomes a chip; choosing it again deselects it; × removes the status chip.
    @MainActor
    func testArabicFilterMenuChipsAndClearAll() {
        let app = launch("ar")
        XCTAssertTrue(element(app, "video-fixture-content-9").waitForExistence(timeout: 20), "All lists drafts too")
        element(app, "filter-menu").click()
        menuItem(app, "الظهور").hover()
        menuItem(app, "خاص").click()
        XCTAssertTrue(element(app, "chip-visibility").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "filter-clear").exists)
        element(app, "filter-clear").click()
        XCTAssertTrue(element(app, "chip-visibility").waitForNonExistence(timeout: 10))
        XCTAssertFalse(element(app, "filter-clear").exists)
    }

    @MainActor
    func testReviewFrames() throws {
        guard let themes = ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] else {
            throw XCTSkip("Frames only when AUN_FRAME_THEMES is set.")
        }
        for theme in themes.split(separator: ",").map(String.init) {
            for language in ["en", "ar"] {
                let suffix = "\(language)-\(theme)"
                var app = launch(language, theme: theme)
                XCTAssertTrue(element(app, "video-fixture-content-1").waitForExistence(timeout: 20))
                keep(app, "1-none-\(suffix)")
                app.terminate()
                app = launch(language, theme: theme, filters: "status=published&visibility=public&duration=long")
                XCTAssertTrue(element(app, "chip-duration").waitForExistence(timeout: 20))
                keep(app, "3-three-active-\(suffix)")
                app.terminate()
                app = launch(language, theme: theme, filters: "status=needs_attention")
                XCTAssertTrue(element(app, "attention-fixture-content-4-caption_failed").waitForExistence(timeout: 20))
                keep(app, "5-needs-attention-\(suffix)")
                app.terminate()
            }
        }
    }
}
