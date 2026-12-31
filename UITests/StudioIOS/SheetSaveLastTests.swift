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

    @MainActor
    func testTheEditPageEndsWithSave() {
        for language in ["en", "ar"] {
            let app = openEdit(language)
            SheetEnd.keep(self, "edit-\(language)-dark")
            SheetEnd.check(app, "edit-save", after: "edit-cancel", on: "edit-title", "edit \(language)")
            // At the page's end, too: Delete is the last thing before the bar.
            let delete = app.buttons["edit-delete"]
            for _ in 0..<10 where !(delete.exists && delete.isHittable) { app.swipeUp() }
            app.swipeUp()
            XCTAssertTrue(delete.isHittable, "Delete can be reached")
            XCTAssertLessThan(delete.frame.maxY, app.buttons["edit-save"].frame.minY, "Delete comes before Save")
            SheetEnd.keep(self, "edit-end-\(language)-dark")
            SheetEnd.check(app, "edit-save", after: "edit-cancel", on: "edit-delete", "edit's end \(language)")
            app.buttons["edit-cancel"].tap()
            XCTAssertTrue(app.buttons["edit-save"].waitForNonExistence(timeout: 10))
            app.terminate()
        }
    }

    @MainActor
    func testTheOtherSheetsEndWithTheirAction() {
        for language in ["en", "ar"] {
            var app = openBulk(language, "bulk-edit")
            SheetEnd.keep(self, "bulk-edit-\(language)-dark")
            SheetEnd.check(app, "bulk-apply", after: "bulk-cancel", on: "bulk-visibility", "bulk edit \(language)")
            app.terminate()
            app = openBulk(language, "bulk-schedule")
            SheetEnd.keep(self, "bulk-schedule-\(language)-dark")
            SheetEnd.check(
                app, "bulk-schedule-apply", after: "bulk-schedule-cancel", on: "bulk-schedule-start", "bulk schedule \(language)")
            app.terminate()
            app = openNewTime(language)
            SheetEnd.keep(self, "new-time-\(language)-dark")
            SheetEnd.check(
                app, "upload-new-time-save", after: "upload-new-time-cancel", on: "upload-new-time", "new time \(language)")
            app.terminate()
            app = openReport(language)
            SheetEnd.keep(self, "report-\(language)-dark")
            SheetEnd.check(app, "held-report-send", after: "held-report-cancel", on: "held-report-reason", "report \(language)")
            app.terminate()
        }
    }

    @MainActor
    func testSaveStaysAboveTheKeyboard() {
        for language in ["en", "ar"] {
            let app = openEdit(language)
            app.textFields["edit-title"].tap()
            SheetEnd.checkAboveKeyboard(
                app, "edit-save", after: "edit-cancel", field: app.textFields["edit-title"], "edit \(language)")
            SheetEnd.keep(self, "edit-keyboard-\(language)-dark")
            app.terminate()
        }
    }

    /// Cancel asks before it throws changes away; "Keep editing" leaves the page as it was, "Discard" closes it. Without a
    /// change it closes at once: `testTheEditPageEndsWithSave`.
    @MainActor
    func testCancelAsksBeforeChangesAreLost() {
        for (language, title, keep, discard) in [
            ("en", "Discard changes?", "Keep editing", "Discard"),
            ("ar", "تجاهل التغييرات؟", "متابعة التعديل", "تجاهل"),
        ] {
            var app = openEdit(language)
            let question = app.alerts[title]
            let field = app.textFields["edit-title"]
            field.tap()
            field.typeText(" 2")
            let typed = field.value as? String
            XCTAssertTrue(typed?.contains("2") == true, "\(typed ?? "")")
            app.buttons["edit-cancel"].tap()
            XCTAssertTrue(question.waitForExistence(timeout: 10))
            SheetEnd.keep(self, "discard-edit-\(language)-dark")
            question.buttons[keep].tap()
            XCTAssertTrue(question.waitForNonExistence(timeout: 10))
            XCTAssertEqual(field.value as? String, typed)
            app.buttons["edit-cancel"].tap()
            XCTAssertTrue(question.waitForExistence(timeout: 10))
            question.buttons[discard].tap()
            XCTAssertTrue(app.buttons["edit-save"].waitForNonExistence(timeout: 10))
            app.terminate()

            app = openBulk(language, "bulk-edit")
            XCTAssertTrue(app.buttons["bulk-cancel"].waitForExistence(timeout: 10))
            app.buttons["bulk-cancel"].tap()
            XCTAssertTrue(app.buttons["bulk-cancel"].waitForNonExistence(timeout: 10), "nothing was changed")
            XCTAssertFalse(app.alerts.firstMatch.exists)
            app.terminate()
        }
    }

    @MainActor
    func testSaveStaysInReachAtTheLargestTextSize() {
        for language in ["en", "ar"] {
            // The newest, at the top: a card is almost as tall as an iPhone at this size.
            let app = openEdit(language, Self.largest, video: 10)
            SheetEnd.keep(self, "edit-large-\(language)-dark")
            SheetEnd.check(app, "edit-save", after: "edit-cancel", on: "edit-title", "large text \(language)")
            app.terminate()
        }
    }

    /// Publish ends the caption editor, in the list and with a caption open for typing.
    @MainActor
    func testTheCaptionEditorEndsWithPublish() {
        for language in ["en", "ar"] {
            let app = openEdit(language)
            reach(app.buttons["edit-captions"], in: app)
            app.buttons["edit-captions"].tap()
            let version = app.buttons["version-open-ar-3"].firstMatch
            XCTAssertTrue(app.descendants(matching: .any)["captions-language-ar"].firstMatch.waitForExistence(timeout: 20))
            reach(version, in: app)
            version.tap()
            let cue = app.buttons["cue-c1"].firstMatch
            XCTAssertTrue(cue.waitForExistence(timeout: 20))
            SheetEnd.check(app, "editor-publish", after: "editor-close", on: "cue-c1", "captions \(language)")
            SheetEnd.keep(self, "captions-\(language)-dark")
            cue.tap()
            let text = app.textViews["cue-text-0"].firstMatch
            XCTAssertTrue(text.waitForExistence(timeout: 10))
            text.tap()
            SheetEnd.checkAboveKeyboard(app, "editor-publish", after: "editor-close", field: text, "caption \(language)")
            SheetEnd.keep(self, "captions-keyboard-\(language)-dark")
            app.terminate()
        }
    }

    /// Start upload ends the upload page: what is already on its way and the notes come before it.
    @MainActor
    func testTheUploadPageEndsWithStartUpload() {
        for language in ["en", "ar"] {
            let app = launch(language, ["-AUNFixtureUploads", "timePassed", "-AUNSampleVideos", "1"])
            app.openUpload(language)
            let queued = app.descendants(matching: .any)["upload-state-0"].firstMatch
            let settings = app.textFields["upload-pattern"].firstMatch
            reach(queued, in: app)
            SheetEnd.keep(self, "upload-queue-\(language)-dark")
            if settings.exists, UIDevice.current.userInterfaceIdiom == .phone {
                XCTAssertLessThan(queued.frame.maxY, settings.frame.minY, "the queue comes before the new files' settings")
            }
            let send = app.buttons["upload-send"].firstMatch
            reach(send, in: app)
            app.swipeUp()
            XCTAssertTrue(send.isHittable, "Start upload is where the page ends")
            XCTAssertLessThanOrEqual(app.staticTexts["upload-channel-note"].firstMatch.frame.maxY, send.frame.minY + 1)
            if queued.exists { XCTAssertLessThan(queued.frame.maxY, send.frame.minY, "nothing below Start upload") }
            SheetEnd.keep(self, "upload-end-\(language)-dark")
            app.terminate()
        }
    }

    /// Creating the first channel ends its card.
    @MainActor
    func testTheFirstChannelCardEndsWithCreate() {
        for language in ["en", "ar"] {
            let app = launch(language, ["-AUNFixtureChannels", "none", "-AUNFixtureNoNotifications", "YES"])
            let name = app.textFields["first-channel-name"].firstMatch
            let create = app.buttons["first-channel-create"].firstMatch
            XCTAssertTrue(app.descendants(matching: .any)["no-channels"].firstMatch.waitForExistence(timeout: 20))
            SheetEnd.keep(self, "first-channel-\(language)-dark")
            reach(create, in: app)
            XCTAssertLessThan(app.buttons["first-channel-refresh"].firstMatch.frame.maxY, name.frame.minY)
            XCTAssertLessThan(name.frame.maxY, create.frame.minY)
            name.tap()
            name.typeText(language == "ar" ? "قناة أمينة" : "Amina’s channel")
            let keyboard = app.keyboards.firstMatch
            XCTAssertTrue(create.wait(for: \.isHittable, toEqual: true, timeout: 10))
            XCTAssertLessThanOrEqual(create.frame.maxY, keyboard.frame.minY + 1, "the keyboard covers Create")
            SheetEnd.keep(self, "first-channel-keyboard-\(language)-dark")
            app.terminate()
        }
    }

    /// A new account's profile: Sign out is offered before Create, which ends the page.
    @MainActor
    func testTheNewProfilePageEndsWithCreate() {
        for language in ["en", "ar"] {
            let app = launch(language, ["-AUNFixtureNoProfile", "YES"])
            let create = app.buttons["create-profile-submit"].firstMatch
            XCTAssertTrue(create.waitForExistence(timeout: 30))
            reach(create, in: app)
            let signOut = app.buttons["create-profile-sign-out"].firstMatch
            let name = app.textFields["create-profile-display-name"].firstMatch
            XCTAssertLessThan(name.frame.maxY, signOut.frame.minY)
            XCTAssertLessThanOrEqual(signOut.frame.maxY, create.frame.minY)
            SheetEnd.keep(self, "create-profile-\(language)-dark")
            app.terminate()
        }
    }

    @MainActor
    private func reach(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<14 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.isHittable, "\(element) is on the screen")
    }
}
