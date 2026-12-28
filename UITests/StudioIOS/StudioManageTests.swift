import XCTest

/// Manage on fixtures: edit, search, bulk edit, delete and restore, analytics. English and Arabic.
final class StudioManageTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(
        _ language: String, theme: String = "dark", featuresOff: String = "", extra: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            [
                "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", language, "-AUNTheme", theme,
                "-AUNFixtureFeaturesOff", featuresOff, "-ApplePersistenceIgnoreState", "YES",
            ] + extra
        app.launch()
        return app
    }

    @MainActor
    private func tab(_ app: XCUIApplication, _ name: String) {
        let candidates = [
            app.tabBars.buttons[name], app.buttons[name].firstMatch, app.cells[name].firstMatch,
            app.cells.containing(.staticText, identifier: name).firstMatch,
        ]
        for _ in 0..<20 {
            if let target = candidates.first(where: { $0.exists && $0.isHittable }) {
                target.tap()
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTFail("Expected visible tab or sidebar item: \(name)")
    }

    @MainActor
    private func row(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "video-\(id)").firstMatch
    }

    @MainActor
    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// At accessibility text sizes a Content row stacks and its Edit button goes under it, so the title keeps the row's
    /// width (#107).
    @MainActor
    func testContentRowsStackAtAccessibilitySizes() {
        let app = launch("en", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        tab(app, "Content")
        // All lists newest first: the video still processing heads it.
        let first = row(app, "fixture-content-10")
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        let edit = app.buttons["edit-fixture-content-10"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(edit.frame.minY, first.frame.maxY - 1, "the action is under the row")
        keep("content-accessibility-en")
        tab(app, "Dashboard")
        XCTAssertTrue(app.descendants(matching: .any)["dashboard-counts"].firstMatch.waitForExistence(timeout: 20))
        keep("dashboard-accessibility-en")
    }

    /// The phone's filter bar is one Filters button and Select (sort is in the Filters sheet); an iPad's is the Filter
    /// menu. At the largest text size the control stays on one line.
    @MainActor
    func testContentFiltersButtonStaysOnOneLineAtTheLargestTextSize() {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        for (language, content, filters) in [("en", "Content", "Filters"), ("ar", "المحتوى", "عوامل التصفية")] {
            let app = launch(
                language, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
            tab(app, content)
            let button = app.descendants(matching: .any)[pad ? "filter-menu" : "content-filters"].firstMatch
            let select = app.buttons["content-select"]
            XCTAssertTrue(button.waitForExistence(timeout: 15))
            XCTAssertTrue(select.exists)
            if !pad { XCTAssertEqual(button.label, filters) }
            XCTAssertLessThan(button.frame.height, select.frame.height * 1.5, "\(language) Filters stays on one line")
            app.terminate()
        }
    }

    @MainActor
    func testEditOneVideo() {
        let app = launch("en")
        tab(app, "Content")
        let first = row(app, "fixture-content-1")
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        keep("content-en")
        first.tap()
        let title = app.textFields["edit-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        // Tap the end of the field, so the text goes after the title.
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        title.typeText(" (revised)")
        keep("edit-en")
        // The video's numbers stand below its tags: further down than a phone shows at once.
        let stats = app.descendants(matching: .any)["video-stats"].firstMatch
        for _ in 0..<6 {
            if stats.waitForExistence(timeout: 2) { break }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)))
        }
        XCTAssertTrue(stats.exists)
        app.buttons["edit-save"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 10))
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "patience (revised)")).firstMatch
                .waitForExistence(timeout: 10))
    }

    @MainActor
    func testSearchSuggestsTheChannelsOwnVideos() {
        let app = launch("en")
        tab(app, "Content")
        XCTAssertTrue(row(app, "fixture-content-1").waitForExistence(timeout: 20))
        let field = app.searchFields.firstMatch
        if !field.waitForExistence(timeout: 3) { app.swipeDown() }
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("khut")
        let suggestion = app.buttons["suggestion-video:fixture-content-1"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 10))
        keep("search-en")
        XCTAssertTrue(row(app, "fixture-content-1").waitForExistence(timeout: 10))
        XCTAssertFalse(row(app, "fixture-content-2").exists)
    }

    /// Bulk schedule shows only with the `bulkSchedule` feature (owner rule 2026-11-16), in English and Arabic. Themes
    /// come from `AUN_HIDE_THEMES` (default dark) so the same test can capture light screenshots.
    @MainActor
    func testBulkScheduleFollowsTheFeature() {
        let themes = (ProcessInfo.processInfo.environment["AUN_HIDE_THEMES"] ?? "dark").split(separator: ",").map(String.init)
        for theme in themes {
            for (language, content) in [("en", "Content"), ("ar", "المحتوى")] {
                for off in [false, true] {
                    let app = launch(language, theme: theme, featuresOff: off ? "bulkSchedule" : "")
                    tab(app, content)
                    XCTAssertTrue(row(app, "fixture-content-1").waitForExistence(timeout: 20))
                    app.buttons["content-select"].tap()
                    row(app, "fixture-content-1").tap()
                    row(app, "fixture-content-2").tap()
                    XCTAssertTrue(app.descendants(matching: .any)["bulk-bar"].firstMatch.waitForExistence(timeout: 10))
                    XCTAssertTrue(app.buttons["bulk-edit"].exists)
                    XCTAssertEqual(app.buttons["bulk-schedule"].exists, !off, "\(language) \(theme) off=\(off)")
                    keep("bulk-schedule-\(off ? "off" : "on")-\(language)-\(theme)")
                    app.terminate()
                }
            }
        }
    }

    @MainActor
    func testBulkEditThenDeleteAndRestore() {
        let app = launch("en")
        tab(app, "Content")
        XCTAssertTrue(row(app, "fixture-content-1").waitForExistence(timeout: 20))
        app.buttons["content-select"].tap()
        row(app, "fixture-content-1").tap()
        row(app, "fixture-content-2").tap()
        XCTAssertTrue(app.staticTexts["2 selected"].waitForExistence(timeout: 10))
        app.buttons["bulk-edit"].tap()
        let visibility = app.buttons["bulk-visibility"].firstMatch
        XCTAssertTrue(visibility.waitForExistence(timeout: 10))
        visibility.tap()
        app.buttons["Private"].firstMatch.tap()
        keep("bulk-edit-en")
        app.buttons["bulk-apply"].tap()
        XCTAssertTrue(app.staticTexts["2 updated"].waitForExistence(timeout: 10))

        // Selection ends after an action; select again.
        if !app.buttons["bulk-delete"].exists {
            app.buttons["content-select"].tap()
            if app.buttons["Done"].exists { app.buttons["Done"].tap() }
            if !app.buttons["Done"].exists { app.buttons["content-select"].tap() }
        }
        row(app, "fixture-content-2").tap()
        app.buttons["bulk-delete"].tap()
        XCTAssertTrue(app.buttons["confirm-cancel"].waitForExistence(timeout: 10))
        keep("delete-confirm-en")
        app.buttons["confirm-action"].tap()
        XCTAssertTrue(
            app.staticTexts["1 deleted. Restore from Recently deleted."].waitForExistence(timeout: 10))
        XCTAssertFalse(row(app, "fixture-content-2").waitForExistence(timeout: 2))

        app.chooseVideosStatus("deleted", label: "Recently deleted")
        let deleted = app.descendants(matching: .any).matching(identifier: "deleted-fixture-content-2").firstMatch
        XCTAssertTrue(deleted.waitForExistence(timeout: 10))
        deleted.tap()
        keep("recently-deleted-en")
        app.buttons["deleted-restore"].tap()
        let restored = app.staticTexts["1 restored"].waitForExistence(timeout: 10)
        keep("after-restore-en")
        XCTAssertTrue(restored)
        // Choosing Recently deleted again goes back to All.
        app.chooseVideosStatus("deleted", label: "Recently deleted")
        XCTAssertTrue(row(app, "fixture-content-2").waitForExistence(timeout: 10))
    }

    @MainActor
    func testArabicContentAndAnalytics() {
        let app = launch("ar")
        tab(app, "المحتوى")
        let first = row(app, "fixture-content-1")
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        XCTAssertTrue(first.label.contains("خطبة الجمعة"), first.label)
        XCTAssertGreaterThan(first.frame.maxX, app.windows.firstMatch.frame.midX)
        keep("content-ar")
        tab(app, "التحليلات")
        XCTAssertTrue(app.descendants(matching: .any)["analytics-chart"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["أبرز المرئيات"].exists)
        // The chart reads as one element with a summary, and the same numbers are offered as a table.
        let chart = app.descendants(matching: .any)["analytics-chart"].firstMatch
        XCTAssertTrue(chart.label.contains("المشاهدات"), chart.label)
        XCTAssertTrue(app.descendants(matching: .any)["analytics-table"].firstMatch.exists)
        keep("analytics-ar")
    }
}

extension XCUIApplication {
    /// Shows a Videos status through the one filter bar: the phone's Filters sheet, or the iPad's Filter menu.
    /// Choosing the shown status again goes back to the default (All).
    @MainActor
    func chooseVideosStatus(_ id: String, label: String) {
        let filters = descendants(matching: .any).matching(identifier: "content-filters").firstMatch
        if filters.waitForExistence(timeout: 5) {
            filters.tap()
            let pill = descendants(matching: .any).matching(identifier: "sheet-status-\(id)").firstMatch
            _ = pill.waitForExistence(timeout: 10)
            pill.tap()
            buttons["sheet-done"].tap()
        } else {
            descendants(matching: .any).matching(identifier: "filter-menu").firstMatch.tap()
            buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Status")).firstMatch.tap()
            buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch.tap()
        }
    }
}
