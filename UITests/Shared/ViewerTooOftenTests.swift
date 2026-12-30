#if os(iOS) || os(macOS)
    import XCTest

    /// The server said "too often" to a comment, a reply and a post: each form says to wait, in the website's words, and
    /// keeps what was typed. With `AUN_FRAME_THEMES` set the pictures are in those themes, otherwise in dark.
    final class ViewerTooOftenTests: XCTestCase {
        override func setUp() { continueAfterFailure = false }

        private static let words = [
            "en": "You are doing that too often. Please wait a minute and try again.",
            "ar": "تكرّر هذا الإجراء كثيرًا. يُرجى الانتظار دقيقة ثم المحاولة مرة أخرى.",
        ]

        private var themes: [String] {
            (ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] ?? "dark").split(separator: ",").map(String.init)
        }

        @MainActor func testACommentAndAReplyKeepTheirText() {
            for language in ["en", "ar"] {
                for theme in themes {
                    let app = launch(language, theme, ["-AUNOpenVideo", "fixture-1"])
                    press(app.buttons["watch-comments"].firstMatch)
                    let comment = language == "ar" ? "شكرًا على هذه التذكرة." : "Thank you for this reminder."
                    let field = input(app, "comment-field")
                    press(field)
                    field.typeText(comment)
                    press(app.buttons["comment-send"].firstMatch)
                    press(app.buttons["terms-accept"].firstMatch)
                    checkRefused(app, language, field, holds: comment)
                    keep(app, "too-often-comment-\(language)-\(theme)")

                    let reply = language == "ar" ? "وأنا كذلك." : "Same here."
                    press(app.descendants(matching: .any)["comment-reply-c-2"].firstMatch)
                    let editor = input(app, "comment-editor-field")
                    press(editor)
                    editor.typeText(reply)
                    press(app.buttons["comment-editor-send"].firstMatch)
                    checkRefused(app, language, editor, holds: reply)
                    keep(app, "too-often-reply-\(language)-\(theme)")
                    app.terminate()
                }
            }
        }

        #if os(iOS)
            @MainActor func testAPostKeepsItsText() {
                for language in ["en", "ar"] {
                    for theme in themes {
                        let app = launch(language, theme, [])
                        for id in ["account-button", "acting-as", "identity-fixture-channel"] {
                            press(app.buttons[id].firstMatch)
                        }
                        XCTAssertTrue(app.buttons["identity-fixture-channel-2"].waitForNonExistence(timeout: 10))
                        press(app.buttons["account-done"].firstMatch)
                        press(app.buttons[language == "ar" ? "شاهد الآن" : "Watch now"].firstMatch)
                        let channel = app.descendants(matching: .any)["watch-channel-link"].firstMatch
                        XCTAssertTrue(channel.waitForExistence(timeout: 20))
                        for _ in 0..<4 where !channel.isHittable { app.swipeUp(velocity: .slow) }
                        channel.tap()
                        let posts = app.descendants(matching: .any)["viewer-channel-tab-posts"].firstMatch
                        let more = app.descendants(matching: .any)["viewer-channel-tab-more"].firstMatch
                        XCTAssertTrue(posts.waitForExistence(timeout: 10) || more.exists)
                        if !(posts.exists && posts.isHittable) { more.tap() }
                        press(posts)
                        let new = app.buttons["post-new"].firstMatch
                        XCTAssertTrue(new.waitForExistence(timeout: 20))
                        for _ in 0..<6 where !new.isHittable { app.swipeUp(velocity: .slow) }
                        new.tap()
                        let text = language == "ar" ? "درس جديد مساء اليوم." : "A new lesson tonight."
                        let draft = app.textViews["post-draft"].firstMatch
                        press(draft)
                        draft.typeText(text)
                        press(app.buttons["post-publish"].firstMatch)
                        checkRefused(app, language, draft, holds: text)
                        keep(app, "too-often-post-\(language)-\(theme)")
                        app.terminate()
                    }
                }
            }
        #endif

        @MainActor private func launch(_ language: String, _ theme: String, _ extra: [String]) -> XCUIApplication {
            StoreScreenshot.launch(
                language, theme,
                extra: [
                    "-AUNFixtureSignedIn", "YES", "-AUNFixtureTooOften", "YES", "-AUNWindowWidth", "1280",
                    "-AUNWindowHeight", "840", "-AUNWatchWindowHeight", "840",
                ] + extra)
        }

        @MainActor private func checkRefused(
            _ app: XCUIApplication, _ language: String, _ field: XCUIElement, holds text: String
        ) {
            let notice = app.descendants(matching: .any)["too-often"].firstMatch
            XCTAssertTrue(notice.waitForExistence(timeout: 10), app.debugDescription)
            // A Mac's text has its words as its value.
            XCTAssertTrue([notice.label, notice.value as? String].contains(Self.words[language]), notice.debugDescription)
            XCTAssertEqual(field.value as? String, text)
            // Said once, in the form, and not again on the pages behind it.
            XCTAssertFalse(app.descendants(matching: .any)["action-notice"].exists, app.debugDescription)
        }

        /// A field of several lines is a text view on some systems and a text field on others.
        @MainActor private func input(_ app: XCUIApplication, _ id: String) -> XCUIElement {
            let view = app.textViews[id].firstMatch
            return view.waitForExistence(timeout: 5) ? view : app.textFields[id].firstMatch
        }

        @MainActor private func press(_ element: XCUIElement) {
            XCTAssertTrue(element.waitForExistence(timeout: 30), element.debugDescription)
            #if os(macOS)
                element.click()
            #else
                element.tap()
            #endif
        }

        @MainActor private func keep(_ app: XCUIApplication, _ name: String) {
            RunLoop.current.run(until: Date().addingTimeInterval(0.6))
            #if os(macOS)
                let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
                shot.name = "frame_mac_\(name)"
            #else
                let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                shot.name = "frame_\(UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")_\(name)"
            #endif
            shot.lifetime = .keepAlways
            add(shot)
        }
    }
#endif
