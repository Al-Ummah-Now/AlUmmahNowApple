import XCTest

/// Every sheet of the viewer on the Mac, each with its title bar, page, fields and buttons, in both languages. Review
/// frames, taken with `AUN_FRAME_THEMES` set.
final class ViewerSheetFrames: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(themes.isEmpty, "Frames only when AUN_FRAME_THEMES is set.")
    }

    private var themes: [String] {
        (ProcessInfo.processInfo.environment["AUN_FRAME_THEMES"] ?? "").split(separator: ",").map(String.init)
    }

    /// One window in one language and theme.
    @MainActor private struct Page {
        let test: XCTestCase
        let app: XCUIApplication
        let isArabic: Bool
        let end: String

        func part(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

        func press(_ id: String) { press(part(id)) }

        func press(_ element: XCUIElement) {
            XCTAssertTrue(element.waitForExistence(timeout: 30), "\(element)\n\(app.debugDescription)")
            element.click()
        }

        func type(_ id: String, _ english: String, _ arabic: String) {
            press(id)
            part(id).typeText(isArabic ? arabic : english)
        }

        func keep(_ name: String, showing id: String) {
            XCTAssertTrue(part(id).waitForExistence(timeout: 30), "\(name): \(id)\n\(app.debugDescription)")
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
            shot.name = "frame_mac_\(name)-\(end)"
            shot.lifetime = .keepAlways
            test.add(shot)
        }

        func close(_ id: String) {
            press(id)
            XCTAssertTrue(part(id).waitForNonExistence(timeout: 15), "\(id)\n\(app.debugDescription)")
        }
    }

    @MainActor private func each(_ extra: [String], _ body: (Page) throws -> Void) rethrows {
        for language in ["en", "ar"] {
            for theme in themes {
                let app = StoreScreenshot.launch(
                    language, theme,
                    extra: [
                        "-AUNFixtureSignedIn", "YES", "-AUNWindowWidth", "1280", "-AUNWindowHeight", "840",
                        "-AUNWatchWindowHeight", "840",
                    ] + extra)
                try body(Page(test: self, app: app, isArabic: language == "ar", end: "\(language)-\(theme)"))
                app.terminate()
            }
        }
    }

    @MainActor func testComments() {
        each(["-AUNOpenVideo", "fixture-1", "-AUNFixtureTooOften", "YES"]) { page in
            page.press("watch-comments")
            page.keep("comments", showing: "comment-c-2")
            page.type("comment-field", "Thank you for this reminder.", "شكرًا على هذه التذكرة.")
            page.press("comment-send")
            page.keep("guidelines", showing: "terms-accept")
            page.press("terms-accept")
            page.keep("comments-too-often", showing: "too-often")
            page.press("comment-reply-c-2")
            page.type("comment-editor-field", "Same here.", "وأنا كذلك.")
            page.press("comment-editor-send")
            page.keep("reply", showing: "too-often")
        }
    }

    @MainActor func testReportAndBlock() {
        each(["-AUNOpenVideo", "fixture-1"]) { page in
            page.press("watch-comments")
            page.press("comment-menu-c-2")
            page.press("comment-report-c-2")
            page.type("report-details", "It is not about the video.", "لا علاقة له بالمرئي.")
            page.keep("report", showing: "report-send")
            page.close("report-done")
            page.press("comment-menu-c-2")
            page.press("comment-block-c-2")
            page.keep("block", showing: "block-confirm-cancel")
        }
    }

    @MainActor func testSave() {
        each(["-AUNOpenVideo", "fixture-1"]) { page in
            page.press("watch-save")
            page.press("save-new-playlist")
            page.type("save-new-title", "Ramadan nights", "ليالي رمضان")
            page.keep("save", showing: "save-create")
        }
    }

    @MainActor func testNewPlaylist() {
        each([]) { page in
            page.press("library-button")
            page.press("library-playlists")
            page.press("playlists-new")
            page.type("playlists-new-title", "Ramadan nights", "ليالي رمضان")
            page.keep("new-playlist", showing: "playlists-create")
        }
    }

    @MainActor func testAccount() {
        each([]) { page in
            page.press("account-button")
            page.keep("account", showing: "account-theme-language")
            page.press("account-theme-language")
            page.keep("theme-and-language", showing: "language-ar")
            page.close("theme-language-done")
            page.press("account-sign-out")
            page.keep("sign-out", showing: "confirm-cancel")
            page.close("confirm-cancel")
            page.press("account-delete")
            page.keep("delete-account", showing: "delete-account-confirm-input")
        }
    }

    @MainActor func testBlockedList() {
        each([]) { page in
            page.press("settings-menu")
            page.press("settings-blocked-list")
            page.keep("blocked-list", showing: "blocked-list-done")
        }
    }

    @MainActor func testDiagnostics() {
        each([]) { page in
            page.press("settings-menu")
            page.press("settings-diagnostics-open")
            page.keep("diagnostics", showing: "settings-diagnostics-done")
        }
    }

    @MainActor func testNotifications() {
        each(["-AUNFixtureNotifications", "YES"]) { page in
            page.press("notifications-bell")
            page.keep("notifications", showing: "notification-fixture-newPost")
        }
    }

    @MainActor func testPosts() {
        each(["-AUNOpenChannel", "fixture-channel"]) { page in
            page.press("viewer-channel-tab-posts")
            let comments = page.part("post-comments-post-1")
            XCTAssertTrue(comments.waitForExistence(timeout: 20), page.app.debugDescription)
            for _ in 0..<8 where !comments.isHittable { page.app.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -160) }
            page.press(comments)
            page.keep("post-comments", showing: "comment-field")
        }
    }

    @MainActor func testNewPost() {
        each([]) { page in
            for id in ["account-button", "acting-as", "identity-fixture-channel"] { page.press(id) }
            XCTAssertTrue(page.part("identity-fixture-channel-2").waitForNonExistence(timeout: 10))
            page.close("account-done")
            page.press(page.app.buttons[page.isArabic ? "شاهد الآن" : "Watch now"].firstMatch)
            page.press("watch-channel-link")
            page.press("viewer-channel-tab-posts")
            page.press("post-new")
            page.type("post-draft", "A new lesson tonight.", "درس جديد مساء اليوم.")
            page.keep("new-post", showing: "post-publish")
            for _ in 0..<24 { page.part("post-draft").typeText("\n" + (page.isArabic ? "بعد صلاة المغرب." : "After Maghrib.")) }
            page.keep("new-post-long", showing: "post-publish")
        }
    }

    @MainActor func testHeldChatMessages() {
        each(["-AUNFixtureLive", "YES", "-AUNFixtureModerator", "YES", "-AUNOpenLive", FixtureIDs.live]) { page in
            page.press("chat-held")
            page.keep("held-messages", showing: "chat-held-done")
        }
    }

    @MainActor func testCreditedChannels() {
        each(["-AUNFixtureCollaborations", "YES", "-AUNOpenVideo", "fixture-1"]) { page in
            page.press("watch-credit-open")
            page.keep("credited-channels", showing: "credited-done")
        }
    }

    @MainActor func testCreateProfile() {
        each(["-AUNFixtureNoProfile", "YES"]) { page in
            page.keep("create-profile", showing: "create-profile-display-name")
        }
    }

    @MainActor func testShortComments() {
        each(["-AUNReviewDestination", "more"]) { page in
            page.press(page.app.buttons[page.isArabic ? "المقاطع القصيرة" : "Shorts"].firstMatch)
            page.press("viewer-short-comments")
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            page.keep("short-comments", showing: "viewer-short-player")
        }
    }

    @MainActor func testSearchFilters() {
        each(["-AUNReviewDestination", "search", "-AUNReviewQuery", "a"]) { page in
            page.press(page.app.buttons[page.isArabic ? "المرشحات" : "Filters"].firstMatch)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            page.keep("search-filters", showing: "viewer-search-results")
        }
    }
}
