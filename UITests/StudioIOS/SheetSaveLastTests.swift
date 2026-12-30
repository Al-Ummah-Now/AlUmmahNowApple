import XCTest

/// Save is the last thing on a sheet and always on the screen: nothing stands below it, and the keyboard and large text
/// leave it in reach. `SheetActionsOrderTests` checks what VoiceOver reads. The review frames run with `AUN_FRAME_THEMES`.
final class SheetSaveLastTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    @MainActor
    private func launch(_ language: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            [
                "-AUNUseFixtures", "YES", "-AUNFixtureSignedIn", "YES", "-AUNLanguage", language, "-AUNTheme", "dark",
                "-ApplePersistenceIgnoreState", "YES",
            ] + extra
        app.launch()
        return app
    }

    @MainActor
    private func row(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "video-\(id)").firstMatch
    }

    @MainActor
    private func openEdit(_ language: String, _ extra: [String] = [], video: Int = 1) -> XCUIApplication {
        let app = launch(language, extra)
        app.openStudioTab(named: language == "ar" ? "المحتوى" : "Content")
        let edit = app.buttons["edit-fixture-content-\(video)"].firstMatch
        XCTAssertTrue(app.descendants(matching: .any)["content-filter-bar"].firstMatch.waitForExistence(timeout: 20))
        // Clear of the tab bar, which takes the taps of what is under it. In small steps: large text makes tall cards.
        let end = app.windows.firstMatch.frame.maxY - 130
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        for _ in 0..<30 where !(edit.exists && edit.isHittable && edit.frame.maxY < end) {
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        }
        edit.tap()
        XCTAssertTrue(app.buttons["edit-save"].waitForExistence(timeout: 15))
        return app
    }

    @MainActor
    private func openBulk(_ language: String, _ action: String) -> XCUIApplication {
        let app = launch(language)
        app.openStudioTab(named: language == "ar" ? "المحتوى" : "Content")
        XCTAssertTrue(row(app, "fixture-content-1").waitForExistence(timeout: 20))
        app.buttons["content-select"].tap()
        row(app, "fixture-content-1").tap()
        row(app, "fixture-content-2").tap()
        XCTAssertTrue(app.buttons[action].waitForExistence(timeout: 10))
        app.buttons[action].tap()
        return app
    }

    @MainActor
    private func openNewTime(_ language: String) -> XCUIApplication {
        let app = launch(language, ["-AUNFixtureUploads", "timePassed"])
        app.openUpload(language)
        let choose = app.buttons["upload-choose-time-0"]
        XCTAssertTrue(app.descendants(matching: .any)["upload-state-0"].firstMatch.waitForExistence(timeout: 30))
        for _ in 0..<8 where !(choose.exists && choose.isHittable) { app.swipeUp() }
        choose.tap()
        return app
    }

    @MainActor
    private func openReport(_ language: String) -> XCUIApplication {
        let app = launch(language, ["-AUNFixtureEditedComment", "YES"])
        app.openStudioTab(named: language == "ar" ? "لوحة التحكم" : "Dashboard")
        let actions = app.buttons["held-actions-fixture-held-edit"].firstMatch
        XCTAssertTrue(app.descendants(matching: .any)["dashboard-recent"].firstMatch.waitForExistence(timeout: 30))
        for _ in 0..<6 where !(actions.exists && actions.isHittable) { app.swipeUp(velocity: .slow) }
        actions.tap()
        app.buttons[language == "ar" ? "الإبلاغ عن التعليق" : "Report comment"].firstMatch.tap()
        return app
    }

    /// The bar ends the sheet, with both of its buttons in reach.
    /// `first` stands on the page: the page the sheet covers stays in the tree, so the sheet is found by it.
    @MainActor
    private func assertLast(_ app: XCUIApplication, _ action: String, after cancel: String, on first: String, _ sheet: String) {
        let save = app.buttons[action]
        XCTAssertTrue(save.waitForExistence(timeout: 15), "\(sheet): no \(action)")
        XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 5), "\(sheet): \(action) is out of reach")
        XCTAssertTrue(app.buttons[cancel].isHittable, "\(sheet): \(cancel) is out of reach")
        // The page ends with the sheet, or where the bar begins.
        let form = app.collectionViews.containing(NSPredicate(format: "identifier == %@", first)).element(boundBy: 0)
        XCTAssertTrue(form.exists, "\(sheet): no form with \(first)")
        XCTAssertLessThan(form.frame.maxY - save.frame.maxY, 60, "\(sheet): there is room for more below \(action)")
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        guard ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] != nil else { return }
        Thread.sleep(forTimeInterval: 1.5)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "frame_\(UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")_\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testTheEditPageEndsWithSave() {
        for language in ["en", "ar"] {
            let app = openEdit(language)
            keep(app, "edit-\(language)-dark")
            assertLast(app, "edit-save", after: "edit-cancel", on: "edit-title", "edit \(language)")
            // At the page's end, too: Delete is the last thing before the bar.
            let delete = app.buttons["edit-delete"]
            for _ in 0..<10 where !(delete.exists && delete.isHittable) { app.swipeUp() }
            app.swipeUp()
            XCTAssertTrue(delete.isHittable, "Delete can be reached")
            XCTAssertLessThan(delete.frame.maxY, app.buttons["edit-save"].frame.minY, "Delete comes before Save")
            keep(app, "edit-end-\(language)-dark")
            assertLast(app, "edit-save", after: "edit-cancel", on: "edit-delete", "edit's end \(language)")
            app.buttons["edit-cancel"].tap()
            XCTAssertTrue(app.buttons["edit-save"].waitForNonExistence(timeout: 10))
            app.terminate()
        }
    }

    @MainActor
    func testTheOtherSheetsEndWithTheirAction() {
        for language in ["en", "ar"] {
            var app = openBulk(language, "bulk-edit")
            keep(app, "bulk-edit-\(language)-dark")
            assertLast(app, "bulk-apply", after: "bulk-cancel", on: "bulk-visibility", "bulk edit \(language)")
            app.terminate()
            app = openBulk(language, "bulk-schedule")
            keep(app, "bulk-schedule-\(language)-dark")
            assertLast(
                app, "bulk-schedule-apply", after: "bulk-schedule-cancel", on: "bulk-schedule-start", "bulk schedule \(language)")
            app.terminate()
            app = openNewTime(language)
            keep(app, "new-time-\(language)-dark")
            assertLast(
                app, "upload-new-time-save", after: "upload-new-time-cancel", on: "upload-new-time", "new time \(language)")
            app.terminate()
            app = openReport(language)
            keep(app, "report-\(language)-dark")
            assertLast(app, "held-report-send", after: "held-report-cancel", on: "held-report-reason", "report \(language)")
            app.terminate()
        }
    }

    @MainActor
    func testSaveStaysAboveTheKeyboard() {
        for language in ["en", "ar"] {
            let app = openEdit(language)
            app.textFields["edit-title"].tap()
            let keyboard = app.keyboards.firstMatch
            XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
            let save = app.buttons["edit-save"]
            XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertLessThanOrEqual(save.frame.maxY, keyboard.frame.minY + 1, "the keyboard covers Save")
            XCTAssertTrue(app.textFields["edit-title"].isHittable, "the field that is typed in stays on the screen")
            keep(app, "edit-keyboard-\(language)-dark")
            app.terminate()
        }
    }

    @MainActor
    func testSaveStaysInReachAtTheLargestTextSize() {
        for language in ["en", "ar"] {
            // The newest, at the top: a card is almost as tall as an iPhone at this size.
            let app = openEdit(language, Self.largest, video: 10)
            keep(app, "edit-large-\(language)-dark")
            assertLast(app, "edit-save", after: "edit-cancel", on: "edit-title", "large text \(language)")
            app.terminate()
        }
    }
}
