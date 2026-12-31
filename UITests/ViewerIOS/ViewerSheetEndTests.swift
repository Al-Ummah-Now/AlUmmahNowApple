import XCTest

/// The viewer's sheets end with their one action: a comment's Save and Send, a report's Send, a new playlist's Create and a
/// post's Publish. The review frames run with `AUN_FRAME_THEMES`.
final class ViewerSheetEndTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            [
                "-AUNUseFixtures", "YES", "-AUNLanguage", language, "-AUNTheme", "dark", "-AUNFixtureSignedIn", "YES",
                "-ApplePersistenceIgnoreState", "YES",
            ] + extra
        app.launch()
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @MainActor
    private func press(_ app: XCUIApplication, _ id: String) {
        XCTAssertTrue(element(app, id).waitForExistence(timeout: 20), id)
        element(app, id).tap()
    }

    /// A field of several lines is a text view on some systems and a text field on others.
    @MainActor
    private func field(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let view = app.textViews[id].firstMatch
        return view.waitForExistence(timeout: 5) ? view : app.textFields[id].firstMatch
    }

    @MainActor
    func testTheCommentEditorEndsWithItsAction() {
        for language in ["en", "ar"] {
            let app = launch(language, ["-AUNOpenVideo", "fixture-4"])
            press(app, "viewer-short-comments")
            let own = element(app, "comment-menu-c-own")
            XCTAssertTrue(element(app, "comments-count").waitForExistence(timeout: 20))
            for _ in 0..<6 where !(own.exists && own.isHittable) { app.swipeUp(velocity: .slow) }
            own.tap()
            press(app, "comment-edit-c-own")
            SheetEnd.checkAboveKeyboard(
                app, "comment-editor-send", after: "comment-editor-cancel", field: field(app, "comment-editor-field"),
                "edit a comment \(language)")
            SheetEnd.keep(self, "comment-edit-keyboard-\(language)-dark")
            app.buttons["comment-editor-cancel"].tap()
            XCTAssertTrue(app.buttons["comment-editor-cancel"].waitForNonExistence(timeout: 10))

            let reply = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'comment-reply-'")).firstMatch
            for _ in 0..<6 where !(reply.exists && reply.isHittable) { app.swipeDown(velocity: .slow) }
            reply.tap()
            // The first comment asks for the community terms.
            press(app, "terms-accept")
            SheetEnd.checkAboveKeyboard(
                app, "comment-editor-send", after: "comment-editor-cancel", field: field(app, "comment-editor-field"),
                "reply \(language)")
            XCTAssertFalse(app.buttons["comment-editor-send"].isEnabled, "nothing to send yet")
            field(app, "comment-editor-field").typeText(language == "ar" ? "جزاكم الله خيرًا" : "Thank you")
            XCTAssertTrue(app.buttons["comment-editor-send"].wait(for: \.isEnabled, toEqual: true, timeout: 5))
            SheetEnd.keep(self, "comment-reply-keyboard-\(language)-dark")
            let question = app.alerts[language == "ar" ? "تجاهل التغييرات؟" : "Discard changes?"]
            app.buttons["comment-editor-cancel"].tap()
            XCTAssertTrue(question.waitForExistence(timeout: 10))
            SheetEnd.keep(self, "discard-reply-\(language)-dark")
            question.buttons[language == "ar" ? "تجاهل" : "Discard"].tap()
            XCTAssertTrue(app.buttons["comment-editor-cancel"].waitForNonExistence(timeout: 10))

            // Done asks as well while a comment stands in the box, and keeps it there.
            let box = field(app, "comment-field")
            for _ in 0..<6 where !(box.exists && box.isHittable) { app.swipeDown(velocity: .slow) }
            box.tap()
            box.typeText(language == "ar" ? "جزاكم الله خيرًا" : "Thank you")
            element(app, "comments-done").tap()
            XCTAssertTrue(question.waitForExistence(timeout: 10))
            question.buttons[language == "ar" ? "متابعة التعديل" : "Keep editing"].tap()
            XCTAssertTrue(question.waitForNonExistence(timeout: 10))
            XCTAssertEqual(box.value as? String, language == "ar" ? "جزاكم الله خيرًا" : "Thank you")
            element(app, "comments-done").tap()
            question.buttons[language == "ar" ? "تجاهل" : "Discard"].tap()
            XCTAssertTrue(element(app, "comments-done").waitForNonExistence(timeout: 10))
            app.terminate()
        }
    }

    @MainActor
    func testTheReportEndsWithSend() {
        for language in ["en", "ar"] {
            let app = launch(language, ["-AUNOpenVideo", "fixture-1"])
            press(app, "watch-actions-menu")
            press(app, "report-video")
            SheetEnd.check(app, "report-send", after: "report-done", on: "report-reason-spam", "report \(language)")
            SheetEnd.keep(self, "report-video-\(language)-dark")
            press(app, "report-reason-spam")
            let details = field(app, "report-details")
            for _ in 0..<6 where !(details.exists && details.isHittable) { app.swipeUp(velocity: .slow) }
            details.tap()
            SheetEnd.checkAboveKeyboard(app, "report-send", after: "report-done", field: details, "report \(language)")
            SheetEnd.keep(self, "report-video-keyboard-\(language)-dark")
            app.buttons["report-send"].tap()
            XCTAssertTrue(element(app, "report-sent").waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["report-send"].exists)
            app.buttons["report-done"].tap()
            XCTAssertTrue(element(app, "report-sent").waitForNonExistence(timeout: 10))
            app.terminate()
        }
    }

    @MainActor
    func testANewPlaylistEndsWithCreate() {
        for language in ["en", "ar"] {
            let app = launch(language)
            let tab = app.tabBars.buttons[language == "ar" ? "المزيد" : "More"]
            if tab.waitForExistence(timeout: 5) {
                tab.tap()
            } else {
                let sidebar = app.navigationBars.buttons["Show Sidebar"]
                if !element(app, "section-more").exists, sidebar.exists { sidebar.tap() }
                press(app, "section-more")
            }
            press(app, "more-library")
            press(app, "library-playlists")
            press(app, "playlists-new")
            SheetEnd.check(
                app, "playlists-create", after: "playlists-new-cancel", on: "playlists-new-title", "new playlist \(language)")
            SheetEnd.keep(self, "new-playlist-\(language)-dark")
            let title = app.textFields["playlists-new-title"]
            title.tap()
            title.typeText(language == "ar" ? "ليالي رمضان" : "Ramadan nights")
            SheetEnd.checkAboveKeyboard(
                app, "playlists-create", after: "playlists-new-cancel", field: title, "new playlist \(language)")
            SheetEnd.keep(self, "new-playlist-keyboard-\(language)-dark")
            app.buttons["playlists-create"].tap()
            XCTAssertTrue(title.waitForNonExistence(timeout: 10))
            XCTAssertTrue(element(app, "playlist-fixture-playlist-new-1").waitForExistence(timeout: 10))
            app.terminate()
        }
    }

    @MainActor
    func testAPostEndsWithPublish() {
        for language in ["en", "ar"] {
            let app = launch(language)
            press(app, "account-button")
            press(app, "acting-as")
            press(app, "identity-fixture-channel")
            XCTAssertTrue(app.buttons["identity-fixture-channel-2"].waitForNonExistence(timeout: 10))
            press(app, "account-done")
            app.buttons[language == "ar" ? "شاهد الآن" : "Watch now"].firstMatch.tap()
            let channel = element(app, "watch-channel-link")
            XCTAssertTrue(channel.waitForExistence(timeout: 20))
            for _ in 0..<4 where !channel.isHittable { app.swipeUp(velocity: .slow) }
            channel.tap()
            let posts = element(app, "viewer-channel-tab-posts")
            let more = element(app, "viewer-channel-tab-more")
            XCTAssertTrue(posts.waitForExistence(timeout: 10) || more.exists)
            if !(posts.exists && posts.isHittable) { more.tap() }
            press(app, "viewer-channel-tab-posts")
            let new = app.buttons["post-new"]
            XCTAssertTrue(new.waitForExistence(timeout: 20))
            for _ in 0..<6 where !new.isHittable { app.swipeUp(velocity: .slow) }
            new.tap()
            let draft = app.textViews["post-draft"]
            XCTAssertTrue(draft.waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["post-publish"].isHittable)
            SheetEnd.keep(self, "post-\(language)-dark")
            draft.tap()
            draft.typeText(language == "ar" ? "درس جديد مساء اليوم." : "A new lesson tonight.")
            SheetEnd.checkAboveKeyboard(app, "post-publish", after: "post-cancel", field: draft, "post \(language)")
            SheetEnd.keep(self, "post-keyboard-\(language)-dark")
            app.buttons["post-publish"].tap()
            XCTAssertTrue(draft.waitForNonExistence(timeout: 10))
            app.terminate()
        }
    }
}
