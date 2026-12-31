#if os(iOS) || os(macOS)
    import XCTest

    /// Every sheet of the viewer that is written in: Cancel asks "Discard changes?", "Keep editing" leaves the text where
    /// it is, and "Discard" closes the sheet. On iPhone, iPad and Mac, in both languages.
    final class ViewerDraftQuestionTests: XCTestCase {
        override func setUp() { continueAfterFailure = false }

        @MainActor func testANewReply() {
            each(["-AUNOpenVideo", "fixture-1"]) { page in
                page.press("watch-comments")
                page.press("comment-reply-c-2")
                // The first comment asks for the community terms.
                page.press("terms-accept")
                page.write("comment-editor-field", "Same here.", "وأنا كذلك.")
                page.cancelAsks("comment-editor-cancel", holds: "comment-editor-field", picture: "discard-reply")
            }
        }

        @MainActor func testAChangedComment() {
            each(["-AUNOpenVideo", "fixture-4"]) { page in
                page.press("watch-comments")
                let menu = page.part("comment-menu-c-own")
                XCTAssertTrue(page.part("comments-count").waitForExistence(timeout: 20), page.app.debugDescription)
                for _ in 0..<6 where !(menu.exists && menu.isHittable) { page.scroll() }
                page.press("comment-menu-c-own")
                page.press("comment-edit-c-own")
                page.write("comment-editor-field", " A useful lesson.", " درس نافع.")
                page.cancelAsks("comment-editor-cancel", holds: "comment-editor-field", picture: "discard-comment-edit")
            }
        }

        @MainActor func testANewComment() {
            each(["-AUNOpenVideo", "fixture-1"]) { page in
                page.press("watch-comments")
                page.write("comment-field", "Thank you for this reminder.", "شكرًا على هذه التذكرة.")
                page.cancelAsks("comments-done", holds: "comment-field", picture: "discard-comment")
            }
        }

        @MainActor func testAReportsNote() {
            each(["-AUNOpenVideo", "fixture-1"]) { page in
                page.press("watch-comments")
                page.press("comment-menu-c-2")
                page.press("comment-report-c-2")
                let details = page.part("report-details")
                XCTAssertTrue(page.part("report-send").waitForExistence(timeout: 20), page.app.debugDescription)
                for _ in 0..<6 where !(details.exists && details.isHittable) { page.scroll() }
                page.write("report-details", "It is not about the video.", "لا علاقة له بالمرئي.")
                page.cancelAsks("report-done", holds: "report-details", picture: "discard-report")
            }
        }

        @MainActor func testANewPlaylistWhileSaving() {
            each(["-AUNOpenVideo", "fixture-1"]) { page in
                page.press("watch-save")
                page.press("save-new-playlist")
                page.write("save-new-title", "Ramadan nights", "ليالي رمضان")
                page.cancelAsks("save-done", holds: "save-new-title", picture: "discard-save-playlist")
            }
        }

        @MainActor func testANewPlaylist() {
            each([]) { page in
                #if os(macOS)
                    page.press("library-button")
                #else
                    let tab = page.app.tabBars.buttons[page.isArabic ? "المزيد" : "More"]
                    if tab.waitForExistence(timeout: 5) {
                        tab.tap()
                    } else {
                        let sidebar = page.app.navigationBars.buttons["Show Sidebar"]
                        if !page.part("section-more").exists, sidebar.exists { sidebar.tap() }
                        page.press("section-more")
                    }
                    page.press("more-library")
                #endif
                page.press("library-playlists")
                page.press("playlists-new")
                page.write("playlists-new-title", "Ramadan nights", "ليالي رمضان")
                page.cancelAsks("playlists-new-cancel", holds: "playlists-new-title", picture: "discard-playlist")
            }
        }

        @MainActor func testANewPost() {
            each([]) { page in
                for id in ["account-button", "acting-as", "identity-fixture-channel"] { page.press(id) }
                XCTAssertTrue(page.part("identity-fixture-channel-2").waitForNonExistence(timeout: 10))
                page.press("account-done")
                page.press(page.app.buttons[page.isArabic ? "شاهد الآن" : "Watch now"].firstMatch)
                let channel = page.part("watch-channel-link")
                XCTAssertTrue(channel.waitForExistence(timeout: 20))
                for _ in 0..<4 where !channel.isHittable { page.scroll() }
                page.press("watch-channel-link")
                let posts = page.part("viewer-channel-tab-posts")
                let more = page.part("viewer-channel-tab-more")
                XCTAssertTrue(posts.waitForExistence(timeout: 10) || more.exists)
                if !(posts.exists && posts.isHittable) { page.press("viewer-channel-tab-more") }
                page.press("viewer-channel-tab-posts")
                let new = page.part("post-new")
                XCTAssertTrue(new.waitForExistence(timeout: 20))
                for _ in 0..<6 where !new.isHittable { page.scroll() }
                page.press("post-new")
                page.write("post-draft", "A new lesson tonight.", "درس جديد مساء اليوم.")
                page.cancelAsks("post-cancel", holds: "post-draft", picture: "discard-post")
            }
        }

        @MainActor private func each(_ extra: [String], _ body: (Page) -> Void) {
            for language in ["en", "ar"] {
                let app = StoreScreenshot.launch(
                    language, "dark",
                    extra: [
                        "-AUNFixtureSignedIn", "YES", "-AUNWindowWidth", "1280", "-AUNWindowHeight", "840",
                        "-AUNWatchWindowHeight", "840",
                    ] + extra)
                body(Page(test: self, app: app, isArabic: language == "ar"))
                app.terminate()
            }
        }

        @MainActor private struct Page {
            let test: XCTestCase
            let app: XCUIApplication
            let isArabic: Bool

            func part(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

            func press(_ id: String) { press(part(id)) }

            func press(_ element: XCUIElement) {
                XCTAssertTrue(element.waitForExistence(timeout: 30), "\(element)\n\(app.debugDescription)")
                #if os(macOS)
                    element.click()
                #else
                    element.tap()
                #endif
            }

            func scroll() {
                #if os(macOS)
                    app.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -200)
                #else
                    app.swipeUp(velocity: .slow)
                #endif
            }

            /// A field of several lines is a text view on some systems and a text field on others.
            private func field(_ id: String) -> XCUIElement {
                let view = app.textViews[id].firstMatch
                return view.exists ? view : app.textFields[id].firstMatch
            }

            func write(_ id: String, _ english: String, _ arabic: String) {
                press(id)
                field(id).typeText(isArabic ? arabic : english)
            }

            /// A Mac shows its question as a sheet; its buttons stand on the Touch Bar as well.
            private func answer(_ title: String) -> XCUIElement {
                #if os(macOS)
                    app.sheets.buttons[title].firstMatch
                #else
                    app.alerts.buttons[title].firstMatch
                #endif
            }

            func cancelAsks(_ cancel: String, holds id: String, picture: String) {
                let keep = answer(isArabic ? "متابعة التعديل" : "Keep editing")
                let discard = answer(isArabic ? "تجاهل" : "Discard")
                let written = field(id).value as? String
                XCTAssertFalse((written ?? "").isEmpty, "\(id) holds nothing")

                press(cancel)
                XCTAssertTrue(keep.waitForExistence(timeout: 10), "no question\n\(app.debugDescription)")
                // It stays until it is answered: a sheet that is built again takes the question and the text with it.
                XCTAssertFalse(keep.waitForNonExistence(timeout: 2), "the question went by itself\n\(app.debugDescription)")
                take(picture)
                press(keep)
                XCTAssertTrue(keep.waitForNonExistence(timeout: 10), app.debugDescription)
                XCTAssertTrue(field(id).waitForExistence(timeout: 5), app.debugDescription)
                XCTAssertEqual(field(id).value as? String, written, "the text is lost")

                press(cancel)
                press(discard)
                XCTAssertTrue(part(cancel).waitForNonExistence(timeout: 10), app.debugDescription)
            }

            private func take(_ name: String) {
                let end = "\(name)-\(isArabic ? "ar" : "en")-dark"
                #if os(macOS)
                    let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
                    shot.name = "frame_mac_\(end)"
                #else
                    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                    shot.name = "frame_\(UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")_\(end)"
                #endif
                shot.lifetime = .keepAlways
                test.add(shot)
            }
        }
    }
#endif
